//
//  RemoteDesktopSession.swift
//  RayonModule
//
//  One open remote-desktop session (VNC or UU Remote): the published state a
//  stage view draws, and the input calls the view makes. The driver reports
//  through `report*` intake methods, which land every mutation here on the
//  main actor.
//

import Combine
import CoreGraphics
import Foundation
import Logger
import Synchronization
#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
public final class RemoteDesktopSession: ObservableObject, Identifiable {
    public let id: UUID = .init()
    /// The server as saved when the session last connected.
    public private(set) var machine: RDMachine
    public let protocolType: RDMachine.RemoteDesktopProtocolType

    @Published public private(set) var phase: RemoteDesktopPhase = .idle
    /// The latest decoded frame, already scaled to the remote framebuffer.
    /// Not published: a frame redraws the canvas (`onFrame`), not the
    /// controls around it, which are drawn again on every publish.
    public private(set) var framePicture: RemoteDesktopPicture?
    @Published public private(set) var framebufferSize: CGSize = .zero
    @Published public private(set) var desktopName: String = ""
    /// Every display the host reports; empty until a multi-monitor host answers.
    @Published public private(set) var displays: [RemoteDisplayInfo] = []
    @Published public private(set) var selectedDisplayID: Int = 0
    /// The host's pointer; not published, it moves with every pointer
    /// move (`onCursor`).
    public private(set) var remoteCursor: RemoteCursorInfo?
    /// Who draws the frames and cursor (canvases; more than one while a
    /// page is shown twice), each held weakly, called on the main actor.
    private var frameObservers: [FrameObserver] = []

    private struct FrameObserver {
        weak var owner: AnyObject?
        let frame: (RemoteDesktopPicture?, CGSize) -> Void
        let cursor: (RemoteCursorInfo?) -> Void
    }

    /// `owner`'s calls for every frame and cursor change, until it goes
    /// away or stops; a second call for the same owner replaces the first.
    public func observeFrames(by owner: AnyObject, frame: @escaping (RemoteDesktopPicture?, CGSize) -> Void, cursor: @escaping (RemoteCursorInfo?) -> Void) {
        frameObservers.removeAll { $0.owner == nil || $0.owner === owner }
        frameObservers.append(FrameObserver(owner: owner, frame: frame, cursor: cursor))
    }

    public func stopObservingFrames(by owner: AnyObject) {
        frameObservers.removeAll { $0.owner == nil || $0.owner === owner }
    }
    /// Measured update rate of the rendered stream.
    @Published public private(set) var fps: Int = 0
    /// Round trip time when the backend measures it.
    @Published public private(set) var rttMs: Int?
    /// Bit rate, loss and route, when the backend measures them.
    @Published public private(set) var network: RemoteDesktopNetwork?
    /// The frame rate, quality and colour asked of the host: the machine's
    /// saved choice, then each one made here.
    @Published public private(set) var streamSettings: RemoteDesktopStreamSettings
    /// Something the stage should say for a moment (a refused setting).
    @Published public private(set) var notice: RemoteDesktopNotice?
    /// What the backend wants shown as a subtitle or progress line.
    @Published public private(set) var statusHint: String = ""
    /// The last clipboard contents the host pushed.
    @Published public private(set) var remoteClipboard: String = ""

    /// The newest text known to be on both clipboards, either direction:
    /// what the host is never given back (its own copy) and what the local
    /// pasteboard is never asked for twice. Clipboard writes are idempotent,
    /// so equality is the whole echo guard.
    private var syncedClipboardText: String?
    /// The pasteboard's change count the sync last saw, so a copy made
    /// before the connection is never pushed.
    private var pasteboardChangeCount = 0
    /// Event-driven clipboard observers active while the session is connected.
    private var clipboardObservers: [NSObjectProtocol] = []

    /// Whether a pointer is currently held, tracked here so the view can
    /// render pressed-state affordances without asking the driver.
    @Published public private(set) var pressedButtons: Set<MouseButton> = []

