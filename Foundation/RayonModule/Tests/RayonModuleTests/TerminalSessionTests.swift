//
//  TerminalSessionTests.swift
//  RayonModuleTests
//

import CoreGraphics
import Foundation
@testable import RayonModule
import Testing

@Suite
struct TerminalSessionTests {
    @Test(arguments: zip(
        [CGSize(width: 0, height: 0), CGSize(width: 7, height: 24), CGSize(width: 120, height: 40)],
        [TerminalContext.defaultTerminalSize, TerminalContext.defaultTerminalSize, CGSize(width: 120, height: 40)]
    ))
    func usableSizeRejectsUnlaidOutDimensions(input: CGSize, expected: CGSize) {
        #expect(TerminalContext.usableSize(input) == expected)
    }

    @Test
    func batchSnippetOutputNormalizesNewlinesAndTrimsToLimitWithoutSplittingBytes() {
        let id = UUID()
        var output = BatchSnippetExecContext.Output(limit: 16)

        let first = output.append("a\nb\r".utf8, normalizingNewlines: true, for: id)
        let second = output.append("\nc".utf8, normalizingNewlines: true, for: id)
        #expect(first && second)
        #expect(String(decoding: output.received[id] ?? Data(), as: UTF8.self) == "a\r\nb\r\nc")

        let chunk = Array("0123456789abcdefghij".utf8)
        let third = output.append(chunk, normalizingNewlines: false, for: id)
        #expect(third)
        #expect(output.received[id]?.count == 16)
        #expect(String(decoding: output.received[id] ?? Data(), as: UTF8.self) == "456789abcdefghij")
        #expect(output.droppedByteCount[id] == 11)
    }

    @Test @MainActor
    func aBatchRunFinishesWithoutTheServersItCannotRun() async {
        let id = UUID()
        let run = BatchSnippetExecContext(snippet: RDSnippet(name: "uptime", code: "uptime"), machines: [id])
        #expect(!run.isFinished)
        run.start()
        for await finished in run.$isFinished.values where finished { break }
        #expect(run.completedCount == 0)
        #expect(run.state(for: id) == .notRun)
    }

    @Test
    func aMessageHidesANameWithTheAddressInIt() {
        let machine = RDMachine(remoteAddress: "10.0.0.8", remotePort: "22", name: "billing 10.0.0.8")
        let message = "Could not sign in to billing 10.0.0.8 (10.0.0.8)."
        #expect(machine.message(message, shownBy: .all) == "Could not sign in to •••• (••••).")
        #expect(machine.message(message, shownBy: .sensitive) == "Could not sign in to billing •••• (••••).")
        #expect(machine.message(message, shownBy: .none) == message)
    }

    @Test @MainActor
    func shutdownDiscardsBufferedInputAndPreservesSavedCursorInModeReset() {
        let context = TerminalContext(
            machine: RDMachine(remoteAddress: "127.0.0.1", remotePort: "22", name: "closed"),
            startImmediately: false
        )
        context.insertBuffer("typed-before-close")
        context.shutdown()
        #expect(context.closed && context.destroyedSession)
        #expect(context.getBuffer().isEmpty)
        context.insertBuffer("stale")
        #expect(context.getBuffer().isEmpty)
        #expect(TerminalContext.modeReset.contains("\u{1B}7\u{1B}[?1049l"))
    }

    @Test @MainActor
    func aSessionStaysEndedUntilItIsReconnected() {
        let context = TerminalContext(
            machine: RDMachine(remoteAddress: "127.0.0.1", remotePort: "22", name: "phases"),
            startImmediately: false
        )
        #expect(context.phase == .connecting && !context.closed)
        context.move(to: .running)
        #expect(context.phase == .running)
        context.shutdown()
        #expect(context.phase == .ended(.closed) && context.closed)
        // An answer still on its way when the session ended.
        context.move(to: .running)
        #expect(context.phase == .ended(.closed))
    }

