//
//  MonitorSession.swift
//  MachineStatusView
//
//  A live monitor of one server: connects over SSH, samples native system metrics
//  on every refresh and keeps the history for the sparklines.
//

import Foundation
import MachineStatus
import RayonModule
import RayonSSH

/// Throughput samples collected while a monitor is open, one per round.
public struct MonitorHistory: Equatable, Sendable {
    public typealias Sample = Sparkline.Sample
    public static let capacity = 60

    public private(set) var receive: [Sample] = []
    public private(set) var transmit: [Sample] = []
    private var nextSampleID = 0

    public init() {}

    mutating func record(_ status: ServerStatus) {
        // No interface at all means the network section did not come
        // back; that is a gap, not zero traffic.
        guard !status.network.elements.isEmpty else { return }
        let rx = Double(status.totalReceivePerSecond)
        let tx = Double(status.totalTransmitPerSecond)
        guard rx.isFinite || tx.isFinite else { return }
        let sampleID = nextSampleID
        nextSampleID += 1
        Self.push(Sample(id: sampleID, value: rx), to: &receive)
        Self.push(Sample(id: sampleID, value: tx), to: &transmit)
    }

    private static func push(_ sample: Sample, to list: inout [Sample]) {
        guard sample.value.isFinite else { return }
        list.append(sample)
        if list.count > capacity { list.removeFirst(list.count - capacity) }
    }
}

/// Everything a monitor shows, replaced as a whole once per round so the
/// views observing a session redraw once per round.
public struct MonitorSnapshot: Equatable, Sendable {
    public private(set) var status = ServerStatus()
    public private(set) var history = MonitorHistory()

    public init() {}

    /// Only real readings get here: a failed round publishes nothing, so
    /// it never lands in the history as a zero.
    func recording(_ status: ServerStatus) -> MonitorSnapshot {
        var next = self
        next.status = status
        next.history.record(status)
        return next
    }
}

public extension ServerStatus {
    var totalReceivePerSecond: Int {
        network.elements.map(\.rxBytesPerSec).reduce(0, &+)
    }

    var totalTransmitPerSecond: Int {
        network.elements.map(\.txBytesPerSec).reduce(0, &+)
    }

    /// Memory readings are stored in kB (1024-byte blocks) on every platform.
    var memoryUsedKB: Double {
        if let available = memory.memAvailable, available > 0, available <= memory.memTotal {
            return Double(max(0, memory.memTotal - available))
        }
        return Double(max(0, memory.memTotal - memory.memFree - memory.memCached - memory.memBuffers))
    }

    var memoryCacheKB: Double {
        Double(max(0, memory.memCached + memory.memBuffers))
    }

    var memoryUsedPercent: Double {
        guard memory.memTotal > 0 else { return 0 }
        return memory.phyUsed * 100
    }

    var hasData: Bool {
        !system.hostname.isEmpty || memory.memTotal > 0
    }
}

/// What went wrong with a command of one round; the round's probes run concurrently.
private actor RoundTrouble {
    private(set) var timedOut = false
    /// Why the server would not run it.
    private(set) var refusal: String?

    func record(_ error: Error) {
        switch error {
        case SSHError.timedOut, SSHError.channelTimedOut: timedOut = true
        case let SSHError.channelRejected(reason): refusal = reason
        default: break
        }
    }
}

@MainActor
public final class MonitorSession: ObservableObject, Identifiable, Equatable {
    public enum Phase: Equatable {
        case connecting
        case connected
        /// The server left a round without an answer, and the connection
        /// asks whether it is still there; the last reading was at `since`.
        case checking(since: Date)
        /// Connected, but the server does not run the status script (no
        /// POSIX shell, as on Windows OpenSSH). Not retried on its own.
        case unavailable
        case failed(String)
        case closed

        /// Whether the figures count: those of now, or the last ones while
        /// the connection is checked.
        public var hasFigures: Bool {
            switch self {
            case .connected, .checking: true
            case .connecting, .unavailable, .failed, .closed: false
            }
        }
    }

    public nonisolated let id = UUID()
    /// The server's details the connection was made with; `retarget`
    /// replaces them when they were edited since.
    public private(set) var machine: RDMachine
    fileprivate private(set) var connectionKey: String

    @Published public private(set) var phase: Phase = .connecting
    @Published public private(set) var snapshot = MonitorSnapshot()

    public var status: ServerStatus { snapshot.status }
    public var history: MonitorHistory { snapshot.history }

    public var isChecking: Bool {
        if case .checking = phase { true } else { false }
    }

    /// Whether there are figures to show.
    public var hasFigures: Bool { phase.hasFigures && status.hasData }

    private var updateTask: Task<Void, Never>?