    /// Watch without touching: pointer, wheel and keys stay local. Turning
    /// it on lets go of any button or key still held on the host.
    @Published public var viewOnly = false {
        didSet {
            guard viewOnly, !oldValue, phase == .connected else { return }
            let held = pressedButtons
            pressedButtons = []
            for button in held {
                driver?.sendPointerButton(button, isDown: false, normalizedX: lastPointer.x, normalizedY: lastPointer.y)
            }
            let keys = heldKeys
            heldKeys = [:]
            for (keyCode, key) in keys {
                driver?.sendKey(keyCode: keyCode, keySym: key.keySym, characters: key.characters, isDown: false)
            }
        }
    }

    /// Keys sent down and not yet up, so view only can release them.
    private var heldKeys: [UInt16: (keySym: UInt32?, characters: String)] = [:]

    private var driver: RemoteDesktopDriver?
    private var fpsWindowStart = Date()
    private var deliveredFrames = 0
    /// Frames and cursors from the driver's threads wait here, the latest
    /// of each, for one trip to the main actor at a time: a main thread
    /// that falls behind skips frames instead of queueing them.
    private nonisolated let mailbox = RemoteDesktopMailbox()
    /// Where the pointer was last sent, normalized.
    private var lastPointer = (x: 0.5, y: 0.5)
    /// Input is dropped while the session is not fully up, or while it is
    /// view only. The clipboard is an explicit action and still goes.
    public var acceptsInput: Bool { phase == .connected && !viewOnly }

    /// Phase changes and who ended a session, to tell a dropped connection
    /// from a closed page in the device's log.

    /// Where the server's saved details are read and written.
    private let store: RayonStore

    public init(machine: RDMachine, protocolType: RDMachine.RemoteDesktopProtocolType, store: RayonStore = .shared) {
        self.machine = machine
        self.protocolType = protocolType
        self.store = store
        streamSettings = RemoteDesktopStreamSettings(machine: machine)
    }

    /// Builds the backend and starts connecting.
    public func connect() {
        guard phase == .idle || phase.isTerminal else { return }
        // Details saved since (a corrected password, another window's
        // stream choice): a reconnect uses them, not those it opened with.
        if let saved = store.machine(machine.id) {
            machine = saved
            streamSettings = RemoteDesktopStreamSettings(machine: saved)
        }
        if let existing = driver {
            existing.stop()
            driver = nil
        }
        guard let made = RemoteDesktopDriverFactory.make(for: machine, session: self) else {
            phase = .failed(protocolType == .none
                ? String(localized: "This server has no remote desktop configured.", bundle: .module)
                : String(localized: "\(protocolType.displayName) is not available in this build.", bundle: .module))
            return
        }
        driver = made
        phase = .connecting(String(localized: "Opening connection", bundle: .module))
        made.start(session: self)
    }

    /// Tears the session down; called when the page closes or the user taps
    /// disconnect.
    public func disconnect() {
        Logger.remoteDesktop.infoFile("disconnect \(self.machine.id) in \(case: self.phase)")
        stopClipboardWatch()
        driver?.stop()
        driver = nil
        if !phase.isTerminal {
            phase = .closed(nil)
        }
    }

    // MARK: - Input (called by the stage view)

    public func pointerMoved(normalizedX: Double, normalizedY: Double) {
        guard acceptsInput, let (x, y) = Self.onScreen(normalizedX, normalizedY) else { return }
        lastPointer = (x, y)
        driver?.sendPointerMove(normalizedX: x, normalizedY: y)
    }

    public func pointerButton(_ button: MouseButton, isDown: Bool, normalizedX: Double, normalizedY: Double) {
        guard acceptsInput else { return }
        // A position that is no number keeps the last one: a release must
        // still go out.
        let (x, y) = Self.onScreen(normalizedX, normalizedY) ?? lastPointer
        lastPointer = (x, y)
        if isDown { pressedButtons.insert(button) } else { pressedButtons.remove(button) }
        driver?.sendPointerButton(button, isDown: isDown, normalizedX: x, normalizedY: y)
    }

    public func scrolled(deltaX: Double, deltaY: Double, normalizedX: Double, normalizedY: Double) {
        guard acceptsInput, deltaX.isFinite, deltaY.isFinite, deltaX != 0 || deltaY != 0 else { return }
        let (x, y) = Self.onScreen(normalizedX, normalizedY) ?? lastPointer
        driver?.sendScroll(deltaX: deltaX, deltaY: deltaY, normalizedX: x, normalizedY: y)
    }

