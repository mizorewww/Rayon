//
//  Outage.swift
//  RayonModule
//
//  From when a connection dropped until one holds again: when to try next,
//  and when to give up, as Settings has it. Time asleep does not count.
//

import Foundation

@MainActor
final class Outage {
    private let began = SuspendingClock.now
    private(set) var attempts = 0

    /// How long to wait before the next attempt; nil when reconnecting is
    /// off or it is time to give up.
    func nextDelay() -> Duration? {
        guard AppSettings.reconnects.value else { return nil }
        attempts += 1
        let delay = Self.delay(before: attempts)
        if let limit = AppSettings.reconnectLimit.value.duration, SuspendingClock.now - began + delay > limit { return nil }
        return delay
    }

    /// 1, 2, 4, 8, then every 15 seconds.
    nonisolated static func delay(before attempt: Int) -> Duration {
        .seconds(attempt > 4 ? 15 : 1 << (attempt - 1))
    }
}