    /// What is typed at a shell that is gone must not reach the next one.
    @Test @MainActor
    func nothingTypedWhileReconnectingIsKept() {
        let context = TerminalContext(
            machine: RDMachine(remoteAddress: "127.0.0.1", remotePort: "22", name: "typing"),
            startImmediately: false
        )
        context.insertBuffer("early")
        #expect(context.getBuffer() == "early")
        context.move(to: .running)
        context.move(to: .reconnecting(.init(attempt: 1, begins: nil)))
        context.insertBuffer("rm -r build\n")
        #expect(context.getBuffer().isEmpty)
    }

    @Test
    func reconnectingWaitsLongerEachTimeUpToFifteenSeconds() {
        #expect((1 ... 6).map(Outage.delay) == [1, 2, 4, 8, 15, 15].map { .seconds($0) })
    }

    @Test @MainActor
    func aBellIsUnseenOnlyWhileTheTerminalIsNotShown() {
        let context = TerminalContext(
            machine: RDMachine(remoteAddress: "127.0.0.1", remotePort: "22", name: "bell"),
            startImmediately: false
        )
        context.tell(of: .bell)
        #expect(context.unseen == .bell)
        context.setShown(true, focus: false)
        #expect(context.unseen == nil)
        context.tell(of: .bell)
        #expect(context.unseen == nil)
        context.setShown(false, focus: false)
        context.isMuted = true
        context.tell(of: .bell)
        #expect(context.unseen == nil)
        context.isMuted = false
        context.tell(of: .bell)
        #expect(context.unseen == .bell)
    }

    #if os(macOS)
        /// What the shell leaves behind keeps the pseudo-terminal open, so
        /// that only the exit itself can end the session.
        @Test @MainActor
        func aLocalTerminalEndsWithItsShell() async throws {
            let shell = FileManager.default.temporaryDirectory.appending(path: "rayon-shell-\(UUID().uuidString)")
            try Data("#!/bin/sh\ntrap '' HUP\nsleep 15 &\n".utf8).write(to: shell)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
            setenv("SHELL", shell.path, 1)
            defer {
                unsetenv("SHELL")
                try? FileManager.default.removeItem(at: shell)
            }
            let context = TerminalContext(localShell: true)
            let deadline = ContinuousClock.now + .seconds(10)
            while !context.closed, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(context.phase == .ended(.closed))
        }
    #endif

    /// Nobody looks away from a command that is over in a moment.
    @Test @MainActor
    func onlyALongCommandIsWorthTelling() {
        let context = TerminalContext(
            machine: RDMachine(remoteAddress: "127.0.0.1", remotePort: "22", name: "commands"),
            startImmediately: false
        )
        context.receive(.progress(.init(percent: 40)))
        #expect(context.progress?.percent == 40)
        context.receive(.commandFinished(exitCode: 1, duration: .seconds(2)))
        #expect(context.unseen == nil && context.progress == nil)
        context.receive(.commandFinished(exitCode: 0, duration: .seconds(12)))
        #expect(context.unseen == .commandFinished)
        context.receive(.commandFinished(exitCode: 2, duration: .seconds(12)))
        #expect(context.unseen == .commandFailed)
    }

    @Test @MainActor
    func aClosedTerminalComesBackWhereItWasUntilTheNextIsClosed() {
        let manager = TerminalManager.shared
        let tabs = ["one", "two", "three"].map {
            TerminalContext(machine: RDMachine(remoteAddress: $0, remotePort: "22", name: $0), startImmediately: false)
        }
        manager.sessionContexts = tabs
        defer { manager.closeAll() }
        manager.groupSessions(anchorID: tabs[0].id, newID: tabs[1].id, orientation: .vertical)
        manager.closeWithUndo(tabs[0].id)
        #expect(manager.sessionContexts == [tabs[1], tabs[2]] && manager.splitGroups.isEmpty)
        #expect(!tabs[0].closed)
        #expect(manager.reopenClosed() == tabs[0])
        #expect(manager.sessionContexts == tabs)
        #expect(manager.splitGroup(containing: tabs[0].id)?.memberIDs == [tabs[0].id, tabs[1].id])
        #expect(manager.splitGroup(containing: tabs[0].id)?.orientation == .vertical)

        manager.closeWithUndo(tabs[0].id)
        manager.closeWithUndo(tabs[1].id)
        #expect(tabs[0].closed && !tabs[1].closed)
        #expect(manager.closedLast?.context == tabs[1])
    }

