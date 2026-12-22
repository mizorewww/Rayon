//
//  VNCRFBDriver.swift
//  RayonModule
//
//  The RemoteDesktopDriver for VNC, backed by RoyalVNCKit: manages the
//  optional SSH loopback tunnel, enforces authentication-downgrade protection,
//  bridges RoyalVNCKit's framebuffer into pooled IOSurfaces, and forwards
//  pointer, scroll, keyboard and clipboard events.
//

import CoreGraphics
import CoreVideo
import Foundation
import IOSurface
import Logger
import RoyalVNCKit
import Synchronization

@MainActor
final class VNCRFBDriver: RemoteDesktopDriver {
    nonisolated static let maximumDimension = 8192

    private let machine: RDMachine
    private weak var session: RemoteDesktopSession?
    private var tunnel: VNCSSHTunnel?
    private var bootstrapTask: Task<Void, Never>?
    private var connection: VNCConnection?
    private var delegate: ConnectionDelegate?
    private var stopped = false

    init(machine: RDMachine, session: RemoteDesktopSession) {
        self.machine = machine
        self.session = session
    }

    /// Enforces the VNC security selection rules: when a password is set,
    /// unauthenticated `None` access must never be accepted.
    nonisolated static func validateAuthentication(
        password: String,
        username: String,
        requestedType: VNCAuthenticationType?
    ) throws {
        guard let requestedType else {
            if !password.isEmpty {
                throw RemoteDesktopFailure(String(localized: "A password is set for this server, but it offered to connect without authentication. Refusing, as that is how a man in the middle would strip it; clear the password if the server really has none.", bundle: .module))
            }
            return
        }
        switch requestedType {
        case .vnc:
            if password.isEmpty {
                throw RemoteDesktopFailure(String(localized: "The VNC server asks for a password. Set one on the server, or on the identity it falls back to.", bundle: .module))
            }
        case .appleRemoteDesktop, .ultraVNCMSLogonII:
            if username.isEmpty, password.isEmpty {
                throw RemoteDesktopFailure(String(localized: "The Mac asks for a user name and password. Set the VNC user name on the server, or give it an identity.", bundle: .module))
            }
            if username.isEmpty {
                throw RemoteDesktopFailure(String(localized: "The Mac asks for a user name with the password. Set the VNC user name on the server, or give it an identity.", bundle: .module))
            }
            if password.isEmpty {
                throw RemoteDesktopFailure(String(localized: "The Mac asks for the password of \(username). Set one on the server, or on its identity.", bundle: .module))
            }
        @unknown default:
            if password.isEmpty {
                throw RemoteDesktopFailure(String(localized: "The VNC server asks for credentials.", bundle: .module))
            }
        }
    }

    // MARK: - Lifecycle

    func start(session: RemoteDesktopSession) {
        self.session = session
        stopped = false
        bootstrapTask = Task { [weak self] in
            await self?.bootstrap()
        }
    }

    func stop() {
        stopped = true
        bootstrapTask?.cancel()
        bootstrapTask = nil
        delegate?.markStopped()
        connection?.delegate = nil
        connection?.disconnect()
        connection = nil
        delegate = nil
        tunnel?.stop()
        tunnel = nil
    }

    private func bootstrap() async {
        let targetPort = machine.vncPortNumber
        var connectHost = machine.remoteAddress
        var connectPort = targetPort

        if machine.vncOverSSH {
            session?.reportPhase(.connecting(String(localized: "Opening SSH tunnel to \(machine.remoteAddress):\(String(targetPort))", bundle: .module)))
            let sshTunnel = VNCSSHTunnel(machine: machine, targetPort: targetPort)
            tunnel = sshTunnel
            do {
                connectPort = try await sshTunnel.open()
                connectHost = "127.0.0.1"
            } catch let error as RemoteDesktopFailure {
                guard !stopped else { return }
                session?.reportPhase(.failed(error.message))
                return
            } catch {
                return
            }
        } else {
            session?.reportPhase(.connecting("\(machine.remoteAddress):\(targetPort)"))
        }

        guard !stopped, let session else {
            tunnel?.stop()
            tunnel = nil
            return
        }

        let identity = RayonStore.workerAssociatedIdentity(for: machine)
        let password = machine.resolvedVNCPassword(identity: identity)
        let username = machine.resolvedVNCUsername(identity: identity)
        let desktopTitle = machine.name.isEmpty ? machine.remoteAddress : machine.name

        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false,
            hostname: connectHost,
            port: connectPort,
            isShared: machine.vncShared,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: .forwardKeyboardShortcutsEvenIfInUseLocally,
            isClipboardRedirectionEnabled: true,
            colorDepth: .depth24Bit,
            frameEncodings: .default
        )

