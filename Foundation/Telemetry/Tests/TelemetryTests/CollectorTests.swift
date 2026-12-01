//
//  CollectorTests.swift
//  TelemetryTests
//

import Synchronization
@testable import Telemetry
import XCTest

final class CollectorTests: XCTestCase {
    private var root: URL!
    private let clock = Clock()

    final class Clock: Sendable {
        private let value = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        var date: Date {
            get { value.withLock { $0 } }
            set { value.withLock { $0 = newValue } }
        }
    }

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appending(path: "TelemetryTests-\(UUID().uuidString)")
        StubProtocol.reset()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func collector(level: TelemetryLevel) async -> TelemetryCollector {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let collector = TelemetryCollector(
            root: root,
            sender: TelemetrySender(endpoint: URL(string: "https://telemetry.test/v1/reports")!, configuration: configuration),
            now: { [clock] in clock.date },
            initialSyncDelay: .seconds(3600),
            debounceSyncDelay: .seconds(3600)
        )
        await collector.configure(environment: Samples.environment, snapshot: .empty, level: level)
        return collector
    }

    private func nextDay(_ count: Int = 1) { clock.date += Double(86400 * count) }

    /// The report the day before today queued when today began.
    private func finishedDay(_ collector: TelemetryCollector) async throws -> TelemetryReport.Usage {
        await collector.rollOver(snapshot: .empty)
        let pending = await collector.pending()
        return try XCTUnwrap(pending.last?.usage)
    }

    func testAFinishedDayBecomesOneBucketedReport() async throws {
        let collector = await collector(level: .usage)
        let snapshot = TelemetrySnapshot(
            savedHosts: [.direct: 7, .uuRemote: 1], menuBarServers: 2, identities: 1, keyTypes: [.ed25519],
            iCloudSyncEnabled: true, customTheme: false, redactionMode: .none
        )
        await collector.rollOver(snapshot: snapshot)
        for _ in 0 ..< 3 { await collector.record(.feature(.terminalSessionsOpened)) }
        await collector.record(.connection(.direct, .success, auth: .publicKey))
        await collector.record(.connection(.direct, .timeout, auth: nil))
        await collector.record(.connection(.cloudflareAccess, .tunnelFailed, auth: nil))
        await collector.record(.portForwardStarted(.dynamic))
        await collector.record(.connectLatency(.milliseconds(80)))
        await collector.recordMetrics(.init(launchMilliseconds: 420, hangMilliseconds: nil, peakMemoryMegabytes: 380, cpuSeconds: nil, diskWriteMegabytes: nil))
        let before = await collector.pending()
        XCTAssertEqual(before.count, 0)

        nextDay()
        await collector.rollOver(snapshot: .empty)
        let reports = await collector.pending()
        XCTAssertEqual(reports.count, 1)
        let usage = try XCTUnwrap(reports.first?.usage)
        XCTAssertEqual(usage.counts[.terminalSessionsOpened], .few)
        XCTAssertEqual(usage.counts[.editorOpened], .zero)
        XCTAssertEqual(usage.connections[.direct]?[.success], .one)
        XCTAssertEqual(usage.connections[.direct]?[.timeout], .one)
        XCTAssertEqual(usage.connections[.cloudflareAccess]?[.tunnelFailed], .one)
        XCTAssertEqual(usage.connections[.proxyJump]?[.success], .zero, "every transport and outcome is in the report")
        XCTAssertEqual(usage.portForwardsStarted[.dynamic], .one)
        XCTAssertEqual(usage.authMethodUsed[.publicKey], true)
        XCTAssertEqual(usage.authMethodUsed[.password], false)
        XCTAssertEqual(usage.savedHosts[.direct], .some)
        XCTAssertEqual(usage.savedHosts[.uuRemote], .one)
        XCTAssertEqual(usage.savedHosts[.proxyJump], .zero)
        XCTAssertEqual(usage.menuBarServers, .few)
        XCTAssertEqual(usage.keyTypes[.ed25519], true)
        XCTAssertEqual(usage.activeDaysLast28, .one)
        XCTAssertEqual(usage.connectLatency[.under100ms], .one, "level 2 sends sign-in times")
        XCTAssertEqual(usage.metrics?.launchTime, 300, "and MetricKit's day, every day")
        XCTAssertEqual(usage.metrics?.peakMemory, 250)
        XCTAssertNil(reports.first?.detail, "level 2 sends no detail")
    }

    func testLevelThreeAddsRemoteSystems() async throws {
        let detailed = await collector(level: .detailed)
        await detailed.rollOver(snapshot: .empty)
        await detailed.record(.remoteOS(.linux))
        nextDay()
        await detailed.rollOver(snapshot: .empty)
        let detail = await detailed.pending().first?.detail
        XCTAssertEqual(detail?.remoteOSFamily[.linux], .one)

        try? FileManager.default.removeItem(at: root)
        let usage = await collector(level: .usage)
        await usage.rollOver(snapshot: .empty)
        await usage.record(.remoteOS(.linux))
        nextDay()
        await usage.rollOver(snapshot: .empty)
        let report = await usage.pending().first
        XCTAssertNil(report?.detail)
    }

