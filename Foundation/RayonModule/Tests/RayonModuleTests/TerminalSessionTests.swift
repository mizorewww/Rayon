//
//  TerminalSessionTests.swift
//  RayonModuleTests
//

@testable import RayonModule
import XCTest

@MainActor
final class TerminalShutdownTests: XCTestCase {
    /// A shell that fails before its link reads as closed says why in
    /// words, not as an error dump.
    func testAShellThatEndsSaysWhyInWords() {
        let reset = TerminalContext.shellEndedMessage(POSIXError(.ECONNRESET), linkActive: true, address: "example.com")
        XCTAssertEqual(reset, "The shell ended (the server reset the connection).")
        let lost = TerminalContext.shellEndedMessage(POSIXError(.ECONNRESET), linkActive: false, address: "example.com")
        XCTAssertEqual(lost, "The connection to example.com was lost.")
    }

    func testShutdownResetsTerminalModesAndDiscardsInput() {
        let context = TerminalContext(
            machine: RDMachine(remoteAddress: "127.0.0.1", remotePort: "22", name: "closed"),
            startImmediately: false
        )
        context.insertBuffer("typed-before-close")
        context.shutdown()
        XCTAssertTrue(context.closed)
        XCTAssertTrue(context.destroyedSession)
        XCTAssertEqual(context.getBuffer(), "")
        context.insertBuffer("stale")
        XCTAssertEqual(context.getBuffer(), "")
        XCTAssertTrue(TerminalContext.modeReset.contains("\u{1B}7\u{1B}[?1049l"))
    }
}