        let bridge = ConnectionDelegate(
            session: session,
            password: password,
            username: username,
            desktopTitle: desktopTitle
        )
        let vncConnection = VNCConnection(
            settings: settings,
            logger: DriverLogger(),
            framebufferAllocator: VNCFramebufferMallocAllocator(),
            context: nil
        )
        vncConnection.delegate = bridge
        delegate = bridge
        connection = vncConnection
        vncConnection.connect()
    }

    // MARK: - Input

    func sendPointerMove(normalizedX: Double, normalizedY: Double) {
        guard let connection, let point = delegate?.pixelPoint(normalizedX: normalizedX, normalizedY: normalizedY, recordPointer: true) else { return }
        connection.mouseMove(x: point.x, y: point.y)
    }

    func sendPointerButton(_ button: MouseButton, isDown: Bool, normalizedX: Double, normalizedY: Double) {
        guard let connection, let point = delegate?.pixelPoint(normalizedX: normalizedX, normalizedY: normalizedY, recordPointer: true) else { return }
        let vncButton: VNCMouseButton? = switch button {
        case .left: .left
        case .middle: .middle
        case .right: .right
        case .back, .forward: nil
        }
        guard let vncButton else { return }
        if isDown {
            connection.mouseButtonDown(vncButton, x: point.x, y: point.y)
        } else {
            connection.mouseButtonUp(vncButton, x: point.x, y: point.y)
        }
    }

    func sendScroll(deltaX: Double, deltaY: Double, normalizedX: Double, normalizedY: Double) {
        guard let connection, let point = delegate?.pixelPoint(normalizedX: normalizedX, normalizedY: normalizedY, recordPointer: true) else { return }
        let verticalSteps = UInt32(min(Int(abs(deltaY).rounded()), 10))
        if verticalSteps > 0 {
            connection.mouseWheel(deltaY > 0 ? .up : .down, x: point.x, y: point.y, steps: verticalSteps)
        }
        let horizontalSteps = UInt32(min(Int(abs(deltaX).rounded()), 10))
        if horizontalSteps > 0 {
            connection.mouseWheel(deltaX > 0 ? .right : .left, x: point.x, y: point.y, steps: horizontalSteps)
        }
    }

    func sendKey(keyCode: UInt16, keySym: UInt32?, characters: String, isDown: Bool) {
        guard let connection,
              let sym = keySym ?? RemoteDesktopKeymap.keySym(forKeyCode: keyCode, characters: characters)
        else { return }
        let code = VNCKeyCode(sym)
        if isDown {
            connection.keyDown(code)
        } else {
            connection.keyUp(code)
        }
    }

    func sendText(_ text: String) {
        guard let connection else { return }
        for scalar in text.unicodeScalars {
            guard let sym = RemoteDesktopKeymap.keySym(forCharacter: String(scalar)) else { continue }
            let code = VNCKeyCode(sym)
            connection.keyDown(code)
            connection.keyUp(code)
        }
    }

    func sendClipboard(_ text: String) {
        guard !text.isEmpty else { return }
        RemoteDesktopClipboard.write(text)
    }

    func selectDisplay(_ displayID: Int) {
        guard let connection else { return }
        delegate?.selectDisplay(displayID, framebuffer: connection.framebuffer)
    }

    func updateStream(_: RemoteDesktopStreamSettings) {}

    func requestKeyframeOrRefresh() {
        guard let connection else { return }
        connection.updateColorDepth(connection.settings.colorDepth)
    }
}

// MARK: - VNCConnectionDelegate Bridge

private final class ConnectionDelegate: NSObject, VNCConnectionDelegate {
    private struct PooledSurface {
        let surface: IOSurface
        var dirty: CGRect
    }

    private struct State {
        var stopped = false
        var terminalReported = false
        var didProvideCredentials = false
        var authFailureOverride: String?

        var fullSize: CGSize = .zero
        var screens: [CGRect] = []
        var selectedDisplayID = 0

        var pointerX = 0.5
        var pointerY = 0.5
        var cursorShape: RemoteCursorInfo?

        var pool: [PooledSurface] = []
        var poolSize: CGSize = .zero

        var activeRect: CGRect {
            let full = CGRect(origin: .zero, size: fullSize)
            guard selectedDisplayID > 0, selectedDisplayID <= screens.count else { return full }
            let screen = screens[selectedDisplayID - 1].intersection(full)
            return screen.isNull || screen.isEmpty ? full : screen
        }

