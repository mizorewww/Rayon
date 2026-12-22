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

    /// Tells it from its host's other terminals. It keeps it, whatever is
    /// opened, closed or split beside it.
    public internal(set) var number = 1
    /// The title its shell set.
    @Published public var navigationSubtitle: String = ""
    /// The name the person gave it, which no program changes.
    @Published public var customTitle: String?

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

    public enum Phase: Equatable, Sendable {
        /// Signing in and opening the first shell.
        case connecting
        case running
        /// The connection dropped and is being made again.
        case reconnecting(Retry)
        /// `reconnect()` starts over.
        case ended(Ending)
    }

    public struct Retry: Equatable, Sendable {
        public let attempt: Int
        /// When the attempt begins; nil once it has.
        public let begins: Date?
    }

    public enum Ending: Equatable, Sendable {
        /// The shell exited, or the person closed or stopped it.
        case closed
        /// It never opened; the terminal's text says why.
        case failed
        case lost(lastAnswer: Date)
    }

    /// Where the session stands: the one place that says it.
    @Published public private(set) var phase: Phase = .connecting {
        didSet {
            wake?.yield()
            TerminalManager.shared.updateConnectedMachines()
        }
    }

    public var closed: Bool {
        if case .ended = phase { true } else { false }
    }

    public var isReconnecting: Bool {
        if case .reconnecting = phase { true } else { false }
    }

    /// A session that has ended stays ended.
    func move(to next: Phase) {
        guard !closed, phase != next else { return }
        phase = next
    }

    /// When the server was last heard, while it leaves Rayon's asks
    /// unanswered. Nothing is closed yet.
    @Published public internal(set) var silentSince: Date?

    /// What the server was found to know; the same after reconnecting.
    private var terminalType: String?
    /// A shell ran in this terminal before.
    private var hadShell = false

    /// The pause before the next attempt to reconnect.
    var pause: Task<Void, Never>?

    /// What happened last while no page showed this terminal.
    @Published public private(set) var unseen: TerminalEvent? {
        didSet { if unseen == nil, oldValue != nil { TerminalManager.shared.onSeen?(self) } }
    }
    public private(set) var isShown = false
    /// A muted terminal marks nothing and alerts nobody.
    @Published public var isMuted = false {
        didSet { if isMuted { unseen = nil } }
    }

    /// How far a program in it says it is.
    @Published public private(set) var progress: TerminalProgress?
    private var progressExpiry: Task<Void, Never>?

    /// Whether a page shows this terminal, and whether it takes the
    /// keyboard: only a shown one draws.
    public func setShown(_ shown: Bool, focus: Bool) {
        isShown = shown
        if shown, unseen != nil { unseen = nil }
        termInterface.setActive(shown, focus: focus)
    }

    func tell(of event: TerminalEvent, message: String? = nil) {
        guard !isMuted else { return }
        if !isShown { unseen = event }
        TerminalManager.shared.onEvent?(self, event, message)
    }

    /// As the person sees fit, whatever happened in it.
    public func setUnread(_ unread: Bool) {
        unseen = unread ? unseen ?? .bell : nil
    }

    func receive(_ report: TerminalReport) {
        switch report {
        case let .progress(value):
            progress = value
            progressExpiry?.cancel()
            // A program that died does not say that it is done. Ghostty waits
            // as long.
            progressExpiry = value == nil ? nil : Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { self?.progress = nil }
            }
        case let .commandFinished(exitCode, duration):
            progress = nil
            guard duration >= TerminalEvent.longCommand else { return }
            tell(of: (exitCode ?? 0) == 0 ? .commandFinished : .commandFailed)
        case let .message(text):
            tell(of: .message, message: text)
        case let .link(address):
            TerminalManager.shared.onLink?(self, address)
        }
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
        // What is typed at a shell that is gone must not reach the next one.
        guard !closed, !isReconnecting else { return }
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
            self?.tell(of: .bell)
        }
        termInterface.setupReportChain { [weak self] report in
            self?.receive(report)
        }
        termInterface.setupClipboardChain { [weak self] question in
            guard let self else { return }
            TerminalManager.shared.onClipboardQuestion?(self, question)
        }
        termInterface.setupSizeChain { [weak self] size in
            self?.terminalSize = size
        }

        let task = Task { [self] in
            let ending: Ending
            if remoteType == .local {
                #if os(macOS)
                    ending = await runLocalTerminal()
                #else
                    putInformation("[!] \(String(localized: "Local shell is only supported on macOS.", bundle: .module))")
                    ending = .failed
                #endif
            } else if machine.isUURemoteDevice {
                ending = await runUURemoteTerminal()
            } else {
                ending = await runSSHTerminal()
            }
            guard !closed else { return }
            // Cancelled, it was the person who stopped it. Finishing cancels
            // this task too.
            let wasStopped = Task.isCancelled
            finish(ending)
            if case .lost = ending, !wasStopped { tell(of: .connectionLost) }
        }
        ssh.task = task
    }

    private func runSSHTerminal() async -> Ending {
        do {
            let lease = try await SSHConnectionPool.shared.lease(for: machine) { [weak self] hint in
                self?.putInformation(hint)
            }
            var ending = await runShell(on: lease)
            var outage = Outage()
            while case let .lost(lastAnswer) = ending, let lease = await connectAgain(outage) {
                let opened = SuspendingClock.now
                ending = await runShell(on: lease)
                // One that keeps dropping is still the same outage.
                if SuspendingClock.now - opened > .seconds(30) { outage = Outage() }
                if case .failed = ending { ending = .lost(lastAnswer: lastAnswer) }
            }
            return ending
        } catch {
            // A cancelled one was closed by the person.
            if !Task.isCancelled { putInformation(error.localizedDescription.replacingOccurrences(of: "\n", with: "\r\n")) }
            return .failed
        }
    }

    /// Opens a shell on the connection and runs it to its end.
    private func runShell(on lease: SSHLease) async -> Ending {
        defer { lease.release() }
        guard !closed else { return .closed }
        let connection = lease.connection

        if remoteType == .machine {
            let banner = connection.serverVersion.isEmpty ? String(localized: "No Banner", bundle: .module) : connection.serverVersion
            RayonStore.shared.noteConnected(machine.id, banner: banner)
        }

        let terminalType = if hadShell, let terminalType { terminalType } else { await prepareTerminalType(on: connection) }
        self.terminalType = terminalType
        let size = Self.usableSize(terminalSize)
        let shell: SSHShell
        do {
            shell = try await connection.openShell(terminalType: terminalType, columns: Int(size.width), rows: Int(size.height))
        } catch {
            putInformation("[!] " + error.localizedDescription)
            return .failed
        }
        let (input, continuation) = AsyncStream<ByteBuffer>.makeStream()
        ssh.shell = shell
        ssh.input = continuation
        move(to: .running)
        if hadShell {
            let now = Date().formatted(date: .omitted, time: .shortened)
            putInformation("\u{1B}[2m\(String(localized: "Reconnected at \(now). This is a new shell: what ran in the old one ended with it.", bundle: .module))\u{1B}[0m")
        }
        hadShell = true
        let listening = Task { [weak self] in
            for await since in connection.silences { self?.silentSince = since }
        }
        defer {
            listening.cancel()
            silentSince = nil
        }
        if !dataBuffer.isEmpty { continuation.yield(ByteBuffer(string: dataBuffer)) }
        dataBuffer = ""
        // The renderer's size may have changed while the shell opened.
        let current = Self.usableSize(terminalSize)
        if current != size { shell.resize(columns: Int(current.width), rows: Int(current.height)) }
        var status: Int32?
        var failure: Error?
        do {
            // Ghostty's VT parser handles streaming UTF-8 bytes across packet
            // boundaries directly and queues output from any thread.
            status = try await shell.run(input: input) { [weak self] chunk in
                guard chunk.readableBytes > 0, let termInterface = self?.termInterface else { return }
                termInterface.write(Data(chunk.readableBytesView))
                // The server is asked for more only after this returns.
                await termInterface.waitForRoom()
            }
        } catch {
            failure = error
        }
        ssh.shell = nil
        ssh.input = nil
        progress = nil
        Logger.terminal.infoFile("terminal \(id) for \(machine.id) ended")
        guard !closed else { return .closed }
        let lastAnswer = silentSince ?? Date()
        // A dropped connection ends the shell too, before it reads as
        // closed, so the server is asked.
        if status == nil, await !connection.answers(within: .seconds(3)) { return .lost(lastAnswer: lastAnswer) }
        if let failure {
            putInformation("[!] \(String(localized: "The shell ended (\(SSHTransport.describe(failure))).", bundle: .module))")
        }
        return .closed
    }

    // MARK: - RECONNECTING

    /// From when a connection dropped until one holds again. Time asleep
    /// does not count towards giving up.
    private final class Outage {
        let began = SuspendingClock.now
        var attempts = 0
    }

    /// Connects until it works; nil when reconnecting is off, was stopped or
    /// given up, or the server turned the sign-in down.
    private func connectAgain(_ outage: Outage) async -> SSHLease? {
        // The program that had the screen is gone with its shell, and so is
        // whoever the last keys were for.
        termInterface.write(Self.modeReset)
        discardPendingInput()
        guard AppSettings.reconnects.value else { return nil }
        while !closed, !Task.isCancelled {
            outage.attempts += 1
            let delay = Self.reconnectDelay(before: outage.attempts)
            if let limit = AppSettings.reconnectLimit.value.duration, SuspendingClock.now - outage.began + delay > limit { return nil }
            move(to: .reconnecting(Retry(attempt: outage.attempts, begins: Date(timeIntervalSinceNow: Double(delay.components.seconds)))))
            await pause(for: delay)
            guard !closed, !Task.isCancelled else { return nil }
            move(to: .reconnecting(Retry(attempt: outage.attempts, begins: nil)))
            do {
                return try await SSHConnectionPool.shared.lease(for: machine, background: true)
            } catch let error as RDMachine.SSHFailure where error.unreachable {
                Logger.terminal.infoFile("terminal \(id) attempt \(outage.attempts): server unreachable")
            } catch {
                if !Task.isCancelled { putInformation("[!] " + error.localizedDescription.replacingOccurrences(of: "\n", with: "\r\n")) }
                return nil
            }
        }
        return nil
    }

    /// 1, 2, 4, 8, then every 15 seconds.
    nonisolated static func reconnectDelay(before attempt: Int) -> Duration {
        .seconds(attempt > 4 ? 15 : 1 << (attempt - 1))
    }

    private func pause(for delay: Duration) async {
        let pause = Task { _ = try? await Task.sleep(for: delay, clock: .suspending) }
        self.pause = pause
        await withTaskCancellationHandler { await pause.value } onCancel: { pause.cancel() }
        self.pause = nil
    }

    /// Skips the rest of the pause.
    public func reconnectNow() {
        pause?.cancel()
    }

    public func stopReconnecting() {
        guard isReconnecting else { return }
        ssh.task?.cancel()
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

    /// The session came to its end by itself, not by `shutdown()`.
    private func finish(_ ending: Ending) {
        putInformation("")
        if case .lost = ending {
            putInformation("[!] \(String(localized: "The connection to \(displayName) was lost.", bundle: .module))")
        } else {
            putInformation("[*] \(String(localized: "Connection Closed", bundle: .module))")
        }
        end(ending)
    }

    private func end(_ ending: Ending) {
        termInterface.write(Self.modeReset)
        discardPendingInput()
        phase = .ended(ending)
        endSSH()
    }

    public func shutdown() {
        end(.closed)
        destroyedSession = true
    }
}
