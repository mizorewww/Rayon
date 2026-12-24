//
//  SSHBridgeTests.swift
//  RayonSSHTests
//
//  The two sides of a forwarded connection.
//

import NIOCore
import NIOPosix
import NIOTransportServices
@testable import RayonSSH
import XCTest

final class SSHBridgeTests: XCTestCase {
    private typealias Side = NIOAsyncChannel<ByteBuffer, ByteBuffer>

    /// Clients that end their writes and then read the answer, as `nc -N`
    /// does. What is lost when a side closes too soon is lost now and then,
    /// so there are many.
    func testAnswersArriveWholeAfterTheClientIsDone() async throws {
        let size = 64 * 1024
        let server = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture { try channel.pipeline.syncOperations.addHandler(Echo()) }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        let serverPort = try XCTUnwrap(server.localAddress?.port)
        let listener = try await NIOTSListenerBootstrap(group: NIOTSEventLoopGroup.singleton)
            .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
            .bind(host: "127.0.0.1", port: 0, childChannelInitializer: Self.wrap)
        let port = try XCTUnwrap(listener.channel.localAddress?.port)
        let forward = Task {
            try await listener.executeThenClose { clients in
                try await withThrowingDiscardingTaskGroup { group in
                    for try await client in clients {
                        group.addTask { await SSHConnection.bridge(client, try SSHConnection.connect(host: "127.0.0.1", port: serverPort)) }
                    }
                }
            }
        }

        try await withThrowingTaskGroup(of: Int.self) { clients in
            for index in 0 ..< 200 {
                if index >= 16, let received = try await clients.next() { XCTAssertEqual(received, size) }
                clients.addTask {
                    let client = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                        .channelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
                        .connect(host: "127.0.0.1", port: port, channelInitializer: Self.wrap)
                    return try await client.executeThenClose { inbound, outbound in
                        try await outbound.write(ByteBuffer(repeating: 7, count: size))
                        outbound.finish()
                        var received = 0
                        for try await chunk in inbound { received += chunk.readableBytes }
                        return received
                    }
                }
            }
            for try await received in clients { XCTAssertEqual(received, size) }
        }
        forward.cancel()
        _ = try? await forward.value
        try await server.close()
    }

    @Sendable private static func wrap(_ channel: Channel) -> EventLoopFuture<Side> {
        channel.eventLoop.makeCompletedFuture {
            try Side(wrappingChannelSynchronously: channel, configuration: .init(isOutboundHalfClosureEnabled: true))
        }
    }
}

private final class Echo: ChannelInboundHandler, Sendable {
    typealias InboundIn = ByteBuffer

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        context.writeAndFlush(data, promise: nil)
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if case ChannelEvent.inputClosed = event { context.close(mode: .output, promise: nil) }
    }
}
