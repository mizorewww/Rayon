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
    /// A connection the person opened, over a transport, and how it ended.
    case connection(TelemetryReport.Transport, TelemetryReport.ConnectionOutcome, auth: TelemetryReport.AuthMethod?)
    case connectLatency(Duration)
    case remoteOS(TelemetryReport.RemoteOSFamily)
}

actor TelemetryCollector {
    /// One day's raw counts and its single-day nonce. Raw counts never leave
    /// the device; only buckets do, and the nonce is replaced every calendar day.
    struct Day: Codable, Equatable {
        var day: Int
        var nonce: UUID
        var features: [TelemetryReport.Feature: Int] = [:]
        var portForwards: [TelemetryReport.PortForwardKind: Int] = [:]
        var connections: [TelemetryReport.Transport: [TelemetryReport.ConnectionOutcome: Int]] = [:]
        var authMethods: Set<TelemetryReport.AuthMethod> = []
        var latency: [TelemetryReport.LatencyBucket: Int] = [:]
        var remoteOS: [TelemetryReport.RemoteOSFamily: Int] = [:]
        var metrics: TelemetryReport.Metrics?
        /// Set when the day first became engaged, so every report of the day says the same.
        var firstDays: FirstDays?
        /// Last bucketed report queued for this day, so unchanged buckets are never re-sent.
        var lastQueuedReport: TelemetryReport?

        init(day: Int, nonce: UUID = UUID()) {
            self.day = day
            self.nonce = nonce
        }

        /// A feature was used or a port forward started: the app was not only open.
        var engaged: Bool {
            features.values.contains { $0 > 0 } || portForwards.values.contains { $0 > 0 }
        }

        // A day stored by an earlier version keeps its nonce, so the server
        // replaces that day's report instead of counting the device twice.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            day = try container.decode(Int.self, forKey: .day)
            nonce = try container.decodeIfPresent(UUID.self, forKey: .nonce) ?? UUID()
            features = try container.decodeIfPresent([TelemetryReport.Feature: Int].self, forKey: .features) ?? [:]
            portForwards = try container.decodeIfPresent([TelemetryReport.PortForwardKind: Int].self, forKey: .portForwards) ?? [:]
            connections = try container.decodeIfPresent([TelemetryReport.Transport: [TelemetryReport.ConnectionOutcome: Int]].self, forKey: .connections) ?? [:]
            authMethods = try container.decodeIfPresent(Set<TelemetryReport.AuthMethod>.self, forKey: .authMethods) ?? []
            latency = try container.decodeIfPresent([TelemetryReport.LatencyBucket: Int].self, forKey: .latency) ?? [:]
            remoteOS = try container.decodeIfPresent([TelemetryReport.RemoteOSFamily: Int].self, forKey: .remoteOS) ?? [:]
            metrics = try container.decodeIfPresent(TelemetryReport.Metrics.self, forKey: .metrics)
            firstDays = try container.decodeIfPresent(FirstDays.self, forKey: .firstDays)
            lastQueuedReport = try? container.decodeIfPresent(TelemetryReport.self, forKey: .lastQueuedReport)
        }
    }

    /// Whether a day was the device's first engaged day of its week, its month, or ever.
    struct FirstDays: Codable, Equatable {
        var week: Bool
        var month: Bool
        var ever: Bool
    }

    /// The days the app was used for something, kept only as long as a week
    /// or a month needs them, and whether there ever was one.
    struct EngagedDays: Codable, Equatable {
        var days: Set<Int> = []
        var any = false
    }

    static let batchSize = 10
    static let engagedDaysKept = 35
    static let defaultInitialSyncDelay: Duration = .seconds(15)
    static let defaultDebounceSyncDelay: Duration = .seconds(60)

    let queue: TelemetryQueue
    private let dayFile: URL
    private let activeDaysFile: URL
    private let engagedDaysFile: URL
    private let sender: TelemetrySender
    private let now: @Sendable () -> Date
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
        initialSyncDelay: Duration = TelemetryCollector.defaultInitialSyncDelay,
        debounceSyncDelay: Duration = TelemetryCollector.defaultDebounceSyncDelay,
        sendingAllowed: @escaping @Sendable () -> Bool = { Telemetry.sendingAllowed },
        onDidSend: (@Sendable (TelemetryReport) -> Void)? = nil
    ) {
        queue = TelemetryQueue(root: root)
        dayFile = root.appending(path: "today.json")
        activeDaysFile = root.appending(path: "active-days.json")
        engagedDaysFile = root.appending(path: "engaged-days.json")
        self.sender = sender
        self.now = now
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
            day.remoteOS = [:]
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
        case let .connection(transport, outcome, auth):
            day.connections[transport, default: [:]][outcome, default: 0] += 1
            if let auth { day.authMethods.insert(auth) }
        case let .connectLatency(duration):
            day.latency[.init(duration), default: 0] += 1
        case let .remoteOS(family):
            guard level == .detailed else { return }
            day.remoteOS[family, default: 0] += 1
        }
        if day.engaged, day.firstDays == nil {
            day.firstDays = noteEngaged(day.day)
        }
        save(day)
        scheduleSyncIfNeeded(for: day, initial: false)
    }

    func recordMetrics(_ metrics: TelemetryReport.Metrics) {
        guard level >= .usage else { return }
        var day = today()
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

    /// Forgets the days the app was used. Whether it ever was stays, so the
    /// device is not counted as new again.
    func resetActiveDays() {
        var engaged = loadEngagedDays()
        engaged.days = []
        save(engaged)
        activeDays = []
        try? FileManager.default.removeItem(at: activeDaysFile)
    }

    // MARK: - Days

    private func dayNumber(of date: Date) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: Date(timeIntervalSince1970: 0), to: calendar.startOfDay(for: date)).day ?? 0
    }

    private func recordActiveDay(_ number: Int) {
        // Settled before the first day this version notes.
        if !FileManager.default.fileExists(atPath: engagedDaysFile.path) {
            save(loadEngagedDays())
        }
        var days = loadActiveDays()
        if days.insert(number).inserted {
            activeDays = days.filter { $0 > number - 28 }
            try? JSONEncoder().encode(activeDays).write(to: activeDaysFile, options: .atomic)
        }
    }

    /// Notes day `number`, today, as engaged and works out which firsts it is.
    /// Weeks start on Monday (ISO 8601), in the device's time zone.
    private func noteEngaged(_ number: Int) -> FirstDays {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        let date = now()
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: date).map { dayNumber(of: $0.start) } ?? number
        let monthStart = calendar.dateInterval(of: .month, for: date).map { dayNumber(of: $0.start) } ?? number
        var engaged = loadEngagedDays()
        let earlier = engaged.days.filter { $0 < number }
        let ever = !engaged.any
        engaged.any = true
        engaged.days = earlier.filter { $0 > number - Self.engagedDaysKept }.union([number])
        save(engaged)
        return FirstDays(week: !earlier.contains { $0 >= weekStart }, month: !earlier.contains { $0 >= monthStart }, ever: ever)
    }

    /// Today's counts; a stored earlier day is finalized first if its buckets changed.
    private func today() -> Day {
        let number = dayNumber(of: now())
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
        let day = Day(day: number)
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
            connections: Dictionary(uniqueKeysWithValues: TelemetryReport.Transport.allCases.map { ($0, .bucketed(day.connections[$0] ?? [:])) }),
            authMethodUsed: .flags(day.authMethods),
            keyTypes: .flags(snapshot.keyTypes),
            savedHosts: .bucketed(snapshot.savedHosts),
            menuBarServers: CountBucket(snapshot.menuBarServers),
            identities: CountBucket(snapshot.identities),
            iCloudSyncEnabled: snapshot.iCloudSyncEnabled,
            customTheme: snapshot.customTheme,
            redactionMode: snapshot.redactionMode,
            activeDaysLast28: CountBucket(activeCount),
            firstDayOfWeek: day.firstDays?.week ?? false,
            firstDayOfMonth: day.firstDays?.month ?? false,
            firstDayEver: day.firstDays?.ever ?? false,
            connectLatency: .bucketed(day.latency),
            metrics: day.metrics
        )
        #if os(iOS)
            // iOS has no UU Remote; the server counts what is left out as zero.
            report.usage?.counts[.uuRemoteSessions] = nil
            report.usage?.connections[.uuRemote] = nil
            report.usage?.savedHosts[.uuRemote] = nil
        #endif
        if level == .detailed {
            report.detail = TelemetryReport.Detail(remoteOSFamily: .bucketed(day.remoteOS))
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

    /// Without a file of its own yet, a device that ran under an earlier
    /// version is not new when it is next used.
    private func loadEngagedDays() -> EngagedDays {
        (try? Data(contentsOf: engagedDaysFile)).flatMap { try? JSONDecoder().decode(EngagedDays.self, from: $0) }
            ?? EngagedDays(any: !loadActiveDays().isEmpty)
    }

    private func save(_ engaged: EngagedDays) {
        try? JSONEncoder().encode(engaged).write(to: engagedDaysFile, options: .atomic)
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
