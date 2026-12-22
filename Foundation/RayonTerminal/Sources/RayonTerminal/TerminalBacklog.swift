//
//  TerminalBacklog.swift
//  RayonTerminal
//
//  Lets a source of output wait until the terminal has caught up with it:
//  a flood (`yes`, a large `cat`) is then paced by the terminal, instead of
//  piling up in memory and in front of what follows a Ctrl-C.
//

import Foundation
import GhosttyTerminal
import os

final class TerminalBacklog: Sendable {
    /// Unparsed bytes at which a source waits, and at which it goes on.
    static let highWater = 4 << 20
    static let lowWater = 1 << 20

    private let backend: InMemoryTerminalSession
    private let waiting = OSAllocatedUnfairLock(initialState: [UUID: CheckedContinuation<Void, Never>]())

    init(backend: InMemoryTerminalSession) {
        self.backend = backend
        backend.setOutputBacklogHandler(highWater: Self.highWater, lowWater: Self.lowWater) { [weak self] isBacklogged in
            if !isBacklogged { self?.releaseAll() }
        }
    }

    var isFull: Bool { backend.pendingOutputByteCount >= Self.highWater }

    /// Returns at once unless the backlog is full; then once it is mostly
    /// gone, the terminal leaves its window or the task is cancelled.
    func waitForRoom() async {
        guard isFull else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiting.withLock { $0[id] = continuation }
                // Either may have happened before there was anyone to tell.
                if Task.isCancelled || !isFull { release(id) }
            }
        } onCancel: {
            release(id)
        }
    }

    func releaseAll() {
        for continuation in waiting.withLock({ all in defer { all = [:] }; return all }).values { continuation.resume() }
    }

    private func release(_ id: UUID) {
        waiting.withLock { $0.removeValue(forKey: id) }?.resume()
    }
}