    /// A normalized position clamped onto the screen; nil when it is no
    /// number at all, which no driver may be handed (VNC traps on it).
    nonisolated static func onScreen(_ x: Double, _ y: Double) -> (x: Double, y: Double)? {
        guard x.isFinite, y.isFinite else { return nil }
        return (min(max(x, 0), 1), min(max(y, 0), 1))
    }

    public func keyPressed(keyCode: UInt16, keySym: UInt32?, characters: String, isDown: Bool) {
        guard acceptsInput else { return }
        if isDown { heldKeys[keyCode] = (keySym, characters) } else { heldKeys[keyCode] = nil }
        driver?.sendKey(keyCode: keyCode, keySym: keySym, characters: characters, isDown: isDown)
    }

    public func typeText(_ text: String) {
        guard acceptsInput else { return }
        driver?.sendText(text)
    }

    /// Replays a key sequence (a Special Keys entry, Ctrl+Alt+Del…).
    public func sendKeys(_ strokes: [RemoteDesktopKeyStroke]) {
        for stroke in strokes {
            keyPressed(keyCode: stroke.keyCode, keySym: stroke.keySym, characters: stroke.characters, isDown: stroke.isDown)
        }
    }

    public func pushClipboard(_ text: String) {
        guard phase == .connected else { return }
        syncedClipboardText = text
        pasteboardChangeCount = RemoteDesktopClipboard.changeCount
        driver?.sendClipboard(text)
    }

    // MARK: - Clipboard sharing

    /// Syncs the local pasteboard to the host if `changeCount` changed since
    /// the last check. Triggered by pasteboard / app-activation / window-key
    /// notifications and before explicit clipboard actions (zero timers).
    public func syncLocalClipboardIfChanged() {
        guard phase == .connected else { return }
        let count = RemoteDesktopClipboard.changeCount
        guard count != pasteboardChangeCount else { return }
        pasteboardChangeCount = count
        #if canImport(UIKit)
            guard UIPasteboard.general.hasStrings else { return }
        #endif
        guard let text = RemoteDesktopClipboard.read(), !text.isEmpty else { return }
        remoteClipboard = text
        guard text != syncedClipboardText else { return }
        syncedClipboardText = text
        // The VNC client watches the pasteboard itself. Its driver sends by
        // writing the text there, which would strip what was just copied of
        // its formatting, pictures and files.
        guard protocolType != .vnc else { return }
        driver?.sendClipboard(text)
    }