    /// A `background` session (the menu bar's) connects as a reconnect
    /// would: nobody opened it just now.
    public init(machine: RDMachine, background: Bool = false) {
        self.machine = machine
        connectionKey = SSHConnectionPool.connectionKey(for: machine)
        updateTask = Task { [weak self] in
            await self?.updateLoop(background: background)
        }
    }

    private init(mirroring source: MonitorSession) {
        machine = source.machine
        connectionKey = ""
        phase = source.phase
        snapshot = source.snapshot
    }

    /// Creates a passive presentation mirror that never opens an SSH connection,
    /// allowing hidden keep-alive Monitor pages to freeze chart updates until shown.
    public static func mirror(of source: MonitorSession) -> MonitorSession {
        MonitorSession(mirroring: source)
    }

    public func syncPresentation(from source: MonitorSession) {
        if machine != source.machine { machine = source.machine }
        if phase != source.phase { phase = source.phase }
        if snapshot != source.snapshot { snapshot = source.snapshot }
    }

    #if DEBUG
        /// A session filled with sample readings that never connects, for checking
        /// layouts (menu bar popover, monitor page) without a server.
        public static func preview(machine: RDMachine) -> MonitorSession {
            MonitorSession(previewing: machine)
        }

        private init(previewing machine: RDMachine) {
            self.machine = machine
            connectionKey = ""
            var status = ServerStatus()
            let core = ServerStatus.ProcessPercentInfo(system: 6.2, user: 18.4, iowait: 1.1, nice: 0.3, sum: 26)
            var cores: [String: ServerStatus.ProcessPercentInfo] = [:]
            for index in 0 ..< 8 {
                let used = Float(13 + index * 6)
                cores["cpu\(index)"] = ServerStatus.ProcessPercentInfo(system: 4, user: used - 5, iowait: 1, nice: 0, sum: used)
            }
            status.processor = ServerStatus.ProcessorInfo(summary: core, cores: cores)
            status.memory = .init(total: 16_384_000, free: 3_100_000, buffers: 420_000, cached: 5_200_000, swapTotal: 4_096_000, swapFree: 3_500_000)
            status.system = .init(release: "Ubuntu 24.04.1 LTS", uptimeInSec: 1_728_000, hostname: "web-01",
                                  runningProcs: 3, totalProcs: 412, load1: 0.82, load5: 0.64, load15: 0.51)
            status.fileSystem = .init(elements: [
                .init(mountPoint: "/", size: "98G", used: "41G", free: "52G", percent: 44),
                .init(mountPoint: "/data", size: "1.8T", used: "1.3T", free: "450G", percent: 74),
            ])
            let processes: [ServerStatus.TopProcess] = [
                .init(pid: 2214, user: "postgres", command: "postgres", cpuPercent: 38.2, memoryPercent: 6.1, residentKB: 1_002_400),
                .init(pid: 1873, user: "www-data", command: "nginx", cpuPercent: 12.6, memoryPercent: 0.4, residentKB: 64_200),
                .init(pid: 3302, user: "app", command: "node", cpuPercent: 9.8, memoryPercent: 3.2, residentKB: 524_800),
                .init(pid: 912, user: "root", command: "dockerd", cpuPercent: 2.1, memoryPercent: 0.9, residentKB: 148_000),
                .init(pid: 1, user: "root", command: "systemd", cpuPercent: 0.1, memoryPercent: 0.1, residentKB: 12_900),
            ]
            status.processes = .init(
                byCPU: processes,
                byMemory: processes.sorted { ($0.residentKB ?? 0) > ($1.residentKB ?? 0) }
            )
            var snapshot = MonitorSnapshot()
            for step in 0 ..< 40 {
                status.network = .init(elements: [
                    .init(device: "eth0", rxBytesPerSec: 1_600_000 + (step % 7) * 260_000, txBytesPerSec: 400_000 + (step % 5) * 90_000),
                    .init(device: "docker0", rxBytesPerSec: 81000, txBytesPerSec: 96000),
                ])
                snapshot = snapshot.recording(status)
            }
            self.snapshot = snapshot
            phase = .connected
        }
    #endif

    public nonisolated static func == (lhs: MonitorSession, rhs: MonitorSession) -> Bool {
        lhs.id == rhs.id
    }

    private var refreshInterval: Int {
        max(1, AppSettings.monitorInterval.value)
    }

    private func setPhase(_ next: Phase) {
        if phase != next { phase = next }
    }

