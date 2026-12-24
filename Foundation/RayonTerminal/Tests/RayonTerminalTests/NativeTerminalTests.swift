import GhosttyTerminal
import Synchronization
import XCTest
#if canImport(UIKit)
    import UIKit
#endif
@testable import RayonTerminal

final class NativeTerminalTests: XCTestCase {
    @MainActor
    func testAProgramReplacesTheClipboardOnlyWhenAllowed() async throws {
        let saved = TestPasteboard.save()
        defer {
            RayonTerminalView.setClipboardAccess(read: .allow, write: .allow)
            TestPasteboard.restore(saved)
        }
        let terminal = RayonTerminalView()
        let native = terminal.session.platformView()
        let window = TestHost(native)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))

        // Sharing on (the default): a remote program's OSC 52 write lands on
        // the system clipboard.
        RayonTerminalView.setClipboardAccess(read: .allow, write: .allow)
        TestPasteboard.string = "before"
        let shared = Data("remote clipboard 中文".utf8).base64EncodedString()
        #if os(macOS)
            terminal.write("\u{1B}]52;c;\(shared)\u{07}")
            XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(TestPasteboard.string, "remote clipboard 中文")
        #else
            let beforeWrite = UIPasteboard.general.changeCount
            terminal.write("\u{1B}]52;c;\(shared)\u{07}")
            XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertGreaterThan(UIPasteboard.general.changeCount, beforeWrite, "A shared remote write reaches the pasteboard")
        #endif

        // Sharing off: the same write leaves the clipboard alone.
        RayonTerminalView.setClipboardAccess(read: .deny, write: .deny)
        TestPasteboard.string = "local only"
        terminal.write("\u{1B}]52;c;\(shared)\u{07}")
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(TestPasteboard.string, "local only")
    }

    @MainActor
    func testAProgramReadsTheClipboardOnlyWhenAllowed() async throws {
        let saved = TestPasteboard.save()
        defer {
            RayonTerminalView.setClipboardAccess(read: .allow, write: .allow)
            TestPasteboard.restore(saved)
        }
        let terminal = RayonTerminalView()
        let native = terminal.session.platformView()
        let window = TestHost(native)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))

        // A program asks for the clipboard with OSC 52 `?`; the terminal
        // answers as input, base64, when sharing is on and not when off.
        for (sharing, expectAnswer) in [(true, true), (false, false)] {
            RayonTerminalView.setClipboardAccess(read: sharing ? .allow : .deny, write: .deny)
            TestPasteboard.string = "local clip 中文"
            let answer = expectation(description: "clipboard read answer \(sharing ? "allowed" : "denied")")
            answer.isInverted = !expectAnswer
            let expected = Data("local clip 中文".utf8).base64EncodedString()
            terminal.setupBufferChain { text in
                if text.contains(expected) { answer.fulfill() }
            }
            terminal.write("\u{1B}]52;c;?\u{07}")
            XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
            await fulfillment(of: [answer], timeout: expectAnswer ? 5 : 1)
        }
    }

    @MainActor
    func testAProgramThatMustAskGetsTheClipboardOnlyOnAYes() async throws {
        let saved = TestPasteboard.save()
        defer {
            RayonTerminalView.setClipboardAccess(read: .allow, write: .allow)
            TestPasteboard.restore(saved)
        }
        let terminal = RayonTerminalView()
        let native = terminal.session.platformView()
        let window = TestHost(native)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))
        RayonTerminalView.setClipboardAccess(read: .ask, write: .ask)
        TestPasteboard.string = "a password"
        let secret = Data("a password".utf8).base64EncodedString()

        for allows in [false, true] {
            let asked = expectation(description: "asked, and told \(allows)")
            terminal.setupClipboardChain { question in
                XCTAssertEqual(question.kind, .read)
                XCTAssertEqual(question.text, "a password")
                question.answer(allows)
                asked.fulfill()
            }
            let answer = expectation(description: "the program gets the clipboard")
            answer.isInverted = !allows
            terminal.setupBufferChain { if $0.contains(secret) { answer.fulfill() } }
            terminal.write("\u{1B}]52;c;?\u{07}")
            await fulfillment(of: [asked, answer], timeout: allows ? 5 : 1)
        }

        // Nobody to ask: refused.
        terminal.setupClipboardChain(callback: nil)
        terminal.write("\u{1B}]52;c;\(Data("replaced".utf8).base64EncodedString())\u{07}")
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(TestPasteboard.string, "a password")
    }

    /// One line stands at the prompt at once; several, which a shell may run
    /// as they come, only on a yes.
    @MainActor
    func testSeveralLinesAreInsertedOnlyOnAYes() async throws {
        let terminal = RayonTerminalView()
        let window = TestHost(terminal.session.platformView())
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))
        var typed = ""
        terminal.setupBufferChain { typed += $0 }
        var asked = 0
        var allows = false
        terminal.setupClipboardChain { question in
            XCTAssertEqual(question.kind, .paste)
            XCTAssertEqual(question.text, "cd /srv\nmake")
            asked += 1
            question.answer(allows)
        }
        var inserted = 0
        terminal.insert("uptime") { inserted += 1 }
        terminal.insert("cd /srv\nmake") { inserted += 1 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(typed, "uptime")
        XCTAssertEqual([asked, inserted], [1, 1])
        allows = true
        // A shell that knows pastes gets them framed as one.
        terminal.write("\u{1B}[?2004h")
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        terminal.insert("cd /srv\nmake") { inserted += 1 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(typed, "uptime\u{1B}[200~cd /srv\nmake\u{1B}[201~")
        XCTAssertEqual([asked, inserted], [2, 2])
    }

    @MainActor
    func testUserClipboardActionsWorkButRemoteClipboardWriteIsDenied() async throws {
        let saved = TestPasteboard.save()
        defer { TestPasteboard.restore(saved) }
        let terminal = RayonTerminalView()
        let native = terminal.session.platformView()
        let window = TestHost(native)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))
        terminal.write("Rayon copy marker")
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        XCTAssertTrue(native.performBindingAction("select_all"))
        #if os(macOS)
            XCTAssertTrue(native.copySelectedTextToPasteboard())
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertTrue(TestPasteboard.string?.contains("Rayon copy marker") == true)

            TestPasteboard.string = "Rayon paste 中文"
            let pasted = expectation(description: "system pasteboard input")
            terminal.setupBufferChain { text in
                if text.contains("Rayon paste 中文") { pasted.fulfill() }
            }
            XCTAssertTrue(native.performBindingAction("paste_from_clipboard"))
            await fulfillment(of: [pasted], timeout: 5)

            let remote = Data("remote replacement".utf8).base64EncodedString()
            RayonTerminalView.setClipboardAccess(read: .deny, write: .deny)
            defer { RayonTerminalView.setClipboardAccess(read: .allow, write: .allow) }
            terminal.write("\u{1B}]52;c;\(remote)\u{07}")
            XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(TestPasteboard.string, "Rayon paste 中文")
        #else
            // Reading the pasteboard's contents on iOS waits on the paste-consent
            // prompt, which a test cannot answer; the change count and the
            // presence of text are readable without it.
            let beforeCopy = UIPasteboard.general.changeCount
            XCTAssertTrue(native.copySelectedTextToPasteboard())
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertGreaterThan(UIPasteboard.general.changeCount, beforeCopy, "Copy writes the pasteboard")
            XCTAssertTrue(UIPasteboard.general.hasStrings)

            let afterCopy = UIPasteboard.general.changeCount
            let remote = Data("remote replacement".utf8).base64EncodedString()
            RayonTerminalView.setClipboardAccess(read: .deny, write: .deny)
            defer { RayonTerminalView.setClipboardAccess(read: .allow, write: .allow) }
            terminal.write("\u{1B}]52;c;\(remote)\u{07}")
            XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(UIPasteboard.general.changeCount, afterCopy, "A remote program cannot write the pasteboard")
        #endif
    }

    #if os(macOS)
        @MainActor
        func testCopyOnSelectCopiesAMouseSelectionOnlyWhileOn() async throws {
            let saved = TestPasteboard.save()
            defer {
                RayonTerminalView.setCopyOnSelect(true)
                TestPasteboard.restore(saved)
            }
            let terminal = RayonTerminalView()
            let native = terminal.session.platformView()
            let window = TestHost(native)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(100))
            terminal.write("Rayon select marker")
            XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
            func drag() async throws {
                func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                    let point = native.convert(NSPoint(x: x, y: native.bounds.height - 8), to: nil)
                    return NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: native.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    )!
                }
                native.mouseDown(with: event(.leftMouseDown, 4))
                for x in stride(from: 10, through: 160, by: 10) { native.mouseDragged(with: event(.leftMouseDragged, CGFloat(x))) }
                native.mouseUp(with: event(.leftMouseUp, 160))
                try await Task.sleep(for: .milliseconds(200))
            }

            RayonTerminalView.setCopyOnSelect(false)
            TestPasteboard.string = "untouched"
            try await drag()
            XCTAssertEqual(TestPasteboard.string, "untouched")

            RayonTerminalView.setCopyOnSelect(true)
            try await drag()
            XCTAssertTrue(TestPasteboard.string?.contains("Rayon select marker") == true)
        }
    #endif

    @MainActor
    func testRealSurfaceInputOutputResizeFontAndWindowTransfer() async throws {
        TestHost.prepare()
        let terminal = RayonTerminalView()
        let title = expectation(description: "OSC title")
        let bell = expectation(description: "bell")
        let input = expectation(description: "keyboard Enter")
        terminal.setupTitleChain { value in
            if value == "Rayon Ghostty Test" { title.fulfill() }
        }
        terminal.setupBellChain { bell.fulfill() }
        terminal.setupBufferChain { value in
            if value.contains("\r") { input.fulfill() }
        }
        // Output arriving before SwiftUI/AppKit presentation must survive.
        terminal.write("before attach\r\n")
        terminal.setTerminalFontSize(with: 16)
        let native = terminal.session.platformView()
        XCTAssertTrue(native === terminal.session.platformView())
        let window = TestHost(native)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))
        terminal.write("\u{1B}[31m中文 👻\u{1B}[0m\r\n\u{1B}]2;Rayon Ghostty Test\u{07}\u{07}")
        // Multi-byte UTF-8 scalars split across raw byte packets must reassemble in Ghostty without replacement characters.
        let splitUTF8 = Array("split-中-👻-end\r\n".utf8)
        for byte in splitUTF8 {
            terminal.write(Data([byte]))
        }
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        XCTAssertTrue(terminal.session.backend.readViewportText()?.contains("before attach") == true)
        XCTAssertTrue(terminal.session.backend.readViewportText()?.contains("中文 👻") == true)
        XCTAssertTrue(terminal.session.backend.readViewportText()?.contains("split-中-👻-end") == true)
        XCTAssertTrue(native.sendKey(.enter))
        await fulfillment(of: [title, bell, input], timeout: 5)
        XCTAssertEqual(native.fontSize, 16)

        let originalSize = terminal.requestTerminalSize()
        window.resize(CGSize(width: 900, height: 600))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertGreaterThan(terminal.requestTerminalSize().width, originalSize.width)
        terminal.setTerminalFontSize(with: 20)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(native.fontSize, 20)
        XCTAssertTrue(terminal.session.backend.readViewportText()?.contains("before attach") == true)

        // Push the original banner into scrollback before transferring the view.
        terminal.write((0..<100).map { "history \($0)\r\n" }.joined())
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())

        let secondWindow = TestHost(size: CGSize(width: 900, height: 600))
        native.removeFromSuperview()
        secondWindow.show(terminal.session.platformView())
        defer { secondWindow.close() }
        try await Task.sleep(for: .milliseconds(150))
        terminal.write("after move\r\n")
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        XCTAssertTrue(terminal.session.backend.readViewportText()?.contains("after move") == true)
        XCTAssertTrue(native.scrollToRow(0))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(terminal.session.backend.readViewportText()?.contains("before attach") == true)
    }

    /// A source that waits for room holds a flood's backlog to the high
    /// water mark, and is let go when its task ends or the view goes away.
    @MainActor
    func testAFloodIsPacedByTheTerminal() async throws {
        let terminal = RayonTerminalView()
        let window = TestHost(terminal.session.platformView())
        try await Task.sleep(for: .milliseconds(100))
        let chunk = Data(String(repeating: "yes yes yes yes\r\n", count: 3855).utf8)
        let backend = terminal.session.backend
        let peak = await Task.detached {
            var peak = 0
            for _ in 0 ..< 500 {
                terminal.write(chunk)
                peak = max(peak, backend.pendingOutputByteCount)
                await terminal.waitForRoom()
            }
            return peak
        }.value
        XCTAssertLessThan(peak, TerminalBacklog.highWater + chunk.count)

        // Far more than is parsed while this checks.
        for _ in 0 ..< 1000 { terminal.write(chunk) }
        XCTAssertFalse(terminal.write(chunk))
        let cancelled = Task { await terminal.waitForRoom() }
        try await Task.sleep(for: .milliseconds(20))
        cancelled.cancel()
        await cancelled.value
        let detached = Task { await terminal.waitForRoom() }
        try await Task.sleep(for: .milliseconds(20))
        window.close()
        await detached.value
    }

    /// Out of a window Ghostty would stop at the 64th title nobody took. The
    /// source goes on, the titles arrive, and what it sent is there when the
    /// terminal is back.
    @MainActor
    func testATerminalOutOfItsWindowHoldsNothingBack() async throws {
        let terminal = RayonTerminalView()
        let view = terminal.session.platformView()
        TestHost(view).close()
        let lastTitle = expectation(description: "the last title")
        terminal.setupTitleChain { if $0 == "title 199" { lastTitle.fulfill() } }
        terminal.write((0 ..< 200).map { "\u{1B}]2;title \($0)\u{07}" }.joined())
        terminal.write(Data(repeating: UInt8(ascii: "x"), count: TerminalBacklog.highWater * 2))
        let goesOn = expectation(description: "the source goes on")
        Task { await terminal.waitForRoom(); goesOn.fulfill() }
        await fulfillment(of: [goesOn, lastTitle], timeout: 5)

        let window = TestHost(view)
        defer { window.close() }
        terminal.write("\r\nback again\r\n")
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        XCTAssertTrue(terminal.session.backend.readViewportText()?.contains("back again") == true)
    }

    /// What a terminal reports is what brings somebody back to it, so it has
    /// to come through while its page is hidden or closed.
    @MainActor
    func testATerminalNobodyIsLookingAtStillReports() async throws {
        let terminal = RayonTerminalView()
        let view = terminal.session.platformView()
        let window = TestHost(view)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))

        let hidden = expectation(description: "a bell behind another page")
        terminal.setupBellChain { hidden.fulfill() }
        terminal.setActive(false)
        view.isHidden = true
        try await Task.sleep(for: .milliseconds(100))
        terminal.write("\u{07}")
        await fulfillment(of: [hidden], timeout: 2)

        let detached = expectation(description: "a bell with no window")
        terminal.setupBellChain { detached.fulfill() }
        window.close()
        // Ghostty drops a bell that follows another at once.
        try await Task.sleep(for: .milliseconds(200))
        terminal.write("\u{07}")
        await fulfillment(of: [detached], timeout: 2)
    }

    /// Find uses Ghostty's scrollback search: navigating to a match scrolls
    /// the viewport to it, and ending the search leaves the viewport usable.
    @MainActor
    func testSearchScrollsViewportToMatchInScrollback() async throws {
        let terminal = RayonTerminalView()
        let window = TestHost(terminal.session.platformView())
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(150))
        terminal.write("rayon-needle\r\n" + (0..<200).map { "filler \($0)\r\n" }.joined())
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        XCTAssertFalse(terminal.session.backend.readViewportText()?.contains("rayon-needle") == true)

        terminal.search("rayon-needle")
        terminal.showNextMatch()
        var found = false
        for _ in 0..<50 where !found {
            try await Task.sleep(for: .milliseconds(20))
            terminal.showNextMatch()
            found = terminal.session.backend.readViewportText()?.contains("rayon-needle") == true
        }
        XCTAssertTrue(found, "The viewport moves to the match in scrollback")
        terminal.endSearch()
    }

    /// The next match is further down the output, the previous one further
    /// up, as in every find bar.
    @MainActor
    func testNextMatchIsFurtherDown() async throws {
        let terminal = RayonTerminalView()
        let window = TestHost(terminal.session.platformView())
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(150))
        let filler = { (tag: String) in (0..<120).map { "\(tag) \($0)\r\n" }.joined() }
        terminal.write("needle-top\r\n" + filler("a") + "needle-middle\r\n" + filler("b") + "needle-bottom\r\n" + filler("c"))
        XCTAssertTrue(terminal.session.backend.waitForPendingOutput())
        func shows(_ text: String) -> Bool {
            terminal.session.backend.readViewportText()?.contains(text) == true
        }

        terminal.search("needle-")
        var atTop = false
        for _ in 0..<50 where !atTop {
            terminal.showNextMatch(backwards: true)
            try await Task.sleep(for: .milliseconds(20))
            atTop = shows("needle-top")
        }
        XCTAssertTrue(atTop, "Going up reaches the top match")
        terminal.showNextMatch()
        var down = false
        for _ in 0..<50 where !down {
            try await Task.sleep(for: .milliseconds(20))
            down = shows("needle-middle")
        }
        XCTAssertTrue(down, "The next match from the top one is the one below it, not the last")
        terminal.endSearch()
    }

    #if os(macOS)
        /// Two windows with one session: the one that gets the keyboard shows
        /// the terminal, and it comes back when that window closes.
        @MainActor
        func testATerminalFollowsTheKeyboardBetweenWindows() async throws {
            TestHost.prepare()
            let session = RayonTerminalSession()
            let terminal = session.platformView()
            func open() -> (NSWindow, TerminalHostView) {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let host = TerminalHostView(terminal: terminal)
                window.contentView = host
                window.orderFront(nil)
                return (window, host)
            }
            let (first, firstHost) = open()
            defer { first.close() }
            XCTAssertTrue(terminal.superview === firstHost)

            let (second, secondHost) = open()
            XCTAssertTrue(terminal.superview === firstHost, "A window without the keyboard takes nothing")
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: second)
            XCTAssertTrue(terminal.superview === secondHost)

            var cameBack = false
            firstHost.didTakeOver = { cameBack = true }
            second.close()
            for _ in 0..<50 where !cameBack { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(terminal.superview === firstHost, "The window that is left shows it again")
        }
    #endif

    @MainActor
    func testLastSessionReferenceMayBeReleasedBySSHWorker() async throws {
        let owner = SessionOwner()
        let window = TestHost()
        weak var native: PlatformTerminalView?
        autoreleasepool {
            let view = owner.session!.platformView()
            native = view
            window.show(view)
        }
        try await Task.sleep(for: .milliseconds(100))
        owner.session!.backend.receive(Data("live teardown surface".utf8))
        XCTAssertTrue(owner.session!.backend.waitForPendingOutput())
        XCTAssertTrue(owner.session!.backend.readViewportText()?.contains("live teardown surface") == true)
        window.close()
        await Task.detached { owner.releaseSession() }.value
        for _ in 0..<50 where native != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(native, "Detached native surface must be released, without a worker-thread teardown trap")
    }
}

private final class SessionOwner: Sendable {
    private let value = Mutex<RayonTerminalSession?>(.init())
    var session: RayonTerminalSession? { value.withLock { $0 } }
    func releaseSession() { value.withLock { $0 = nil } }
}