    private func startClipboardWatch() {
        guard clipboardObservers.isEmpty else { return }
        pasteboardChangeCount = RemoteDesktopClipboard.changeCount
        syncedClipboardText = nil
        let center = NotificationCenter.default
        let names: [Notification.Name]
        #if canImport(UIKit)
            names = [
                UIPasteboard.changedNotification,
                UIApplication.didBecomeActiveNotification,
            ]
        #elseif canImport(AppKit)
            names = [
                NSApplication.didBecomeActiveNotification,
                NSWindow.didBecomeKeyNotification,
            ]
        #else
            names = []
        #endif
        clipboardObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncLocalClipboardIfChanged()
                }
            }
        }
    }

    private func stopClipboardWatch() {
        let center = NotificationCenter.default
        for observer in clipboardObservers {
            center.removeObserver(observer)
        }
        clipboardObservers.removeAll()
    }

    public func switchDisplay(_ displayID: Int) {
        driver?.selectDisplay(displayID)
    }

    /// The display after the one in view, round to the first.
    public func nextDisplay() {
        guard displays.count > 1 else { return }
        let index = displays.firstIndex { $0.id == selectedDisplayID } ?? -1
        switchDisplay(displays[(index + 1) % displays.count].id)
    }

    /// Whether the host can be given a display of our own (UU virtual screens).
    public var canAddDisplays: Bool { protocolType == .uuRemote && phase == .connected }

    public func addVirtualDisplay(width: Int, height: Int) {
        guard canAddDisplays else { return }
        driver?.addVirtualDisplay(width: width, height: height)
    }

    public func removeVirtualDisplay(_ displayID: Int) {
        driver?.removeVirtualDisplay(displayID)
    }

    /// A new frame rate, quality or colour: shown checked at once, saved
    /// with the machine (only those fields of its record as it is now),
    /// and asked of the host when connected or on the next connection.
    public func setStreamSettings(_ settings: RemoteDesktopStreamSettings) {
        guard settings != streamSettings else { return }
        streamSettings = settings
        save(settings)
        driver?.updateStream(settings)
    }

    private func save(_ settings: RemoteDesktopStreamSettings) {
        store.updateMachine(machine.id) { record in
            record.uuFPS = settings.fps
            record.uuQuality = settings.quality
            record.uuTrueColor = settings.trueColor
        }
    }

    /// The fastest the screen this runs on refreshes.
    public static func localRefreshRate() -> Int {
        #if canImport(UIKit)
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }
                .max() ?? 60
        #elseif canImport(AppKit)
            NSScreen.main?.maximumFramesPerSecond ?? 60
        #else
            60
        #endif
    }

    /// Full redraw; also useful as a "stuck?" nudge.
    public func refresh() {
        driver?.requestKeyframeOrRefresh()
    }

    // MARK: - Driver intake (nonisolated; each lands on the main actor)

    /// Reports where the driver is in its lifetime.
    nonisolated public func reportPhase(_ phase: RemoteDesktopPhase, hint: String? = nil) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.phase != phase {
                Logger.remoteDesktop.infoFile("\(self.machine.id): \(case: phase) \(private: "\(phase) \(hint ?? "")")")
                self.phase = phase
                if phase == .connected {
                    startClipboardWatch()
                } else {
                    stopClipboardWatch()
                }
            }
            if let hint, hint != self.statusHint { self.statusHint = hint }
        }
    }

    /// Reports a new or updated frame. `frame` may be nil for a metadata-only
    /// update (resize, cursor move).
    nonisolated public func reportFrame(_ frame: RemoteDesktopPicture?, size: CGSize, desktopName: String? = nil) {
        if mailbox.post(frame: frame, size: size, desktopName: desktopName) { scheduleDelivery() }
    }

    /// Reports the displays the host exposes and which is in view.
    nonisolated public func reportDisplays(_ displays: [RemoteDisplayInfo], selected: Int) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.displays != displays { self.displays = displays }
            if self.selectedDisplayID != selected { self.selectedDisplayID = selected }
        }
    }

    /// Reports a remote-drawn cursor (nil hides the overlay).
    nonisolated public func reportCursor(_ cursor: RemoteCursorInfo?) {
        if mailbox.post(cursor: cursor) { scheduleDelivery() }
    }

    nonisolated private func scheduleDelivery() {
        Task { @MainActor [weak self] in self?.deliver() }
    }

    /// What the mailbox holds, to the canvas; the frame rate once a second.
    private func deliver() {
        let mail = mailbox.take()
        if let cursor = mail.cursor {
            remoteCursor = cursor
            for observer in frameObservers where observer.owner != nil { observer.cursor(cursor) }
        }
        guard let frame = mail.frame else { return }
        if let picture = frame.picture {
            framePicture = picture
            deliveredFrames += 1
        }
        if framebufferSize != frame.size { framebufferSize = frame.size }
        if let name = frame.desktopName, name != desktopName { desktopName = name }
        for observer in frameObservers where observer.owner != nil { observer.frame(framePicture, frame.size) }
        let now = Date()
        if now.timeIntervalSince(fpsWindowStart) >= 1 {
            _ = mailbox.takeFrameCount()
            let rate = Int((Double(deliveredFrames) / now.timeIntervalSince(fpsWindowStart)).rounded())
            deliveredFrames = 0
            if rate != fps { fps = rate }
            fpsWindowStart = now
        }
    }

    /// Reports a measured round trip.
    nonisolated public func reportRTT(_ ms: Int?) {
        Task { @MainActor [weak self] in
            guard let self, self.rttMs != ms else { return }
            self.rttMs = ms
        }
    }

    /// Reports the connection's bit rate, loss and route.
    nonisolated public func reportNetwork(_ network: RemoteDesktopNetwork?) {
        Task { @MainActor [weak self] in
            guard let self, self.network != network else { return }
            self.network = network
        }
    }

    /// Reports clipboard text arriving from the host. A copy on the host is
    /// a copy here: the shared clipboard is one, so the text lands on the
    /// local pasteboard — guarded against the echo of a local copy coming
    /// back, and against overwriting with what is already there.
    nonisolated public func reportRemoteClipboard(_ text: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.remoteClipboard = text
            syncedClipboardText = text
            if RemoteDesktopClipboard.read() != text {
                RemoteDesktopClipboard.write(text)
            }
            pasteboardChangeCount = RemoteDesktopClipboard.changeCount
        }
    }

    /// Reports something to tell the person for a moment.
    nonisolated public func reportNotice(_ text: String) {
        Task { @MainActor [weak self] in self?.notice = RemoteDesktopNotice(text) }
    }

    /// The host changed what was asked (true colour it cannot send): the
    /// settings as they are now, saved, and why.
    nonisolated public func reportStreamChanged(_ settings: RemoteDesktopStreamSettings, notice: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.streamSettings = settings
            self.save(settings)
            self.notice = RemoteDesktopNotice(notice)
        }
    }

    /// The host refused the stream settings: back to `previous`, saved
    /// too, and why.
    nonisolated public func reportStreamRefused(_ previous: RemoteDesktopStreamSettings, reason: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.streamSettings = previous
            self.save(previous)
            self.notice = RemoteDesktopNotice(reason)
        }
    }

    /// Reports a single line the backend wants surfaced (progress detail).
    nonisolated public func reportHint(_ text: String) {
        Task { @MainActor [weak self] in
            guard let self, self.statusHint != text else { return }
            self.statusHint = text
        }
    }
}

