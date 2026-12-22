//
//  TerminalContext.swift
//  RayonModule
//
//  Shared SSH, local and UU Remote terminal session context across macOS and iOS.
//

import Foundation
import NIOCore
import os
import RayonSSH
import RayonTerminal
import SwiftUI
import Logger

/// The session's state lives on the main actor, like the interface showing
/// it; the shell's input and output stream past it on their own.
@MainActor
public final class TerminalContext: ObservableObject, Identifiable, Equatable {
    public nonisolated let id = UUID()

    public var navigationTitle: String {
        switch remoteType {
        case .machine: return machine.shortDescription(withComment: false)
        case .command: return command?.command ?? String(localized: "Unknown Command", bundle: .module)
        case .local: return String(localized: "Local Terminal", bundle: .module)
        }
    }

    public var firstConnect = true
    @Published public var destroyedSession = false {
        didSet {
            if destroyedSession {
                endSSH()
            }
        }
    }

    @Published public var navigationSubtitle: String = ""

    private var title: String {
        didSet { navigationSubtitle = title }
    }

    public enum RemoteType: Sendable {
        case machine
        case command
        case local
    }

    public let remoteType: RemoteType

    public let machine: RDMachine
    public let command: SSHCommandReader?

    /// The SSH shell while one runs: what typing and resizing reach.
    /// Local and UU Remote terminals never have one.
    struct SSHState {
        var shell: SSHShell?
        var input: AsyncStream<ByteBuffer>.Continuation?
        var task: Task<Void, Never>?
    }

    var ssh = SSHState()

    /// On a UU Remote device: the host's session this tab shows.
    public var uuSessionID: UInt32?

    /// The Ghostty terminal view this session writes output to and takes input from.
    public nonisolated let termInterface = RayonTerminalView()

    // MARK: - SHELL CONTEXT

    public enum Phase: Sendable {
        /// Signing in, opening the shell, or picking a dropped session up again.
        case connecting
        case running
        /// The shell ended, or never opened. `reconnect()` starts over.
        case ended
    }

    /// Where the session stands: the one place that says it.
    @Published public private(set) var phase: Phase = .connecting {
        didSet { wake?.yield() }
    }

    public var closed: Bool { phase == .ended }

    /// The shell answers, or its connection dropped and is being restored;
    /// a session that has ended stays ended.
    func setRunning(_ running: Bool) {
        guard !closed, (phase == .running) != running else { return }
        phase = running ? .running : .connecting
    }

    /// The bell rang while no page showed this terminal.
    @Published public private(set) var hasUnseenBell = false
    private var isShown = false

    /// Whether a page shows this terminal, and whether it takes the
    /// keyboard: only a shown one draws.
    public func setShown(_ shown: Bool, focus: Bool) {
        isShown = shown
        if shown, hasUnseenBell { hasUnseenBell = false }
        termInterface.setActive(shown, focus: focus)
    }

    func bellRang() {
        if !isShown, !hasUnseenBell { hasUnseenBell = true }
        TerminalManager.shared.onEvent?(self, .bell, nil)
    }

    @Published public var interfaceToken: UUID = .init()

    public nonisolated static let defaultTerminalSize = CGSize(width: 80, height: 40)

    /// Wakes a local or UU Remote terminal's loop: on typing, a resize and
    /// closing the tab. Finishing it ends the loop.
    var wake: AsyncStream<Void>.Continuation?
    /// The UU terminal behind this tab, when it is one.
    var uuTerminalLink: UUTerminalLink?

    public var terminalSize: CGSize = defaultTerminalSize {
        didSet {
            if let shell = ssh.shell {
                let size = Self.usableSize(terminalSize)
                shell.resize(columns: Int(size.width), rows: Int(size.height))
            }
            wake?.yield()
        }
    }

    /// A stream for `wake` that keeps one wake-up at most: each look
    /// handles everything that piled up before it.
    func makeWakeStream() -> (AsyncStream<Void>, AsyncStream<Void>.Continuation) {
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.wake = wake
        return (wakes, wake)
    }