    @Test @MainActor
    func aTerminalTakenBackLeavesASplitMadeSinceAlone() {
        let manager = TerminalManager.shared
        let tabs = ["one", "two", "three"].map {
            TerminalContext(machine: RDMachine(remoteAddress: $0, remotePort: "22", name: $0), startImmediately: false)
        }
        manager.sessionContexts = tabs
        defer { manager.closeAll() }
        manager.groupSessions(anchorID: tabs[0].id, newID: tabs[1].id, orientation: .vertical)
        manager.closeWithUndo(tabs[0].id)
        manager.groupSessions(anchorID: tabs[1].id, newID: tabs[2].id, orientation: .horizontal)
        #expect(manager.reopenClosed() == tabs[0])
        #expect(manager.splitGroup(containing: tabs[0].id) == nil)
        #expect(manager.splitGroup(containing: tabs[1].id)?.memberIDs == [tabs[1].id, tabs[2].id])
    }

    @Test @MainActor
    func aTerminalKeepsItsNumber() {
        let manager = TerminalManager.shared
        let machines = ["one", "two"].map { RDMachine(remoteAddress: $0, remotePort: "22", name: $0) }
        defer { manager.closeAll() }
        func open(on machine: RDMachine) -> TerminalContext {
            let context = TerminalContext(machine: machine, startImmediately: false)
            manager.add(context)
            return context
        }
        let tabs = [open(on: machines[0]), open(on: machines[0]), open(on: machines[1]), open(on: machines[0])]
        #expect(tabs.map(\.number) == [1, 2, 1, 3])
        manager.groupSessions(anchorID: tabs[0].id, newID: tabs[3].id, orientation: .horizontal)
        manager.closeWithUndo(tabs[1].id)
        #expect(manager.sessionContexts == [tabs[0], tabs[3], tabs[2]])
        #expect(tabs.map(\.number) == [1, 2, 1, 3])
        #expect(open(on: machines[0]).number == 4)
    }

    @Test @MainActor
    func anEventIsSeenOnceTheTerminalIsShownReadOrMuted() {
        let manager = TerminalManager.shared
        let context = TerminalContext(
            machine: RDMachine(remoteAddress: "127.0.0.1", remotePort: "22", name: "seen"),
            startImmediately: false
        )
        var seen = 0
        manager.onSeen = { if $0 == context { seen += 1 } }
        defer { manager.onSeen = nil }
        context.tell(of: .bell)
        #expect(seen == 0)
        context.setShown(true, focus: false)
        #expect(seen == 1)
        context.setShown(false, focus: false)
        context.tell(of: .bell)
        context.isMuted = true
        #expect(context.unseen == nil && seen == 2)
    }

    @Test @MainActor
    func aTabOfAnotherHostJoinsTheSplitItIsDroppedOn() {
        let manager = TerminalManager.shared
        let tabs = ["web", "db"].map {
            TerminalContext(machine: RDMachine(remoteAddress: $0, remotePort: "22", name: $0), startImmediately: false)
        }
        manager.sessionContexts = tabs
        defer { manager.closeAll() }
        #expect(manager.applySnap(droppedID: tabs[1].id, onto: tabs[0], zone: .left) == tabs[1].id)
        #expect(manager.visiblePanes(for: tabs[0]).map(\.id) == [tabs[1].id, tabs[0].id])
        #expect(manager.splitSpansServers(tabs[0]))
        // Dropped in the middle, it leaves the split and shows on its own.
        #expect(manager.applySnap(droppedID: tabs[1].id, onto: tabs[0], zone: .center) == tabs[1].id)
        #expect(manager.splitGroups.isEmpty)
    }
}
