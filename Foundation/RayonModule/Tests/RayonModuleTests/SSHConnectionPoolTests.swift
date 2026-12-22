//
//  SSHConnectionPoolTests.swift
//  RayonModuleTests
//
//  A pooled connection is keyed by what it signed in with, and one that
//  is still connecting is shared, failure included.
//

import CryptoKit
import NIOCore
import NIOPosix
import os
@testable import RayonModule
import XCTest

final class SSHConnectionPoolTests: XCTestCase {
    func testChangedSecretsChangeTheKey() {
        let identity = RDIdentity(username: "deploy", password: "old")
        let same = SSHConnectionPool.secretsFingerprint([], [identity])
        XCTAssertEqual(same, SSHConnectionPool.secretsFingerprint([], [identity]))
        XCTAssertFalse(same.contains("old"))

        var changed = identity
        changed.password = "new"
        XCTAssertNotEqual(same, SSHConnectionPool.secretsFingerprint([], [changed]))
        changed = identity
        changed.privateKey = "-----BEGIN OPENSSH PRIVATE KEY-----"
        XCTAssertNotEqual(same, SSHConnectionPool.secretsFingerprint([], [changed]))
        XCTAssertNotEqual(same, SSHConnectionPool.secretsFingerprint(["token-secret"], [identity]))
        // Fields are delimited: moving a character between two is a change.
        XCTAssertNotEqual(
            SSHConnectionPool.secretsFingerprint(["ab", "c"], []),
            SSHConnectionPool.secretsFingerprint(["a", "bc"], [])
        )
    }

    /// A digest anyone can recompute would let a guessed password be
    /// checked against the key.
    func testTheFingerprintIsNoPlainDigest() {
        let identity = RDIdentity(username: "deploy", password: "hunter2")
        var plain = SHA256()
        for value in [identity.id.uuidString, identity.username, identity.password, identity.privateKey, ""] {
            plain.update(data: Data(value.utf8))
            plain.update(data: Data([0]))
        }
        let digest = plain.finalize().map { String(format: "%02x", $0) }.joined()
        XCTAssertNotEqual(SSHConnectionPool.secretsFingerprint([], [identity]), digest)
    }

    /// A jump host's password changing changes the key of the servers
    /// reached through it.
    @MainActor
    func testTheJumpHostsSecretsAreInTheKey() throws {
        let test = try TestStorage()
        let store = test.store()
        store.publishesWorkerSnapshot = true
        defer { RayonStore.workerSnapshot.withLock { $0 = WorkerSnapshot() } }
        var jumpIdentity = RDIdentity(username: "jump", password: "old")
        let targetIdentity = RDIdentity(username: "target", password: "pw")
        store.save(jumpIdentity)
        store.save(targetIdentity)
        let bastion = RDMachine(remoteAddress: "bastion", remotePort: "22", name: "bastion", associatedIdentity: jumpIdentity.id)
        store.save(bastion)
        var target = RDMachine(remoteAddress: "target", remotePort: "22", name: "target", associatedIdentity: targetIdentity.id)
        target.transport = .proxyJump
        target.proxyJumpMachineID = bastion.id
        store.save(target)

        let before = SSHConnectionPool.key(for: target)
        jumpIdentity.password = "new"
        store.save(jumpIdentity)
        XCTAssertNotEqual(SSHConnectionPool.key(for: target), before)
    }