    /// A size too small to be real is the renderer not laid out yet.
    nonisolated static func usableSize(_ size: CGSize) -> CGSize {
        size.width < 8 || size.height < 8 ? defaultTerminalSize : size
    }

    private var dataBuffer: String = ""

    public func getBuffer() -> String {
        defer { dataBuffer = "" }
        return dataBuffer
    }

    public func insertBuffer(_ str: String) {
        guard !closed else { return }
        if let input = ssh.input {
            input.yield(ByteBuffer(string: str))
            return
        }
        dataBuffer += str
        wake?.yield()
    }

    // MARK: SHELL CONTEXT -

    public init(machine: RDMachine, resuming uuSession: UInt32? = nil, startImmediately: Bool = true) {
        self.machine = machine
        command = nil
        remoteType = .machine
        title = machine.name
        uuSessionID = uuSession
        termInterface.setTerminalFontSize(with: AppSettings.terminalFontSize.value)
        if startImmediately { Task { self.processBootstrap() } }
    }

    public init(command: SSHCommandReader) {
        machine = command.machine
        self.command = command
        title = command.command
        remoteType = .command
        termInterface.setTerminalFontSize(with: AppSettings.terminalFontSize.value)
        Task { self.processBootstrap() }
    }

    public init(localShell: Bool = true) {
        machine = RDMachine(name: String(localized: "Local Terminal", bundle: .module))
        command = nil
        title = String(localized: "Local Terminal", bundle: .module)
        remoteType = .local
        termInterface.setTerminalFontSize(with: AppSettings.terminalFontSize.value)
        if localShell { Task { self.processBootstrap() } }
    }

    public nonisolated static func == (lhs: TerminalContext, rhs: TerminalContext) -> Bool {
        lhs.id == rhs.id
    }

    public nonisolated func putInformation(_ str: String) {
        if str.isEmpty {
            termInterface.write("\r\n")
        } else {
            termInterface.write("\r\n" + str + "\r\n")
        }
    }

    public func processBootstrap() {
        if firstConnect {
            firstConnect = false
            if AppSettings.showsSessionOnConnect.value {
                TerminalManager.shared.onAutoOpen?(self)
            }
        }

        discardPendingInput()

        Logger.terminal.infoFile("terminal \(id) opening for \(machine.id)")
        if remoteType != .local {
            putInformation("[*] \(String(localized: "Creating Connection", bundle: .module))")
        }
        phase = .connecting

        termInterface.setupBufferChain { [weak self] buffer in
            self?.insertBuffer(buffer)
        }
        termInterface.setupTitleChain { [weak self] str in
            self?.title = str
        }
        termInterface.setupBellChain { [weak self] in
            self?.bellRang()
        }
        termInterface.setupClipboardChain { [weak self] question in
            guard let self else { return }
            TerminalManager.shared.onClipboardQuestion?(self, question)
        }
        termInterface.setupSizeChain { [weak self] size in
            self?.terminalSize = size
        }

        let task = Task { [self] in
            if remoteType == .local {
                #if os(macOS)
                    await runLocalTerminal()
                #else
                    putInformation("[!] \(String(localized: "Local shell is only supported on macOS.", bundle: .module))")
                #endif
            } else if machine.isUURemoteDevice {
                await runUURemoteTerminal()
            } else {
                await runSSHTerminal()
            }
            // Not one the person closed.
            let ended = !closed
            processShutdown(exitFromShell: true)
            if ended { TerminalManager.shared.onEvent?(self, .connectionLost, nil) }
        }
        ssh.task = task
    }

