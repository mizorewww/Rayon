//
//  TerminalBacklog.swift
//  RayonTerminal
//
//  Lets a source of output wait until the terminal has caught up with it:
//  a flood (`yes`, a large `cat`) is then paced by the terminal, instead of
//  piling up in memory and in front of what follows a Ctrl-C. And sees to it
//  that a terminal nobody is looking at is read as well.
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
        var hasSurface = false
        /// Output arrived that nobody has taken the reports of.
        var owesReports = false
        var isDelivering = false
        var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]

        var readsAlone: Bool { hasSurface && !isInWindow }
    }

    private let backend: InMemoryTerminalSession
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(backend: InMemoryTerminalSession) {
        self.backend = backend
        backend.setOutputBacklogHandler(highWater: Self.highWater, lowWater: Self.lowWater) { [weak self] isBacklogged in
            if !isBacklogged { self?.releaseAll() }
        }
    }

    var isFull: Bool { backend.pendingOutputByteCount >= Self.highWater }

    func setInWindow(_ isInWindow: Bool) {
        state.withLock { $0.isInWindow = isInWindow }
        deliverReports()
    }

    /// Without a surface nothing is parsed, and Ghostty keeps only the end
    /// of what arrives: a source need not wait for the view to come back.
    func setHasSurface(_ hasSurface: Bool) {
        state.withLock { $0.hasSurface = hasSurface }
        if !hasSurface { releaseAll() }
    }

    /// Hands over the titles, bells and progress in the output so far. The
    /// package does so only while some terminal is in a window. With none in
    /// one nobody would hear of them, and Ghostty would stop reading at the
    /// 64th, with the program behind it.
    func deliverReports() {
        let starts = state.withLock { state in
            state.owesReports = true
            guard state.readsAlone, !state.isDelivering else { return false }
            state.isDelivering = true
            return true
        }
        guard starts else { return }
        Task { @MainActor in
            let controller = RayonTerminalConfiguration.controller
            while takeOwedReports() {
                let makesRoom = Task { @MainActor in
                    while !Task.isCancelled {
                        controller.tick()
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                }
                await withCheckedContinuation { continuation in
                    // It blocks its thread until all of it is read.
                    DispatchQueue.global(qos: .utility).async { [backend] in
                        backend.waitForPendingOutput()
                        continuation.resume()
                    }
                }
                makesRoom.cancel()
                controller.tick()
            }
        }
    }

    private func takeOwedReports() -> Bool {
        state.withLock { state in
            state.isDelivering = state.owesReports && state.readsAlone
            if state.isDelivering { state.owesReports = false }
            return state.isDelivering
        }
    }

    /// Returns at once unless the backlog is full; then once it is mostly
    /// gone, the terminal loses its surface or the task is cancelled.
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
