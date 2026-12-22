//
//  SSHKeepalive.swift
//  RayonSSH
//
//  Notices a server that has stopped answering. A connection whose server
//  went to sleep, lost its network or sits behind a NAT that forgot it
//  stays "active" until TCP gives up, which can take hours; until then
//  everything opened on it waits for an answer that never comes.
//
//  When the server has said nothing for an interval, this asks it
//  something that needs a reply; after `limit` unanswered asks in a row
//  the connection is closed, which fails everything waiting on it. TCP
//  keepalive is not enough: a frozen server's kernel still answers it.
//
//  Whoever shows the connection hears of the silence from the first ask
//  left unanswered on, long before the connection is given up.
//

import Foundation
import NIOCore
@preconcurrency import NIOSSH
import Synchronization

final class SSHKeepalive: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = Any

    private let interval: TimeAmount
    private let limit: Int
    private let silence: SSHSilence
    private var heard = false
    private var lastHeard = Date()
    private var unanswered = 0
    private var timer: Scheduled<Void>?

    init(interval: TimeAmount, limit: Int = 6, silence: SSHSilence) {
        self.interval = interval
        self.limit = limit
        self.silence = silence
    }

    func handlerAdded(context: ChannelHandlerContext) {
        schedule(context)
    }

    func handlerRemoved(context _: ChannelHandlerContext) {
        timer?.cancel()
    }

    func channelInactive(context: ChannelHandlerContext) {
        timer?.cancel()
        silence.finish()
        context.fireChannelInactive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        heard = true
        lastHeard = Date()
        if unanswered > 0 {
            unanswered = 0
            silence.report(since: nil)
        }
        context.fireChannelRead(data)
    }

    private func schedule(_ context: ChannelHandlerContext) {
        timer = context.eventLoop.assumeIsolated().scheduleTask(in: interval) { [self] in
            tick(context)
        }
    }

    private func tick(_ context: ChannelHandlerContext) {
        guard context.channel.isActive else { return }
        if heard {
            heard = false
        } else if unanswered >= limit {
            context.close(promise: nil)
            return
        } else {
            if unanswered > 0 { silence.report(since: lastHeard) }
            unanswered += 1
            ping(context)
        }
        schedule(context)
    }

    private func ping(_ context: ChannelHandlerContext) {
        guard let ssh = try? context.pipeline.syncOperations.handler(type: NIOSSHHandler.self) else { return }
        ssh.sendTCPForwardingRequest(Self.ask, promise: nil)
    }

    /// swift-nio-ssh sends only TCP-forwarding global requests, so the ask
    /// is to cancel a forward that does not exist; servers answer it with a
    /// refusal, which is all the reply needed. It runs nothing on the
    /// server, so an account that may not run commands answers it too.
    static let ask = GlobalRequest.TCPForwardingRequest.cancel(host: "keepalive@rayon", port: 0)
}

/// Tells every terminal on a connection since when its server is silent.
final class SSHSilence: Sendable {
    private struct State {
        var since: Date?
        var isOver = false
        var listeners: [UUID: AsyncStream<Date?>.Continuation] = [:]
    }

    private let state = Mutex(State())

    /// Starts with how things are now, then every change until the
    /// connection closes.
    func updates() -> AsyncStream<Date?> {
        let (stream, continuation) = AsyncStream.makeStream(of: Date?.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.listeners.removeValue(forKey: id) }
        }
        let (since, isOver) = state.withLock {
            if !$0.isOver { $0.listeners[id] = continuation }
            return ($0.since, $0.isOver)
        }
        continuation.yield(since)
        if isOver { continuation.finish() }
        return stream
    }

    func report(since: Date?) {
        let listeners = state.withLock { state -> [AsyncStream<Date?>.Continuation] in
            guard state.since != since else { return [] }
            state.since = since
            return Array(state.listeners.values)
        }
        listeners.forEach { $0.yield(since) }
    }

    func finish() {
        let listeners = state.withLock { state in
            state.isOver = true
            defer { state.listeners = [:] }
            return Array(state.listeners.values)
        }
        listeners.forEach { $0.finish() }
    }
}