    private func runSSHTerminal() async {
        let lease: SSHLease
        do {
            lease = try await SSHConnectionPool.shared.lease(for: machine) { [weak self] hint in
                self?.putInformation(hint)
            }
        } catch {
            // A cancelled one was closed by the person.
            if !Task.isCancelled { putInformation(error.localizedDescription.replacingOccurrences(of: "\n", with: "\r\n")) }
            return
        }
        defer { lease.release() }
        guard !closed else { return }
        let connection = lease.connection

        if remoteType == .machine {
            let banner = connection.serverVersion.isEmpty ? String(localized: "No Banner", bundle: .module) : connection.serverVersion
            RayonStore.shared.noteConnected(machine.id, banner: banner)
        }

        let terminalType = await prepareTerminalType(on: connection)
        let size = Self.usableSize(terminalSize)
        let shell: SSHShell
        do {
            shell = try await connection.openShell(terminalType: terminalType, columns: Int(size.width), rows: Int(size.height))
        } catch {
            putInformation("[!] " + error.localizedDescription)
            return
        }
        let (input, continuation) = AsyncStream<ByteBuffer>.makeStream()
        ssh.shell = shell
        ssh.input = continuation
        setRunning(true)
        if !dataBuffer.isEmpty { continuation.yield(ByteBuffer(string: dataBuffer)) }
        dataBuffer = ""
        // The renderer's size may have changed while the shell opened.
        let current = Self.usableSize(terminalSize)
        if current != size { shell.resize(columns: Int(current.width), rows: Int(current.height)) }
        do {
            // Ghostty's VT parser handles streaming UTF-8 bytes across packet
            // boundaries directly and queues output from any thread.
            _ = try await shell.run(input: input) { [weak self] chunk in
                guard chunk.readableBytes > 0, let termInterface = self?.termInterface else { return }
                termInterface.write(Data(chunk.readableBytesView))
                // The server is asked for more only after this returns.
                await termInterface.waitForRoom()
            }
        } catch {
            if !closed {
                putInformation("[!] " + Self.shellEndedMessage(error, linkActive: connection.isActive, address: machine.remoteAddress))
            }
        }
        ssh.shell = nil
        ssh.input = nil
        Logger.terminal.infoFile("terminal \(id) for \(machine.id) ended")
    }

    /// Why the shell ended, worded for the person. A dropped connection
    /// fails the shell with swift-nio-ssh's error, whose description is
    /// only "NIOSSHError error 1", and the link may not read as closed yet.
    nonisolated static func shellEndedMessage(_ error: Error, linkActive: Bool, address: String) -> String {
        linkActive
            ? String(localized: "The shell ended (\(SSHTransport.describe(error))).", bundle: .module)
            : String(localized: "The connection to \(address) was lost.", bundle: .module)
    }

    /// Ends the SSH shell, if there is one, from this side.
    func endSSH() {
        let state = ssh
        ssh = SSHState()
        state.input?.finish()
        state.shell?.close()
        state.task?.cancel()
    }

    nonisolated static let modeReset = [
        "\u{1B}[=0;1u",
        // Leaving the alternate screen restores the cursor saved on entering
        // it, and on the main screen Ghostty restores whatever was saved last
        // (the top left when nothing was): what follows then overprints the
        // old output. Saving the cursor first makes that restore a no-op on
        // the main screen; on the alternate one it saves the alternate
        // screen's own slot, and the main screen's still comes back.
        "\u{1B}7\u{1B}[?1049l",
        "\u{1B}[=0;1u",
        "\u{1B}[?1000l\u{1B}[?1002l\u{1B}[?1003l\u{1B}[?1005l\u{1B}[?1006l\u{1B}[?1015l\u{1B}[?1016l",
        "\u{1B}[?1004l\u{1B}[?2004l\u{1B}[?2026l",
        "\u{1B}[>4;0m",
        "\u{1B}[?1l\u{1B}>",
        "\u{1B}[?25h\u{1B}[0m",
    ].joined()

    func discardPendingInput() {
        dataBuffer = ""
    }

    public func processShutdown(exitFromShell: Bool = false) {
        termInterface.write(Self.modeReset)
        discardPendingInput()
        if exitFromShell {
            putInformation("")
            putInformation("[*] \(String(localized: "Connection Closed", bundle: .module))")
        }
        phase = .ended
        endSSH()
    }

    public func shutdown() {
        processShutdown()
        destroyedSession = true
    }
}