        var positionedCursor: RemoteCursorInfo? {
            guard let shape = cursorShape else { return nil }
            guard shape.visible else { return shape }
            let rect = activeRect
            guard rect.width > 0, rect.height > 0 else { return nil }
            var cursor = shape
            cursor.x = pointerX - shape.x / rect.width
            cursor.y = pointerY - shape.y / rect.height
            return cursor
        }
    }

    private weak let session: RemoteDesktopSession?
    private let password: String
    private let username: String
    private let desktopTitle: String
    private let state = Mutex(State())

    init(session: RemoteDesktopSession, password: String, username: String, desktopTitle: String) {
        self.session = session
        self.password = password
        self.username = username
        self.desktopTitle = desktopTitle
    }

    func markStopped() {
        state.withLock {
            $0.stopped = true
            $0.pool.removeAll()
        }
    }

    func pixelPoint(normalizedX: Double, normalizedY: Double, recordPointer: Bool) -> (x: UInt16, y: UInt16)? {
        let result = state.withLock { state -> (point: (UInt16, UInt16)?, cursor: RemoteCursorInfo?) in
            if recordPointer {
                state.pointerX = normalizedX
                state.pointerY = normalizedY
            }
            let rect = state.activeRect
            guard rect.width > 0, rect.height > 0, state.fullSize.width > 0, state.fullSize.height > 0 else {
                return (nil, nil)
            }
            let px = Double(rect.minX) + normalizedX * Double(rect.width)
            let py = Double(rect.minY) + normalizedY * Double(rect.height)
            let clampedX = UInt16(min(max(px, 0), Double(max(state.fullSize.width - 1, 0))))
            let clampedY = UInt16(min(max(py, 0), Double(max(state.fullSize.height - 1, 0))))
            return ((clampedX, clampedY), recordPointer ? state.positionedCursor : nil)
        }
        if let cursor = result.cursor {
            session?.reportCursor(cursor)
        }
        return result.point
    }

    func selectDisplay(_ displayID: Int, framebuffer: VNCFramebuffer?) {
        let snapshot = state.withLock { state -> (displays: [RemoteDisplayInfo], selected: Int, size: CGSize)? in
            guard state.screens.count > 1 else { return nil }
            let validID = (displayID >= 0 && displayID <= state.screens.count) ? displayID : 0
            guard validID != state.selectedDisplayID else { return nil }
            state.selectedDisplayID = validID
            state.pool.removeAll()
            state.poolSize = .zero
            let displays = Self.makeDisplays(fullSize: state.fullSize, screens: state.screens)
            return (displays, validID, state.activeRect.size)
        }
        guard let snapshot else { return }
        session?.reportDisplays(snapshot.displays, selected: snapshot.selected)
        if let framebuffer {
            blitAndReport(framebuffer: framebuffer, updatedRect: CGRect(origin: .zero, size: framebuffer.cgSize))
        } else {
            session?.reportFrame(nil, size: snapshot.size, desktopName: desktopTitle)
        }
    }

    // MARK: VNCConnectionDelegate

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {
        switch connectionState.status {
        case .connecting:
            break
        case .connected:
            let downgrade = state.withLock { state -> String? in
                guard !state.stopped, !state.terminalReported else { return nil }
                do {
                    try VNCRFBDriver.validateAuthentication(
                        password: password,
                        username: username,
                        requestedType: state.didProvideCredentials ? .vnc : nil
                    )
                    return nil
                } catch let error as RemoteDesktopFailure {
                    state.terminalReported = true
                    return error.message
                } catch {
                    state.terminalReported = true
                    return error.localizedDescription
                }
            }
            if let downgrade {
                connection.disconnect()
                session?.reportPhase(.failed(downgrade))
                return
            }
            let ignored = state.withLock { $0.stopped || $0.terminalReported }
            if !ignored {
                session?.reportPhase(.connected)
            }
        case .disconnecting:
            break
        case .disconnected:
            let outcome = state.withLock { state -> RemoteDesktopPhase? in
                guard !state.stopped, !state.terminalReported else { return nil }
                state.terminalReported = true
                if let override = state.authFailureOverride {
                    return .failed(override)
                }
                if let error = connectionState.error {
                    if let vncError = error as? VNCError, !vncError.shouldDisplayToUser {
                        return .closed(String(localized: "The server closed the connection.", bundle: .module))
                    }
                    return .failed(Self.describe(error))
                }
                return .closed(String(localized: "The server closed the connection.", bundle: .module))
            }
            if let outcome {
                session?.reportPhase(outcome)
            }
        @unknown default:
            break
        }
    }

