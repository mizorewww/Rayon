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

    private struct State {
        var isInWindow = false
        var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]
    }

    private let backend: InMemoryTerminalSession
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(backend: InMemoryTerminalSession) {
        self.backend = backend
        backend.setOutputBacklogHandler(highWater: Self.highWater, lowWater: Self.lowWater) { [weak self] isBacklogged in
            if !isBacklogged { self?.releaseAll() }
        }
    }

    var isFull: Bool { state.withLock { $0.isInWindow } && backend.pendingOutputByteCount >= Self.highWater }

    /// Out of a window nothing waits: with no terminal in one, Ghostty leaves
    /// the titles and bells it was sent unread, and stops parsing once there
    /// are 64. The program behind the output would stand still until someone
    /// looks at it.
    func setInWindow(_ isInWindow: Bool) {
        state.withLock { $0.isInWindow = isInWindow }
        if !isInWindow { releaseAll() }
    }

    /// Returns at once unless the backlog is full; then once it is mostly
    /// gone, the terminal leaves its window or the task is cancelled.
    func waitForRoom() async {
        guard isFull else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                state.withLock { $0.waiting[id] = continuation }
                // Either may have happened before there was anyone to tell.
                if Task.isCancelled || !isFull { release(id) }
            }
        } onCancel: {
            release(id)
        }
    }

    func releaseAll() {
        for continuation in state.withLock({ state in defer { state.waiting = [:] }; return state.waiting }).values { continuation.resume() }
    }

    private func release(_ id: UUID) {
        state.withLock { $0.waiting.removeValue(forKey: id) }?.resume()
    }
}