    /// Each round publishes at most one snapshot (plus a phase change when
    /// the connection state moves), so observers redraw once per round.
    /// Samples over the server's pooled connection.
    ///
    /// Every await can outlive a `retarget` or `reconnect`, which cancel
    /// this loop and start another; a cancelled loop stops before it
    /// publishes anything. Its sampler is its own: a cancelled loop's
    /// in-flight sample must not share counters with its successor's.
    private func updateLoop(background startsInBackground: Bool) async {
        let sampler = ServerStatusSampler()
        var failures = 0
        /// When this connection last produced a reading.
        var lastReading: Date?
        var hasReading: Bool { lastReading != nil }
        var countedRemoteOS = false
        var lease: SSHLease?
        defer { lease?.release() }
        /// Whether the next lease is a reconnect nobody asked for: every
        /// one after the first, and the first of a background session.
        var reconnecting = startsInBackground
        while !Task.isCancelled {
            if lease.map({ !$0.connection.isActive }) ?? true {
                lease?.release()
                lease = nil
                // While it tries again by itself, the page goes on saying
                // what is wrong.
                if phase != .connected, failures == 0 { setPhase(.connecting) }
                // Statics and counters belong to the connection; a reconnect may land
                // on a reimaged or different host.
                sampler.resetConnection()
                lastReading = nil
                let background = reconnecting
                reconnecting = true
                do {
                    let leased = try await SSHConnectionPool.shared.lease(for: machine, background: background)
                    lease = leased
                    if Task.isCancelled { break }
                    RayonStore.shared.noteConnected(machine.id, banner: leased.connection.serverVersion)
                } catch {
                    if Task.isCancelled { break }
                    failures += 1
                    setPhase(.failed(error.localizedDescription))
                }
            }
            if Task.isCancelled { break }
            if let connection = lease?.connection {
                if failures == 0, !isChecking { setPhase(.connected) }
                let timeout = Duration.seconds(max(10, refreshInterval * 2))
                // Output counts whatever the exit status: a missing tool fails
                // the script's last command, not its other sections.
                let trouble = RoundTrouble()
                let round = await sampler.sample { command in
                    do {
                        let result = try await connection.execute(command, timeout: timeout)
                        return String(decoding: result.output, as: UTF8.self)
                    } catch {
                        await trouble.record(error)
                        return ""
                    }
                }
                // A loop replaced by reconnect() or ended by shutdown()
                // must not publish over its successor.
                if Task.isCancelled { break }
                if !countedRemoteOS, let kernel = sampler.kernelName {
                    countedRemoteOS = true
                    Telemetry.record(.remoteOS(.init(unameKernel: kernel)))
                }
                switch round {
                case let .status(status):
                    failures = 0
                    lastReading = Date()
                    setPhase(.connected)
                    snapshot = snapshot.recording(status)
                case .baseline:
                    failures = 0
                    lastReading = Date()
                    setPhase(.connected)
                    // Rates need a second reading; take it after a second
                    // instead of a whole interval.
                    try? await Task.sleep(nanoseconds: NSEC_PER_SEC)
                    continue
                case .empty:
                    let timedOut = await trouble.timedOut
                    // One round without an answer is not a dead link: the
                    // terminals on it are only checking it as well. It ends
                    // by itself if the server is gone; if the server is
                    // there, the next round has the word.
                    if let lastReading, timedOut, connection.isActive, !isChecking {
                        setPhase(.checking(since: lastReading))
                        if await connection.answers(within: .seconds(60)) { continue }
                    }
                    // The lease goes either way; the next round, if any,
                    // takes the pool's connection again, a new one if this
                    // one has dropped.
                    var linkAnswers = connection.isActive
                    let refusal = await trouble.refusal
                    // A server that does not answer at all (paused, or a
                    // link that has not noticed it dropped) is out of
                    // reach, not one without a POSIX shell. Asked without
                    // running anything: an account that may not run
                    // commands (internal-sftp, git-shell) answers too.
                    if !hasReading, linkAnswers, !timedOut, refusal == nil {
                        linkAnswers = await connection.answers(within: .seconds(10))
                    }
                    lease?.release()
                    lease = nil
                    if Task.isCancelled { return }
                    guard refusal != nil || Self.emptyRoundIsDeadLink(hasReading: hasReading, linkAnswers: linkAnswers, timedOut: timedOut) else {
                        // Reconnecting would only sign in again (and stamp
                        // the store) every half minute for nothing.
                        setPhase(.unavailable)
                        return
                    }
                    // A dead link would otherwise show its last numbers
                    // as live forever. It fails, and the next round
                    // reconnects.
                    failures += 1
                    setPhase(.failed(refusal ?? (timedOut
                        ? String(localized: "The server took too long to answer the status script.", bundle: .module)
                        : hasReading
                        ? String(localized: "The server stopped answering.", bundle: .module)
                        : String(localized: "The server isn't answering.", bundle: .module))))
                }
            }
            let wait = failures > 0 ? min(30, 5 * failures) : refreshInterval
            // Cancellation from shutdown() lands here right away.
            try? await Task.sleep(nanoseconds: UInt64(wait) * NSEC_PER_SEC)
        }
    }