    func connection(
        _: VNCConnection,
        credentialFor authenticationType: VNCAuthenticationType,
        completion: @escaping (VNCCredential?) -> Void
    ) {
        session?.reportPhase(.authenticating)
        do {
            try VNCRFBDriver.validateAuthentication(
                password: password,
                username: username,
                requestedType: authenticationType
            )
            state.withLock { $0.didProvideCredentials = true }
            switch authenticationType {
            case .vnc:
                completion(VNCPasswordCredential(password: password))
            case .appleRemoteDesktop, .ultraVNCMSLogonII:
                completion(VNCUsernamePasswordCredential(username: username, password: password))
            @unknown default:
                completion(VNCPasswordCredential(password: password))
            }
        } catch let failure as RemoteDesktopFailure {
            state.withLock { $0.authFailureOverride = failure.message }
            completion(nil)
        } catch {
            state.withLock { $0.authFailureOverride = error.localizedDescription }
            completion(nil)
        }
    }

    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {
        handleFramebufferLayout(framebuffer, on: connection)
    }

    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {
        handleFramebufferLayout(framebuffer, on: connection)
    }

    func connection(
        _: VNCConnection,
        didUpdateFramebuffer framebuffer: VNCFramebuffer,
        x: UInt16,
        y: UInt16,
        width: UInt16,
        height: UInt16
    ) {
        let updated = CGRect(x: Int(x), y: Int(y), width: Int(width), height: Int(height))
        blitAndReport(framebuffer: framebuffer, updatedRect: updated)
    }

    func connection(_: VNCConnection, didUpdateCursor cursor: VNCCursor) {
        let info: RemoteCursorInfo = if cursor.isEmpty {
            RemoteCursorInfo(visible: false)
        } else {
            RemoteCursorInfo(
                x: cursor.cgHotspot.x,
                y: cursor.cgHotspot.y,
                width: Int(cursor.size.width),
                height: Int(cursor.size.height),
                image: cursor.cgImage,
                visible: cursor.cgImage != nil
            )
        }
        let positioned = state.withLock { state -> RemoteCursorInfo? in
            guard !state.stopped else { return nil }
            state.cursorShape = info
            return state.positionedCursor
        }
        if let positioned {
            session?.reportCursor(positioned)
        }
    }

    // MARK: Framebuffer & Surface Pool

    private func handleFramebufferLayout(_ framebuffer: VNCFramebuffer, on connection: VNCConnection) {
        let width = Int(framebuffer.size.width)
        let height = Int(framebuffer.size.height)

        let outcome = state.withLock { state -> (fail: String?, size: CGSize, displays: [RemoteDisplayInfo], selected: Int)? in
            guard !state.stopped, !state.terminalReported else { return nil }
            if !password.isEmpty, !state.didProvideCredentials {
                state.terminalReported = true
                let message = String(localized: "A password is set for this server, but it offered to connect without authentication. Refusing, as that is how a man in the middle would strip it; clear the password if the server really has none.", bundle: .module)
                return (message, .zero, [], 0)
            }
            if width > VNCRFBDriver.maximumDimension || height > VNCRFBDriver.maximumDimension {
                state.terminalReported = true
                let message = String(localized: "The remote desktop is too large (\(width)×\(height)).", bundle: .module)
                return (message, .zero, [], 0)
            }
            let fullSize = CGSize(width: width, height: height)
            let screens = framebuffer.screens.map(\.cgFrame)
            state.fullSize = fullSize
            state.screens = screens
            if state.selectedDisplayID > screens.count {
                state.selectedDisplayID = 0
            }
            state.pool.removeAll()
            state.poolSize = .zero
            let displays = screens.count > 1 ? Self.makeDisplays(fullSize: fullSize, screens: screens) : []
            return (nil, state.activeRect.size, displays, state.selectedDisplayID)
        }
        guard let outcome else { return }
        if let failure = outcome.fail {
            connection.disconnect()
            session?.reportPhase(.failed(failure))
            return
        }
        session?.reportDisplays(outcome.displays, selected: outcome.selected)
        session?.reportFrame(nil, size: outcome.size, desktopName: desktopTitle)
    }

