//
//  SameDaySyncTests.swift
//  TelemetryTests
//

import Foundation
@testable import Telemetry
import Testing

@Suite("Same-Day Coalesced Sync")
struct SameDaySyncTests {
    private func makeCollector(
        root: URL,
        now: @escaping @Sendable () -> Date,
        environment: TelemetryEnvironment = Samples.environment
    ) async -> TelemetryCollector {
        let collector = TelemetryCollector(
            root: root,
            sender: TelemetrySender(endpoint: URL(string: "https://telemetry.test/v1/reports")!, configuration: .ephemeral),
            now: now,
            coinFlip: { false },
            initialSyncDelay: .seconds(3600),
            debounceSyncDelay: .seconds(3600),
            sendingAllowed: { false }
        )
        await collector.configure(environment: environment, snapshot: .empty, level: .usage)
        return collector
    }

    @Test("Legacy today.json without nonce decodes cleanly and assigns a stable single-day nonce")
    func legacyTodayFileWithoutNonce() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "TelemetryLegacy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)
        let calendar = Calendar.current
        let dayNum = try #require(
            calendar.dateComponents([.day], from: Date(timeIntervalSince1970: 0), to: calendar.startOfDay(for: fixedDate)).day
        )

        // Pre-upgrade today.json lacked "nonce" and "lastQueuedReport".
        let legacyJSON = """
        {"day":\(dayNum),"detailed":false,"features":{"terminalSessionsOpened":2}}
        """
        try Data(legacyJSON.utf8).write(to: root.appending(path: "today.json"))

        let collector = await makeCollector(root: root, now: { fixedDate })
        let didQueueFirst = await collector.enqueueTodayIfChanged()
        #expect(didQueueFirst)

        let pendingFirst = await collector.pending()
        #expect(pendingFirst.count == 1)
        let firstReport = try #require(pendingFirst.first)
        #expect(firstReport.usage?.counts[.terminalSessionsOpened] == .few)

        // Recording another event in a new bucket on the same day reuses the assigned nonce and coalesces in pending/.
        for _ in 0 ..< 5 {
            await collector.record(.feature(.terminalSessionsOpened))
        }
        let didQueueSecond = await collector.enqueueTodayIfChanged()
        #expect(didQueueSecond)

        let pendingSecond = await collector.pending()
        #expect(pendingSecond.count == 1)
        let secondReport = try #require(pendingSecond.first)
        #expect(secondReport.nonce == firstReport.nonce)
        #expect(secondReport.usage?.counts[.terminalSessionsOpened] == .some)
    }

    @Test("Unchanged buckets skip enqueue, relaunches stay silent, and the next calendar day gets a brand-new nonce")
    func sameDayCoalescingAndNextDayFreshNonce() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "TelemetryCoalesce-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let clock = CollectorTests.Clock()
        let collector = await makeCollector(root: root, now: { clock.date })
        await collector.rollOver(snapshot: .empty)
        await collector.record(.feature(.terminalSessionsOpened))

        #expect(await collector.enqueueTodayIfChanged() == true)
        let dayOneNonce = try #require(await collector.pending().first?.nonce)

        // Calling enqueueTodayIfChanged again with no changes is a no-op.
        #expect(await collector.enqueueTodayIfChanged() == false)

        // Moving raw count from 6 to 7 stays in bucket .some -> no re-enqueue.
        for _ in 0 ..< 5 {
            await collector.record(.feature(.terminalSessionsOpened))
        }
        #expect(await collector.enqueueTodayIfChanged() == true)
        await collector.record(.feature(.terminalSessionsOpened))
        #expect(await collector.enqueueTodayIfChanged() == false)
        #expect(await collector.pending().count == 1)
        #expect(await collector.pending().first?.nonce == dayOneNonce)

        // Simulating a same-day relaunch with identical environment & snapshot queues nothing new.
        let relaunched = await makeCollector(root: root, now: { clock.date })
        await relaunched.rollOver(snapshot: .empty)
        #expect(await relaunched.enqueueTodayIfChanged() == false)

        // Simulating a mid-day app version upgrade reuses today's nonce and updates the pending report in place.
        var upgradedEnv = Samples.environment
        upgradedEnv.appVersion = .init(major: 3, minor: 0, patch: 0)
        let upgraded = await makeCollector(root: root, now: { clock.date }, environment: upgradedEnv)
        #expect(await upgraded.enqueueTodayIfChanged() == true)
        let pendingAfterUpgrade = await upgraded.pending()
        #expect(pendingAfterUpgrade.count == 1)
        #expect(pendingAfterUpgrade.first?.nonce == dayOneNonce)
        #expect(pendingAfterUpgrade.first?.appVersion == .init(major: 3, minor: 0, patch: 0))

        // Advancing to the next calendar day generates a brand-new nonce and never reuses yesterday's.
        clock.date += 86400
        await upgraded.rollOver(snapshot: .empty)
        #expect(await upgraded.enqueueTodayIfChanged() == true)
        let twoDaysPending = await upgraded.pending()
        #expect(twoDaysPending.count == 2)
        let nonces = Set(twoDaysPending.map(\.nonce))
        #expect(nonces.count == 2)
        #expect(twoDaysPending.first?.nonce == dayOneNonce)
        #expect(twoDaysPending.last?.nonce != dayOneNonce)
    }
}