    /// A server that takes connections and never speaks, and a machine that
    /// signs in to it; `ended` counts the connections the client closed.
    @MainActor
    private func withSilentServer(
        _ body: @MainActor (_ machine: RDMachine, _ accepted: @escaping () -> Int, _ ended: @escaping () -> Int) async throws -> Void
    ) async throws {
        let counts = OSAllocatedUnfairLock(initialState: (accepted: 0, ended: 0))
        let server = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelInitializer { channel in
                counts.withLock { $0.accepted += 1 }
                channel.closeFuture.whenComplete { _ in counts.withLock { $0.ended += 1 } }
                return channel.eventLoop.makeSucceededVoidFuture()
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
        defer { server.close(promise: nil) }
        let test = try TestStorage()
        let store = test.store()
        store.publishesWorkerSnapshot = true
        defer { RayonStore.workerSnapshot.withLock { $0 = WorkerSnapshot() } }
        let identity = RDIdentity(username: "nobody", password: "pw")
        store.save(identity)
        let machine = RDMachine(remoteAddress: "127.0.0.1", remotePort: "\(server.localAddress!.port!)", name: "silent", associatedIdentity: identity.id)
        store.save(machine)
        try await body(machine, { counts.withLock { $0.accepted } }, { counts.withLock { $0.ended } })
    }

    @MainActor
    private func waitUntil(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition(), .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), message)
    }

    /// Nobody waits for the connect once every lease on it is cancelled:
    /// it ends, instead of holding the server until it times out.
    @MainActor
    func testCancellingEveryLeaseEndsTheConnecting() async throws {
        try await withSilentServer { machine, accepted, ended in
            let pool = SSHConnectionPool()
            let leases = (0 ..< 2).map { _ in Task { try await pool.lease(for: machine) } }
            try await waitUntil("no connection arrived") { accepted() == 1 }
            leases[0].cancel()
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(ended(), 0, "one cancelled lease ended the connecting another waits for")
            leases[1].cancel()
            try await waitUntil("the connecting went on for nobody") { ended() == 1 }
            for lease in leases {
                do {
                    _ = try await lease.value
                    XCTFail("signed in to a server that never speaks")
                } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
            }
        }
    }

    /// Closing Files while it connects closes the connection too.
    @MainActor
    func testClosingFilesWhileItConnectsEndsTheConnecting() async throws {
        try await withSilentServer { machine, accepted, ended in
            let files = FileTransferContext(machine: machine)
            try await waitUntil("no connection arrived") { accepted() == 1 }
            files.shutdown()
            try await waitUntil("the connection outlived the closed session") { ended() == 1 }
            XCTAssertFalse(files.connected)
            XCTAssertNil(files.failure)
        }
    }

    /// Leases taken while the first one connects share its outcome. One
    /// that failed was dropped by the first lease before the others had
    /// looked, and they connected (and asked about the host key) again.
    @MainActor
    func testLeasesWaitingOnAFailingConnectShareTheFailure() async throws {
        let accepted = OSAllocatedUnfairLock(initialState: 0)
        // Takes the connection and hangs up after a while, before SSH starts.
        let server = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelInitializer { channel in
                accepted.withLock { $0 += 1 }
                channel.eventLoop.scheduleTask(in: .milliseconds(500)) { channel.close(promise: nil) }
                return channel.eventLoop.makeSucceededVoidFuture()
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
        defer { server.close(promise: nil) }

        let test = try TestStorage()
        let store = test.store()
        store.publishesWorkerSnapshot = true
        defer { RayonStore.workerSnapshot.withLock { $0 = WorkerSnapshot() } }
        let identity = RDIdentity(username: "nobody", password: "pw")
        store.save(identity)
        let machine = RDMachine(remoteAddress: "127.0.0.1", remotePort: "\(server.localAddress!.port!)", name: "flaky", associatedIdentity: identity.id)
        store.save(machine)

        let pool = SSHConnectionPool()
        // The first lease resumes first when it runs at a higher priority
        // (the terminal beside a background forward reconnecting).
        let first = Task(priority: .high) { try await pool.lease(for: machine) }
        try await Task.sleep(for: .milliseconds(200))
        let others = (0 ..< 3).map { _ in Task(priority: .low) { try await pool.lease(for: machine) } }
        for lease in [first] + others {
            do {
                _ = try await lease.value
                XCTFail("signed in to a server that hangs up")
            } catch {}
        }
        XCTAssertEqual(accepted.withLock { $0 }, 1, "leases waiting on the failed connect connected again")
    }
}