    /// The clock starts on a Thursday or a Friday, depending on the time
    /// zone the tests run in; three days after the next day is in the next week.
    func testEngagedDaysAreFirstOfTheirWeekMonthAndEverOnce() async throws {
        let collector = await collector(level: .usage)
        await collector.rollOver(snapshot: .empty)
        await collector.record(.feature(.terminalSessionsOpened))
        nextDay()
        var usage = try await finishedDay(collector)
        XCTAssertEqual([usage.firstDayOfWeek, usage.firstDayOfMonth, usage.firstDayEver], [true, true, true])

        await collector.record(.portForwardStarted(.local))
        nextDay()
        usage = try await finishedDay(collector)
        XCTAssertEqual([usage.firstDayOfWeek, usage.firstDayOfMonth, usage.firstDayEver], [false, false, false], "same week and month")

        nextDay(3)
        await collector.rollOver(snapshot: .empty)
        nextDay()
        usage = try await finishedDay(collector)
        XCTAssertEqual([usage.firstDayOfWeek, usage.firstDayOfMonth, usage.firstDayEver], [false, false, false], "a day the app only ran is not engaged")

        await collector.record(.feature(.sftpBrowsed))
        nextDay()
        usage = try await finishedDay(collector)
        XCTAssertEqual([usage.firstDayOfWeek, usage.firstDayOfMonth, usage.firstDayEver], [true, false, false], "a new week")
    }

    func testADeviceThatRanUnderAnEarlierVersionIsNotNew() async throws {
        // Active days with no engaged days yet: the app ran before this version.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode([1]).write(to: root.appending(path: "active-days.json"))
        let collector = await collector(level: .usage)
        await collector.rollOver(snapshot: .empty)
        await collector.record(.feature(.terminalSessionsOpened))
        nextDay()
        let usage = try await finishedDay(collector)
        XCTAssertEqual([usage.firstDayOfWeek, usage.firstDayOfMonth, usage.firstDayEver], [true, true, false])
    }

    func testANewDeviceIsNewOnItsFirstEngagedDayEvenAfterOnlyRunning() async throws {
        let collector = await collector(level: .usage)
        await collector.rollOver(snapshot: .empty)
        nextDay()
        await collector.rollOver(snapshot: .empty)
        await collector.record(.feature(.terminalSessionsOpened))
        nextDay()
        let usage = try await finishedDay(collector)
        XCTAssertTrue(usage.firstDayEver)

        await collector.resetActiveDays()
        await collector.record(.feature(.editorOpened))
        nextDay()
        let after = try await finishedDay(collector)
        XCTAssertFalse(after.firstDayEver, "forgetting the days used does not make the device new")
    }

    func testLevelOneCountsNothing() async {
        let collector = await collector(level: .crashReports)
        await collector.rollOver(snapshot: .empty)
        await collector.record(.feature(.sftpBrowsed))
        nextDay()
        await collector.rollOver(snapshot: .empty)
        let pending = await collector.pending()
        XCTAssertEqual(pending.count, 0)
        await collector.recordDiagnostics([Samples.diagnostic])
        let crashes = await collector.pending()
        XCTAssertEqual(crashes.map(\.level), [.crashReports])
        XCTAssertNil(crashes.first?.usage)
    }