    private func blitAndReport(framebuffer: VNCFramebuffer, updatedRect: CGRect) {
        framebuffer.allocator.lockReadOnly()
        defer { framebuffer.allocator.unlockReadOnly() }

        let pictureAndSize = state.withLock { state -> (RemoteDesktopPicture, CGSize)? in
            guard !state.stopped, !state.terminalReported else { return nil }
            let fbWidth = Int(framebuffer.size.width)
            let fbHeight = Int(framebuffer.size.height)
            guard fbWidth > 0, fbHeight > 0 else { return nil }

            let active = state.activeRect.intersection(CGRect(x: 0, y: 0, width: fbWidth, height: fbHeight)).integral
            let outWidth = Int(active.width)
            let outHeight = Int(active.height)
            guard outWidth > 0, outHeight > 0 else { return nil }

            let clipped = updatedRect.intersection(active)
            guard !clipped.isNull, !clipped.isEmpty else { return nil }
            let localDirty = clipped.offsetBy(dx: -active.minX, dy: -active.minY).integral

            let outSize = CGSize(width: outWidth, height: outHeight)
            if state.poolSize != outSize {
                state.pool.removeAll()
                state.poolSize = outSize
            }
            for index in state.pool.indices {
                state.pool[index].dirty = state.pool[index].dirty.isNull
                    ? localDirty
                    : state.pool[index].dirty.union(localDirty)
            }

            let fullLocal = CGRect(x: 0, y: 0, width: outWidth, height: outHeight)
            let chosenIndex: Int
            if let idleIndex = state.pool.firstIndex(where: { !$0.surface.isInUse }) {
                chosenIndex = idleIndex
            } else if state.pool.count < 3,
                      let created = IOSurface(properties: [
                          .width: outWidth,
                          .height: outHeight,
                          .bytesPerElement: 4,
                          .pixelFormat: kCVPixelFormatType_32BGRA,
                      ])
            {
                state.pool.append(PooledSurface(surface: created, dirty: fullLocal))
                chosenIndex = state.pool.count - 1
            } else if !state.pool.isEmpty {
                chosenIndex = 0
            } else {
                return nil
            }

            let surface = state.pool[chosenIndex].surface
            let dirty = state.pool[chosenIndex].dirty.intersection(fullLocal).integral
            if !dirty.isNull, !dirty.isEmpty {
                surface.lock(options: [], seed: nil)
                let srcBase = framebuffer.surfaceAddress
                let dstBase = surface.baseAddress
                let srcStride = fbWidth * 4
                let dstStride = surface.bytesPerRow
                let copyBytes = Int(dirty.width) * 4
                let srcX = Int(active.minX) + Int(dirty.minX)
                let dstX = Int(dirty.minX)
                for row in Int(dirty.minY) ..< Int(dirty.maxY) {
                    let srcRow = Int(active.minY) + row
                    dstBase.advanced(by: row * dstStride + dstX * 4).copyMemory(
                        from: srcBase.advanced(by: srcRow * srcStride + srcX * 4),
                        byteCount: copyBytes
                    )
                }
                surface.unlock(options: [], seed: nil)
                state.pool[chosenIndex].dirty = .null
            }
            return (RemoteDesktopPicture(surface: surface), outSize)
        }

        if let (picture, size) = pictureAndSize {
            session?.reportFrame(picture, size: size, desktopName: desktopTitle)
        }
    }

    private static func makeDisplays(fullSize: CGSize, screens: [CGRect]) -> [RemoteDisplayInfo] {
        var list = [
            RemoteDisplayInfo(
                id: 0,
                name: String(localized: "All Displays", bundle: .module),
                width: Int(fullSize.width),
                height: Int(fullSize.height),
                isPrimary: true
            ),
        ]
        for (index, rect) in screens.enumerated() {
            list.append(RemoteDisplayInfo(
                id: index + 1,
                name: String(localized: "Display \(index + 1)", bundle: .module),
                width: Int(rect.width),
                height: Int(rect.height),
                isPrimary: index == 0
            ))
        }
        return list
    }

    private static func describe(_ error: Error) -> String {
        if let vncError = error as? VNCError {
            switch vncError {
            case let .authentication(.securityHandshakingFailed(reason)):
                if let reason, !reason.isEmpty { return reason }
                return String(localized: "The VNC server rejected the credentials.", bundle: .module)
            case .authentication(.ardAuthenticationFailed):
                return String(localized: "The Mac rejected the user name or password.", bundle: .module)
            default:
                break
            }
        }
        return error.localizedDescription
    }
}

// MARK: - RoyalVNCKit Logger

private final class DriverLogger: NSObject, VNCLogger {
    var isDebugLoggingEnabled = false

    func logDebug(_: @autoclosure () -> String) {}
    func logInfo(_ message: String) { Logger.remoteDesktop.infoFile("vnc: \(private: message)") }
    func logWarning(_ message: String) { Logger.remoteDesktop.infoFile("vnc warning: \(private: message)") }
    func logError(_ message: String) { Logger.remoteDesktop.errorFile("vnc error: \(private: message)") }
}
