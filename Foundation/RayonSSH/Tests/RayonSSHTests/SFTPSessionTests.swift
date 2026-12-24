//
//  SFTPSessionTests.swift
//  RayonSSHTests
//
//  SFTP against a server whose listings the test makes up.
//

import Foundation
import os
@testable import RayonSSH
import XCTest

final class SFTPSessionTests: XCTestCase {
    private func withSFTP(
        _ tree: FixedTreeSFTP,
        _ body: (SFTPSession) async throws -> Void
    ) async throws {
        let server = try await TestSSHServer.start(sftp: tree)
        let connection = try await server.connect()
        let sftp = try await connection.openSFTP()
        do {
            try await body(sftp)
        } catch {
            await sftp.close()
            await connection.close()
            await server.stop()
            throw error
        }
        await sftp.close()
        await connection.close()
        await server.stop()
    }

    /// Each listing closes the folder it opened: OpenSSH's sftp-server
    /// holds a few hundred handles, so browsing for a while ran it out.
    func testAListingClosesItsFolder() async throws {
        let tree = FixedTreeSFTP(["/home": [("notes.txt", "hello")]])
        try await withSFTP(tree) { sftp in
            for _ in 0 ..< 20 {
                let entries = try await sftp.entries(at: "/home")
                XCTAssertEqual(entries.map(\.name), ["notes.txt"])
            }
            // Asked while the session is open: closing it frees them all.
            XCTAssertEqual(tree.openedFolders.count, 20)
            XCTAssertEqual(tree.openFolderHandles, 0, "listings left folder handles open")
        }
    }

    /// Deleting asks the server about the item itself (lstat): listing
    /// its parent to find it cost a listing of a folder that may be huge.
    func testDeletingAFolderDoesNotListItsParent() async throws {
        let tree = FixedTreeSFTP([
            "/home": [("sub", nil), ("other.txt", "x")],
            "/home/sub": [("a.txt", "a")],
        ])
        try await withSFTP(tree) { sftp in
            try await sftp.removeItem(at: "/home/sub") { _ in }
        }
        XCTAssertEqual(tree.openedFolders, ["/home/sub"])
        XCTAssertEqual(tree.removedPaths, ["/home/sub/a.txt", "/home/sub"])
    }

    /// A server's listing decides the names a download writes: one that
    /// lists "../escaped", "a/b" or "..\\0" (which URL reads as "..") must not reach outside the folder the
    /// download goes to (CVE-2019-6111).
    func testADownloadStaysInsideItsFolder() async throws {
        let tree = FixedTreeSFTP([
            "/srv": [("../escaped", "evil"), ("a/b", "evil"), ("", "evil"), ("..\u{0}", "evil"), ("a\u{1}b", "evil"), ("tab\t", "evil"), (".", nil), ("..", nil), ("kept.txt", "kept")],
        ])
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let destination = scratch.appendingPathComponent("srv")
        try await withSFTP(tree) { sftp in
            let names = try await sftp.entries(at: "/srv").map(\.name)
            XCTAssertEqual(names, ["kept.txt"])
            try await sftp.download("/srv", to: destination) { _ in }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("escaped").path), "wrote outside the folder")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.path), ["srv"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), ["kept.txt"])
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("kept.txt"), encoding: .utf8), "kept")
    }

    func testInMemoryReadAndWriteRoundTripAndEnforceByteCap() async throws {
        let payload = String(repeating: "0123456789abcdef", count: 5000) // 80 KB across multiple SFTP chunks
        let tree = FixedTreeSFTP(["/etc": [("app.conf", "initial")]])
        try await withSFTP(tree) { sftp in
            let initial = try await sftp.readBytes(at: "/etc/app.conf", maxBytes: 1024)
            XCTAssertEqual(String(data: initial, encoding: .utf8), "initial")

            try await sftp.writeBytes(Data(payload.utf8), to: "/etc/app.conf")
            let roundTripped = try await sftp.readBytes(at: "/etc/app.conf", maxBytes: 100_000)
            XCTAssertEqual(String(data: roundTripped, encoding: .utf8), payload)

            do {
                _ = try await sftp.readBytes(at: "/etc/app.conf", maxBytes: 1024)
                XCTFail("expected byte limit error")
            } catch let error as SFTPByteLimitExceeded {
                XCTAssertEqual(error.bytes, Int64(payload.utf8.count))
            }

            do {
                _ = try await sftp.readBytes(at: "/etc", maxBytes: 1024)
                XCTFail("read a folder")
            } catch is SFTPIsDirectory {}
            XCTAssertEqual(tree.openFileHandles, 0, "in-memory reads and writes must close every handle")
        }
    }

    /// A folder comes down whole whatever sizes its files have, or the
    /// server says they have, without asking about each file again.
    func testAFolderDownloadsWholeFromItsListing() async throws {
        let contents = Dictionary(uniqueKeysWithValues: [0, 1, 31999, 32000, 32001, 64000, 100_000].map { count in
            ("\(count).bin", String((0 ..< count).map { Character(UnicodeScalar(UInt8(97 + $0 % 23))) }))
        })
        let tree = FixedTreeSFTP(
            ["/srv": contents.map { ($0.key, $0.value) }],
            // One in /proc, one that has grown and two that have shrunk since.
            sizes: ["/srv/100000.bin": 0, "/srv/64000.bin": 10, "/srv/32001.bin": 90000, "/srv/1.bin": 32000]
        )
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try await withSFTP(tree) { sftp in
            try await sftp.download("/srv", to: scratch) { _ in }
            XCTAssertEqual(tree.openFileHandles, 0)
        }
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: scratch.path)), Set(contents.keys))
        for (name, expected) in contents {
            XCTAssertEqual(try String(contentsOf: scratch.appendingPathComponent(name), encoding: .utf8), expected, name)
        }
        XCTAssertEqual(tree.askedPaths, ["/srv"])
    }

    /// A download that fails part way leaves no file that looks complete.
    func testAFailedDownloadLeavesNoFile() async throws {
        let tree = FixedTreeSFTP(["/srv": [("big.bin", String(repeating: "x", count: 200_000))]], broken: ["/srv/big.bin"])
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: local) }
        try await withSFTP(tree) { sftp in
            do {
                try await sftp.download("/srv/big.bin", to: local) { _ in }
                XCTFail("the download reported success")
            } catch {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: local.path), "a truncated file was left")
        }
    }

    func testTransferMeterThrottlesTo20HzAndDeliversInitialAndFinalEvents() {
        let events = OSAllocatedUnfairLock<[SFTPProgress]>(initialState: [])
        let t0 = ContinuousClock.now
        var meter = TransferMeter(file: "archive.tar", total: 100_000, now: t0) { progress in
            events.withLock { $0.append(progress) }
        }
        // Burst within < 50 ms is suppressed.
        meter.advance(to: 10_000, now: t0.advanced(by: .milliseconds(10)))
        meter.advance(to: 20_000, now: t0.advanced(by: .milliseconds(30)))
        meter.advance(to: 30_000, now: t0.advanced(by: .milliseconds(49)))
        XCTAssertEqual(events.withLock { $0.map(\.completed) }, [0])

        // At 50 ms it emits; subsequent < 50 ms ticks wait until completion.
        meter.advance(to: 40_000, now: t0.advanced(by: .milliseconds(50)))
        meter.advance(to: 80_000, now: t0.advanced(by: .milliseconds(70)))
        meter.finish(at: 100_000, now: t0.advanced(by: .milliseconds(85)))
        XCTAssertEqual(events.withLock { $0.map(\.completed) }, [0, 40_000, 100_000])
    }
}
