//
//  SSHForwardListenerTests.swift
//  RayonSSHTests
//
//  A forward's port is listened on before anything signs in.
//

import NIOCore
import NIOPosix
@testable import RayonSSH
import XCTest

final class SSHForwardListenerTests: XCTestCase {
    func testAPortInUseSaysSo() async throws {
        let taken = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .bind(host: "127.0.0.1", port: 0)
            .get()
        defer { taken.close(promise: nil) }
        let port = try XCTUnwrap(taken.localAddress?.port)
        for listen in [
            { try await SSHForwardListener.local(port: port, targetHost: "127.0.0.1", targetPort: 22) },
            { try await SSHForwardListener.dynamic(port: port) },
        ] {
            do {
                let listener = try await listen()
                await listener.close()
                XCTFail("listened on a port in use")
            } catch let error as SSHError {
                XCTAssertEqual(error, .portInUse(port))
            }
        }
    }

    /// A number put into a localized message as it is gets separators.
    func testAPortIsNamedWithoutSeparators() throws {
        let message = try XCTUnwrap(SSHError.portInUse(65535).errorDescription)
        XCTAssertTrue(message.contains("65535"), message)
    }

    /// A connection taken before the forward runs (while signing in) and
    /// a listener closed because signing in failed: the connection is
    /// closed with it. An async channel made for it on accept would trip
    /// NIO's unfinished-writer precondition once dropped.
    func testClosingAListenerClosesTheConnectionsWaitingOnIt() async throws {
        let free = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton).bind(host: "127.0.0.1", port: 0).get()
        let port = try XCTUnwrap(free.localAddress?.port)
        try await free.close()
        for listen in [
            { try await SSHForwardListener.local(port: port, targetHost: "127.0.0.1", targetPort: 22) },
            { try await SSHForwardListener.dynamic(port: port) },
        ] {
            var listener: SSHForwardListener? = try await listen()
            let client = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .connect(host: "127.0.0.1", port: port)
                .get()
            try await Task.sleep(for: .milliseconds(200))
            await listener?.close()
            listener = nil
            try await client.closeFuture.get()
        }
    }

    /// A forward stopped before it took a waiting connection closes it:
    /// a cancelled iteration drops what the listener buffered.
    func testStoppingAForwardClosesTheConnectionsWaitingOnIt() async throws {
        let server = try await TestSSHServer.start()
        let connection = try await server.connect()
        let free = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton).bind(host: "127.0.0.1", port: 0).get()
        let port = try XCTUnwrap(free.localAddress?.port)
        try await free.close()
        for listen in [
            { try await SSHForwardListener.local(port: port, targetHost: "127.0.0.1", targetPort: 22) },
            { try await SSHForwardListener.dynamic(port: port) },
        ] {
            let listener = try await listen()
            let client = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .connect(host: "127.0.0.1", port: port)
                .get()
            try await Task.sleep(for: .milliseconds(200))
            let forward = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await connection.runForward(listener)
            }
            _ = try? await forward.value
            let closed = client.eventLoop.makePromise(of: Bool.self)
            client.closeFuture.whenComplete { _ in closed.succeed(true) }
            client.eventLoop.scheduleTask(in: .seconds(3)) { closed.succeed(false) }
            let didClose = try await closed.futureResult.get()
            XCTAssertTrue(didClose, "a waiting connection stayed open")
            client.close(promise: nil)
        }
        await connection.close()
        await server.stop()
    }

    /// A client that connects and says nothing (a port check, a browser's
    /// preconnect) does not hold up a dynamic forward that is stopped.
    func testStoppingADynamicForwardClosesASilentClient() async throws {
        let server = try await TestSSHServer.start()
        let connection = try await server.connect()
        let listener = try await SSHForwardListener.dynamic(port: 0)
        let port = try XCTUnwrap(listener.localPort)
        let forward = Task { try await connection.runForward(listener) }
        let client = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connect(host: "127.0.0.1", port: port)
            .get()
        try await Task.sleep(for: .milliseconds(300))
        forward.cancel()
        let closed = client.eventLoop.makePromise(of: Bool.self)
        client.closeFuture.whenComplete { _ in closed.succeed(true) }
        client.eventLoop.scheduleTask(in: .seconds(3)) { closed.succeed(false) }
        let didClose = try await closed.futureResult.get()
        XCTAssertTrue(didClose, "the forward waits for a client that never speaks")
        client.close(promise: nil)
        _ = try? await forward.value
        await connection.close()
        await server.stop()
    }

    func testDynamicSOCKS5NegotiationRepliesAndClosesOnRejection() async throws {
        let server = try await TestSSHServer.start()
        let connection = try await server.connect()
        let free = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton).bind(host: "127.0.0.1", port: 0).get()
        let port = try XCTUnwrap(free.localAddress?.port)
        try await free.close()

        let listener = try await SSHForwardListener.dynamic(port: port)
        let forwardTask = Task { try await connection.runForward(listener) }

        func exchange(_ writes: [[UInt8]]) async throws -> [UInt8] {
            let received = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .connect(host: "127.0.0.1", port: port) { channel in
                    channel.eventLoop.makeCompletedFuture {
                        try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel)
                    }
                }
            return try await received.executeThenClose { inbound, outbound in
                var iterator = inbound.makeAsyncIterator()
                var transcript: [UInt8] = []
                for (index, packet) in writes.enumerated() {
                    var buffer = ByteBufferAllocator().buffer(capacity: packet.count)
                    buffer.writeBytes(packet)
                    try await outbound.write(buffer)
                    if index == 0, writes.count > 1, let greetingReply = try await iterator.next() {
                        transcript.append(contentsOf: greetingReply.readableBytesView)
                    }
                }
                while let chunk = try await iterator.next() {
                    transcript.append(contentsOf: chunk.readableBytesView)
                }
                return transcript
            }
        }

        // 1. Auth method 0x02 (username/password only) -> 0xFF (no acceptable methods).
        let noAuthReply = try await exchange([[0x05, 0x01, 0x02]])
        XCTAssertEqual(noAuthReply, [0x05, 0xFF])

        // 2. Greeting [5, 1, 0] + BIND command (0x02) -> [5, 0] then [5, 7, ...] (command unsupported).
        let bindReply = try await exchange([
            [0x05, 0x01, 0x00],
            [0x05, 0x02, 0x00, 0x01, 127, 0, 0, 1, 0x00, 0x50],
        ])
        XCTAssertEqual(Array(bindReply.prefix(4)), [0x05, 0x00, 0x05, 0x07])

        // 3. Greeting [5, 1, 0] + domain CONNECT example.com:443 -> [5, 0] then [5, 4, ...] (host unreachable when server refuses direct-tcpip).
        var connectPacket: [UInt8] = [0x05, 0x01, 0x00, 0x03, 11]
        connectPacket.append(contentsOf: "example.com".utf8)
        connectPacket.append(contentsOf: [0x01, 0xBB])
        let refusedReply = try await exchange([[0x05, 0x01, 0x00], connectPacket])
        XCTAssertEqual(Array(refusedReply.prefix(4)), [0x05, 0x00, 0x05, 0x04])

        forwardTask.cancel()
        _ = try? await forwardTask.value
        await connection.close()
        await server.stop()
    }
}