/// The latest frame and cursor a driver reported, until the main actor
/// takes them; `post` says when a trip there is to be made.
final class RemoteDesktopMailbox: Sendable {
    struct Frame: Sendable {
        var picture: RemoteDesktopPicture?
        var size: CGSize
        var desktopName: String?
    }

    private struct State {
        var frame: Frame?
        var cursor: RemoteCursorInfo??
        var scheduled = false
        var frameCount = 0

        /// True the first time since the last take.
        mutating func schedule() -> Bool {
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
    }

    private let state = Mutex(State())

    /// A frame replacing any not yet taken; one without a picture keeps the
    /// waiting one's picture. True when the main actor is to be asked over.
    func post(frame picture: RemoteDesktopPicture?, size: CGSize, desktopName: String?) -> Bool {
        state.withLock { state in
            state.frameCount += picture == nil ? 0 : 1
            state.frame = Frame(
                picture: picture ?? state.frame?.picture,
                size: size,
                desktopName: desktopName ?? state.frame?.desktopName
            )
            return state.schedule()
        }
    }

    func post(cursor new: RemoteCursorInfo?) -> Bool {
        state.withLock { state in
            state.cursor = .some(new)
            return state.schedule()
        }
    }

    func take() -> (frame: Frame?, cursor: RemoteCursorInfo??) {
        state.withLock { state in
            defer {
                state.frame = nil
                state.cursor = nil
                state.scheduled = false
            }
            return (state.frame, state.cursor)
        }
    }

    /// Frames posted since the last call, taken or skipped.
    func takeFrameCount() -> Int {
        state.withLock { state in
            defer { state.frameCount = 0 }
            return state.frameCount
        }
    }
}

public extension RemoteDesktopPhase {
    /// Terminal states: the driver will not advance further on its own.
    var isTerminal: Bool {
        switch self {
        case .closed, .failed: return true
        default: return false
        }
    }
}

public extension RDMachine.RemoteDesktopProtocolType {
    var displayName: String {
        switch self {
        case .none: return String(localized: "None", bundle: .module)
        case .vnc: return "VNC"
        case .uuRemote: return "UU Remote"
        }
    }
}


/// The system pasteboard's plain text and change count, shared by the
/// session's clipboard sync and the stage's clipboard actions.
public enum RemoteDesktopClipboard {
    public static var changeCount: Int {
        #if canImport(UIKit)
            UIPasteboard.general.changeCount
        #elseif canImport(AppKit)
            NSPasteboard.general.changeCount
        #else
            0
        #endif
    }

    public static func read() -> String? {
        #if canImport(UIKit)
            UIPasteboard.general.string
        #elseif canImport(AppKit)
            NSPasteboard.general.string(forType: .string)
        #else
            nil
        #endif
    }

    public static func write(_ text: String) {
        #if canImport(UIKit)
            UIPasteboard.general.string = text
        #elseif canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