    /// Whether a round with nothing in it means the link died. A server
    /// that never answered the status script on this connection, but runs
    /// other commands, is reachable and cannot be monitored; one that
    /// answered before, or a link that runs nothing, is out of reach.
    /// A round that ran out of time says nothing about the shell: a hung
    /// network mount under `df` or a loaded server stalls the script, so
    /// it fails and is retried rather than written off.
    nonisolated static func emptyRoundIsDeadLink(hasReading: Bool, linkAnswers: Bool, timedOut: Bool = false) -> Bool {
        hasReading || !linkAnswers || timedOut
    }

    /// Starts over on a new connection, which the person asked for.
    public func reconnect() {
        restart(background: false)
    }

    private func restart(background: Bool) {
        updateTask?.cancel()
        phase = .connecting
        updateTask = Task { [weak self] in
            await self?.updateLoop(background: background)
        }
    }

    public func shutdown() {
        updateTask?.cancel()
        phase = .closed
    }

    /// Starts over on the server's current details: a new connection, and
    /// no readings from the old one (it may have been another host).
    func retarget(machine: RDMachine, connectionKey: String, background: Bool) {
        self.machine = machine
        self.connectionKey = connectionKey
        snapshot = MonitorSnapshot()
        // The restarted loop leases the pool's connection for the new
        // details; the old loop's lease goes with it.
        restart(background: background)
    }
}

/// Owns the running monitors of the app: one session per server, shared
/// by its monitor page and anything else watching it (the macOS menu bar),
/// so the server is never polled over two connections. Main thread, like
/// the views and menu bar items that show the sessions.
@MainActor
public final class MonitorCenter: ObservableObject {
    public static let shared = MonitorCenter()

    /// The sessions whose monitor page is open.
    @Published public private(set) var sessions: [MonitorSession] = []

    /// Every running session, page or not.
    private var running: [MonitorSession] = []
    /// Users other than the page, per session.
    private var holds: [MonitorSession.ID: Int] = [:]

    private init() {}

    public enum BeginError: LocalizedError {
        case malformedMachine

        public var errorDescription: String? {
            switch self {
            case .malformedMachine: return String(localized: "This server's details could not be read.", bundle: .module)
            }
        }
    }

    /// The server's session while its monitor page is open.
    public func session(for machine: RDMachine.ID) -> MonitorSession? {
        sessions.first { $0.machine.id == machine }
    }

    public func session(withID id: MonitorSession.ID) -> MonitorSession? {
        sessions.first { $0.id == id }
    }

    /// Opens the server's monitor page, on its running session if it has one.
    @discardableResult
    public func begin(for machineID: RDMachine.ID) throws -> MonitorSession {
        let session = try runningSession(for: machineID, background: false)
        if !sessions.contains(session) { sessions.append(session) }
        RayonStore.shared.storeRecentIfNeeded(from: machineID)
        Telemetry.record(.feature(.monitorOpened))
        return session
    }

    /// Closes the monitor page; the session keeps running while held.
    public func end(_ id: MonitorSession.ID) {
        sessions.removeAll { $0.id == id }
        stopIfUnused(id)
    }

    /// Keeps the server's session running without opening its page. Pair
    /// every hold with a `release`.
    public func hold(_ machineID: RDMachine.ID) throws -> MonitorSession {
        let session = try runningSession(for: machineID, background: true)
        holds[session.id, default: 0] += 1
        return session
    }

    public func release(_ session: MonitorSession) {
        guard running.contains(session) else {
            // Not ours (a debug preview): nobody else can be using it.
            session.shutdown()
            return
        }
        if let count = holds[session.id], count > 1 {
            holds[session.id] = count - 1
        } else {
            holds[session.id] = nil
        }
        stopIfUnused(session.id)
    }

    /// The server's running session, pointed at its current details: one
    /// started before the server or its identity was edited reconnects
    /// with the new ones, so whoever holds it sees the change too.
    private func runningSession(for machineID: RDMachine.ID, background: Bool) throws -> MonitorSession {
        guard let machine = RayonStore.shared.machine(machineID) else { throw BeginError.malformedMachine }
        let key = SSHConnectionPool.connectionKey(for: machine)
        if let existing = running.first(where: { $0.machine.id == machineID }) {
            if existing.connectionKey != key {
                existing.retarget(machine: machine, connectionKey: key, background: background)
            }
            return existing
        }
        let session = MonitorSession(machine: machine, background: background)
        running.append(session)
        return session
    }

    private func stopIfUnused(_ id: MonitorSession.ID) {
        guard holds[id] == nil,
              !sessions.contains(where: { $0.id == id }),
              let index = running.firstIndex(where: { $0.id == id })
        else {
            return
        }
        running.remove(at: index).shutdown()
    }
}
