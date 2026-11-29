//
//  TelemetryCollector.swift
//  Telemetry
//
//  Adds up the day's events on the device, keeps one coalesced bucketed report
//  for today (identified only by a single-day random nonce, discarded when the
//  day ends), keeps the queue and sends it. Everything it stores lives in
//  Application Support/<bundle id>/Telemetry, apart for the Debug and Release
//  builds of the Mac app as the database is.
//

import Foundation
import Logger

/// Something worth counting; enums only, so nothing about a server can ride along.
public enum TelemetryEvent: Sendable {
    case feature(TelemetryReport.Feature)
    case portForwardStarted(TelemetryReport.PortForwardKind)
    case connection(TelemetryReport.ConnectionOutcome, auth: TelemetryReport.AuthMethod?)
    case connectLatency(Duration)
    case remoteOS(TelemetryReport.RemoteOSFamily)
}

actor TelemetryCollector {
    /// One day's raw counts and its single-day nonce. Raw counts never leave
    /// the device; only buckets do, and the nonce is replaced every calendar day.
    struct Day: Codable, Equatable {
        var day: Int
        var nonce: UUID
        /// The level-3 coin flip for this day.
        var detailed: Bool
        var features: [TelemetryReport.Feature: Int] = [:]
        var portForwards: [TelemetryReport.PortForwardKind: Int] = [:]
        var outcomes: [TelemetryReport.ConnectionOutcome: Int] = [:]
        var authMethods: Set<TelemetryReport.AuthMethod> = []
        var latency: [TelemetryReport.LatencyBucket: Int] = [:]
        var remoteOS: [TelemetryReport.RemoteOSFamily: Int] = [:]
        var metrics: TelemetryReport.Metrics?
        /// Last bucketed report queued for this day, so unchanged buckets are never re-sent.
        var lastQueuedReport: TelemetryReport?

        init(day: Int, nonce: UUID = UUID(), detailed: Bool) {
            self.day = day
            self.nonce = nonce
            self.detailed = detailed
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            day = try container.decode(Int.self, forKey: .day)
            nonce = try container.decodeIfPresent(UUID.self, forKey: .nonce) ?? UUID()
            detailed = try container.decode(Bool.self, forKey: .detailed)
            features = try container.decodeIfPresent([TelemetryReport.Feature: Int].self, forKey: .features) ?? [:]
            portForwards = try container.decodeIfPresent([TelemetryReport.PortForwardKind: Int].self, forKey: .portForwards) ?? [:]
            outcomes = try container.decodeIfPresent([TelemetryReport.ConnectionOutcome: Int].self, forKey: .outcomes) ?? [:]
            authMethods = try container.decodeIfPresent(Set<TelemetryReport.AuthMethod>.self, forKey: .authMethods) ?? []
            latency = try container.decodeIfPresent([TelemetryReport.LatencyBucket: Int].self, forKey: .latency) ?? [:]
            remoteOS = try container.decodeIfPresent([TelemetryReport.RemoteOSFamily: Int].self, forKey: .remoteOS) ?? [:]
            metrics = try container.decodeIfPresent(TelemetryReport.Metrics.self, forKey: .metrics)
            lastQueuedReport = try container.decodeIfPresent(TelemetryReport.self, forKey: .lastQueuedReport)
        }
    }

    static let detailedSampleRate = 0.1
    static let batchSize = 10
    static let defaultInitialSyncDelay: Duration = .seconds(15)
    static let defaultDebounceSyncDelay: Duration = .seconds(60)

    let queue: TelemetryQueue
    private let dayFile: URL
    private let activeDaysFile: URL
    private let sender: TelemetrySender
    private let now: @Sendable () -> Date
    private let coinFlip: @Sendable () -> Bool
    private let initialSyncDelay: Duration
    private let debounceSyncDelay: Duration
    private let sendingAllowed: @Sendable () -> Bool
    private let onDidSend: (@Sendable (TelemetryReport) -> Void)?

    private(set) var level: TelemetryLevel = .off
    private var environment: TelemetryEnvironment?
    private var snapshot = TelemetrySnapshot.empty
    private var current: Day?
    private var activeDays: Set<Int>?
    private var sending = false
    private var failures = 0
    private var retry: Task<Void, Never>?
    private var scheduledSync: Task<Void, Never>?
    private var scheduledSyncIsInitial = false

    var hasScheduledSync: Bool { scheduledSync != nil }

    init(
        root: URL,
        sender: TelemetrySender,
        now: @escaping @Sendable () -> Date = Date.init,
        coinFlip: @escaping @Sendable () -> Bool = { Double.random(in: 0 ..< 1) < TelemetryCollector.detailedSampleRate },
        initialSyncDelay: Duration = TelemetryCollector.defaultInitialSyncDelay,
        debounceSyncDelay: Duration = TelemetryCollector.defaultDebounceSyncDelay,
        sendingAllowed: @escaping @Sendable () -> Bool = { Telemetry.sendingAllowed },
        onDidSend: (@Sendable (TelemetryReport) -> Void)? = nil
    ) {
        queue = TelemetryQueue(root: root)
        dayFile = root.appending(path: "today.json")
        activeDaysFile = root.appending(path: "active-days.json")
        self.sender = sender
        self.now = now
        self.coinFlip = coinFlip
        self.initialSyncDelay = initialSyncDelay
        self.debounceSyncDelay = debounceSyncDelay
        self.sendingAllowed = sendingAllowed
        self.onDidSend = onDidSend
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    static var defaultRoot: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "me.mizorewww.rayon", directoryHint: .isDirectory)
            .appending(path: "Telemetry", directoryHint: .isDirectory)
    }

    // MARK: - State

    func configure(environment: TelemetryEnvironment, snapshot: TelemetrySnapshot, level: TelemetryLevel) {
        self.environment = environment
        self.snapshot = snapshot
        setLevel(level)
    }

    /// Applies at once: lowering drops what the new level would not send.
    func setLevel(_ newLevel: TelemetryLevel) {
        let old = level
        level = newLevel
        guard newLevel < old else { return }
        retry?.cancel()
        retry = nil
        scheduledSync?.cancel()
        scheduledSync = nil
        scheduledSyncIsInitial = false
        queue.trim(to: newLevel)
        if newLevel < .usage {
            current = nil
            try? FileManager.default.removeItem(at: dayFile)
        } else if newLevel < .detailed, var day = current ?? loadDay() {
            day.latency = [:]
            day.remoteOS = [:]
            day.metrics = nil
            if day.lastQueuedReport?.level == .detailed {
                day.lastQueuedReport = nil
            }
            save(day)
        }
    }

    func record(_ event: TelemetryEvent) {
        guard level >= .usage else { return }
        var day = today()
        switch event {
        case let .feature(feature):
            day.features[feature, default: 0] += 1
        case let .portForwardStarted(kind):
            day.portForwards[kind, default: 0] += 1
        case let .connection(outcome, auth):
            day.outcomes[outcome, default: 0] += 1
            if let auth { day.authMethods.insert(auth) }
        case let .connectLatency(duration):
            guard level == .detailed, day.detailed else { return }
            day.latency[.init(duration), default: 0] += 1
        case let .remoteOS(family):
            guard level == .detailed, day.detailed else { return }
            day.remoteOS[family, default: 0] += 1
        }
        save(day)
        scheduleSyncIfNeeded(for: day, initial: false)
    }

    func recordMetrics(_ metrics: TelemetryReport.Metrics) {
        guard level == .detailed else { return }
        var day = today()
        guard day.detailed else { return }
        day.metrics = metrics
        save(day)
        scheduleSyncIfNeeded(for: day, initial: false)
    }

    /// Queues one report for the crashes and hangs MetricKit delivered.
    func recordDiagnostics(_ diagnostics: [TelemetryReport.Diagnostic]) {
        guard level >= .crashReports, !diagnostics.isEmpty, let environment else { return }
        var report = TelemetryReport(level: level, environment: environment)
        report.diagnostics = diagnostics
        _ = enqueue(report)
    }

    /// Notes today as a day the app was used, finishes any earlier day's report,
    /// and schedules a short coalesced sync for today if today's buckets changed.
    func rollOver(snapshot: TelemetrySnapshot) {
        guard level >= .usage else {
            self.snapshot = snapshot
            return
        }
        let day = today()
        self.snapshot = snapshot
        recordActiveDay(day.day)
        scheduleSyncIfNeeded(for: day, initial: true)
    }

    /// Immediately queues today's report if any bucket changed since last queued, then sends.
    func flushToday(snapshot newSnapshot: TelemetrySnapshot? = nil, allowed: Bool) async {
        _ = enqueueTodayIfChanged(snapshot: newSnapshot)
        await flush(allowed: allowed)
    }

    @discardableResult
    func enqueueTodayIfChanged(snapshot newSnapshot: TelemetrySnapshot? = nil) -> Bool {
        guard level >= .usage else {
            if let newSnapshot { self.snapshot = newSnapshot }
            return false
        }
        scheduledSync?.cancel()
        scheduledSync = nil
        scheduledSyncIsInitial = false
        var day = today()
        if let newSnapshot {
            self.snapshot = newSnapshot
        }
        recordActiveDay(day.day)
        guard let next = report(for: day), next != day.lastQueuedReport else { return false }
        guard enqueue(next) else { return false }
        day.lastQueuedReport = next
        save(day)
        return true
    }

    func resetActiveDays() {
        activeDays = []
        try? FileManager.default.removeItem(at: activeDaysFile)
    }

    // MARK: - Days

    private func dayNumber() -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: Date(timeIntervalSince1970: 0), to: calendar.startOfDay(for: now())).day ?? 0
    }

    private func recordActiveDay(_ number: Int) {
        var days = loadActiveDays()
        if days.insert(number).inserted {
            activeDays = days.filter { $0 > number - 28 }
            try? JSONEncoder().encode(activeDays).write(to: activeDaysFile, options: .atomic)
        }
    }

    /// Today's counts; a stored earlier day is finalized first if its buckets changed.
    private func today() -> Day {
        let number = dayNumber()
        let stored = current ?? loadDay()
        if let stored, stored.day == number {
            if current == nil { save(stored) }
            return stored
        }
        scheduledSync?.cancel()
        scheduledSync = nil
        scheduledSyncIsInitial = false
        // A day exists only when the app ran at level 2 or up on it.
        if let stored, let finalReport = report(for: stored), finalReport != stored.lastQueuedReport {
            _ = enqueue(finalReport)
        }
        let day = Day(day: number, detailed: coinFlip())
        save(day)
        return day
    }

    private func scheduleSyncIfNeeded(for day: Day, initial: Bool) {
        guard level >= .usage, let next = report(for: day), next != day.lastQueuedReport else { return }
        if !initial, scheduledSync != nil, scheduledSyncIsInitial {
            return
        }
        scheduledSync?.cancel()
        scheduledSyncIsInitial = initial
        let delay = initial ? initialSyncDelay : debounceSyncDelay
        scheduledSync = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.syncToday()
        }
    }

    private func syncToday() async {
        scheduledSync = nil
        scheduledSyncIsInitial = false
        guard enqueueTodayIfChanged() else { return }
        await flush(allowed: sendingAllowed())
    }

    private func report(for day: Day) -> TelemetryReport? {
        guard let environment else { return nil }
        var report = TelemetryReport(level: level, environment: environment)
        report.nonce = day.nonce
        let activeCount = loadActiveDays().filter { $0 > day.day - 28 && $0 <= day.day }.count
        report.usage = TelemetryReport.Usage(
            counts: .bucketed(day.features),
            portForwardsStarted: .bucketed(day.portForwards),
            connectionOutcome: .bucketed(day.outcomes),
            authMethodUsed: .flags(day.authMethods),
            keyTypes: .flags(snapshot.keyTypes),
            savedHosts: CountBucket(snapshot.savedHosts),
            identities: CountBucket(snapshot.identities),
            iCloudSyncEnabled: snapshot.iCloudSyncEnabled,
            customTheme: snapshot.customTheme,
            redactionMode: snapshot.redactionMode,
            activeDaysLast28: CountBucket(activeCount)
        )
        if level == .detailed, day.detailed {
            report.detail = TelemetryReport.Detail(
                connectLatency: .bucketed(day.latency),
                remoteOSFamily: .bucketed(day.remoteOS),
                metrics: day.metrics
            )
        }
        return report
    }

    private func loadDay() -> Day? {
        (try? Data(contentsOf: dayFile)).flatMap { try? JSONDecoder().decode(Day.self, from: $0) }
    }

    private func save(_ day: Day) {
        current = day
        try? JSONEncoder().encode(day).write(to: dayFile, options: .atomic)
    }

    private func loadActiveDays() -> Set<Int> {
        if let activeDays { return activeDays }
        let days = (try? Data(contentsOf: activeDaysFile)).flatMap { try? JSONDecoder().decode(Set<Int>.self, from: $0) } ?? []
        activeDays = days
        return days
    }

    // MARK: - Queue

    @discardableResult
    private func enqueue(_ report: TelemetryReport) -> Bool {
        do {
            try queue.enqueue(report)
            return true
        } catch {
            Logger.app.errorFile("telemetry: could not queue a report: \(error)")
            return false
        }
    }

    func pending() -> [TelemetryReport] {
        queue.entries().map(\.report)
    }

    func lastSent() -> TelemetryReport? {
        queue.lastSent()
    }

    func deletePending() {
        scheduledSync?.cancel()
        scheduledSync = nil
        scheduledSyncIsInitial = false
        let entries = queue.entries()
        let removedNonces = Set(entries.map(\.report.nonce))
        queue.remove(entries)
        if var day = current ?? loadDay(), removedNonces.contains(day.nonce) {
            day.lastQueuedReport = nil
            save(day)
        }
    }

    /// Sends the queue, ten reports per request, while `allowed` and the
    /// server takes them; backs off after a failure.
    func flush(allowed: Bool) async {
        guard allowed, level > .off, !sending else { return }
        sending = true
        var latestSent: TelemetryReport?
        defer {
            sending = false
            if let latestSent {
                onDidSend?(latestSent)
            }
        }
        while true {
            let batch = Array(queue.entries().prefix(Self.batchSize))
            guard !batch.isEmpty else { return }
            do {
                let accepted = try await sender.send(batch.map(\.report))
                queue.remove(batch)
                if accepted, let last = batch.last {
                    queue.recordSent(last.report)
                    latestSent = last.report
                }
                failures = 0
            } catch {
                failures += 1
                let delay = TelemetrySender.backoff(afterFailures: failures)
                Logger.app.infoFile("telemetry: sending failed (\(failures)); next try in \(Int(delay.components.seconds)) s")
                retry?.cancel()
                retry = Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled else { return }
                    await self?.flush(allowed: allowed)
                }
                return
            }
        }
    }
}