    func testLoweringDropsWhatTheNewLevelWouldNotSend() async {
        let collector = await collector(level: .detailed)
        await collector.rollOver(snapshot: .empty)
        await collector.recordDiagnostics([Samples.diagnostic])
        nextDay()
        await collector.rollOver(snapshot: .empty)
        let levels = await collector.pending().map(\.level)
        XCTAssertEqual(levels, [.detailed, .detailed])

        await collector.setLevel(.crashReports)
        let kept = await collector.pending()
        XCTAssertEqual(kept.count, 0, "reports made at level 3 go")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "today.json").path))

        await collector.setLevel(.off)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "pending").path))
        await collector.recordDiagnostics([Samples.diagnostic])
        let none = await collector.pending()
        XCTAssertEqual(none.count, 0)
    }

    func testTheQueueKeepsTheNewestFourteen() async {
        let collector = await collector(level: .crashReports)
        for _ in 0 ..< 20 {
            await collector.recordDiagnostics([Samples.diagnostic])
            try? await Task.sleep(for: .milliseconds(2))
        }
        let count = await collector.pending().count
        XCTAssertEqual(count, TelemetryQueue.capacity)
    }

    func testFlushSendsTenPerRequestAndKeepsTheLastSent() async throws {
        let collector = await collector(level: .crashReports)
        for _ in 0 ..< 13 {
            await collector.recordDiagnostics([Samples.diagnostic])
            try? await Task.sleep(for: .milliseconds(2))
        }
        await collector.flush(allowed: false)
        XCTAssertEqual(StubProtocol.bodies.count, 0, "nothing goes out while sending is not allowed")

        await collector.flush(allowed: true)
        let batches = try StubProtocol.bodies.map { try JSONSerialization.jsonObject(with: $0) as! [String: [Any]] }
        XCTAssertEqual(batches.map { $0["reports"]!.count }, [10, 3])
        let pending = await collector.pending()
        XCTAssertEqual(pending.count, 0)
        let last = await collector.lastSent()
        XCTAssertNotNil(last)
    }

    func testAServerErrorKeepsTheQueue() async {
        StubProtocol.status = 503
        let collector = await collector(level: .crashReports)
        await collector.recordDiagnostics([Samples.diagnostic])
        await collector.flush(allowed: true)
        let pending = await collector.pending()
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(TelemetrySender.backoff(afterFailures: 1), .seconds(60))
        XCTAssertEqual(TelemetrySender.backoff(afterFailures: 3), .seconds(240))
        XCTAssertEqual(TelemetrySender.backoff(afterFailures: 30), .seconds(6 * 3600))
    }

    private func nextSent(
        _ iterator: inout AsyncStream<TelemetryReport>.Iterator,
        continuation: AsyncStream<TelemetryReport>.Continuation,
        timeout: Duration = .seconds(5),
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws -> TelemetryReport {
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            continuation.finish()
        }
        defer { watchdog.cancel() }
        guard let report = await iterator.next() else {
            XCTFail("Timed out waiting for telemetry report to finish sending", file: file, line: line)
            throw CancellationError()
        }
        return report
    }

    func testInitialPresenceAndDebouncedSameDaySync() async throws {
        let (sentStream, sentContinuation) = AsyncStream.makeStream(of: TelemetryReport.self)
        defer { sentContinuation.finish() }
        var sentIterator = sentStream.makeAsyncIterator()

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let collector = TelemetryCollector(
            root: root,
            sender: TelemetrySender(endpoint: URL(string: "https://telemetry.test/v1/reports")!, configuration: configuration),
            now: { [clock] in clock.date },
            initialSyncDelay: .milliseconds(20),
            debounceSyncDelay: .milliseconds(200),
            sendingAllowed: { true },
            onDidSend: { sentContinuation.yield($0) }
        )
        await collector.configure(environment: Samples.environment, snapshot: .empty, level: .usage)
        await collector.rollOver(snapshot: TelemetrySnapshot(savedHosts: [.direct: 2], menuBarServers: 0, identities: 1, keyTypes: [.ed25519], iCloudSyncEnabled: false, customTheme: false, redactionMode: .none))

        // After the initial delay, today's presence report is queued, sent, and persisted to last-sent.json.
        let streamedFirst = try await nextSent(&sentIterator, continuation: sentContinuation)
        XCTAssertEqual(StubProtocol.bodies.count, 1)
        let rawFirst = await collector.lastSent()
        let firstSent = try XCTUnwrap(rawFirst)
        XCTAssertEqual(firstSent, streamedFirst)
        XCTAssertEqual(firstSent.usage?.counts[.terminalSessionsOpened], .zero)

        // Opening 6 terminals changes the bucket (0 -> 6), triggering one debounced update with the same nonce.
        for _ in 0 ..< 6 { await collector.record(.feature(.terminalSessionsOpened)) }
        let streamedSecond = try await nextSent(&sentIterator, continuation: sentContinuation)
        XCTAssertEqual(StubProtocol.bodies.count, 2)
        let rawSecond = await collector.lastSent()
        let secondSent = try XCTUnwrap(rawSecond)
        XCTAssertEqual(secondSent, streamedSecond)
        XCTAssertEqual(secondSent.nonce, firstSent.nonce)
        XCTAssertEqual(secondSent.usage?.counts[.terminalSessionsOpened], .some)

        // Opening 2 more terminals (6 -> 8) stays in bucket .some, so nothing is scheduled, queued, or sent.
        await collector.record(.feature(.terminalSessionsOpened))
        await collector.record(.feature(.terminalSessionsOpened))
        let hasScheduled = await collector.hasScheduledSync
        let pending = await collector.pending()
        XCTAssertFalse(hasScheduled)
        XCTAssertTrue(pending.isEmpty)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(StubProtocol.bodies.count, 2)
    }
}

final class StubProtocol: URLProtocol {
    private struct State {
        var bodies: [Data] = []
        var status = 200
    }

    private static let state = Mutex(State())

    static var bodies: [Data] { state.withLock { $0.bodies } }
    static var status: Int {
        get { state.withLock { $0.status } }
        set { state.withLock { $0.status = newValue } }
    }

    static func reset() { state.withLock { $0 = State() } }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                data.append(buffer, count: read)
            }
            stream.close()
            Self.state.withLock { $0.bodies.append(data) }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
