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
    func utf8BoundaryHoldsIncompleteTrailingScalar() {
        let bytes = Array("hi中文👻".utf8)
        for cut in 0 ... bytes.count {
            let prefix = Array(bytes.prefix(cut))
            let end = TerminalContext.completeUTF8Prefix(prefix)
            let decoded = String(decoding: prefix[..<end], as: UTF8.self)
            #expect(!decoded.contains("\u{FFFD}"))
        }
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
}
