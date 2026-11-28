//
//  SSHAgent.swift
//  RayonSSH
//
//  Signing in with the keys an SSH agent holds (ssh-agent, or any agent
//  behind SSH_AUTH_SOCK), over the agent protocol on NIOPosix Unix domain
//  sockets: list the identities asynchronously, then ask the agent to sign.
//  The private keys never leave the agent.
//
//  swift-nio-ssh asks a key for its signature synchronously on its channel's
//  event loop, so `sign` awaits the non-blocking NIOPosix agent future from an
//  isolated connection event loop while `identities` suspends asynchronously.
//

import Darwin
import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import Synchronization

public struct SSHAgent: Sendable {
    /// Dedicated 1-thread NIOPosix group for AF_UNIX agent sockets
    /// (`NIOTransportServices` does not support Unix domain sockets).
    private static let socketGroup = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    private static let maxPathBytes = MemoryLayout.size(ofValue: sockaddr_un().sun_path)

    /// One key the agent holds.
    public struct Identity: Sendable, Equatable {
        /// The public key blob: its type, then the key.
        public let blob: [UInt8]
        public let comment: String

        /// The key's type, "ssh-ed25519" for one.
        public var type: String {
            var buffer = ByteBuffer(bytes: blob)
            return buffer.readSSHText() ?? ""
        }
    }

    public let socketPath: String
    public let timeout: TimeInterval

    public init(socketPath: String, timeout: TimeInterval = 30) {
        self.socketPath = socketPath
        self.timeout = timeout
    }

    // draft-miller-ssh-agent message numbers
    fileprivate static let failure: UInt8 = 5
    private static let requestIdentities: UInt8 = 11
    private static let identitiesAnswer: UInt8 = 12
    private static let signRequest: UInt8 = 13
    private static let signResponse: UInt8 = 14

    public func identities() async throws -> [Identity] {
        var reply = try await requestFuture(Self.requestIdentities, payload: ByteBuffer()).get()
        guard reply.readInteger(as: UInt8.self) == Self.identitiesAnswer,
              let count = reply.readInteger(as: UInt32.self)
        else { throw SSHError.agentUnavailable(String(localized: "The SSH agent did not list its keys.", bundle: .module)) }
        var identities: [Identity] = []
        for _ in 0 ..< count {
            guard let blob = reply.readLengthPrefixedSlice(as: UInt32.self),
                  let comment = reply.readSSHText()
            else { throw SSHError.agentUnavailable(String(localized: "The SSH agent's list of keys is malformed.", bundle: .module)) }
            identities.append(Identity(blob: Array(blob.readableBytesView), comment: comment))
        }
        return identities
    }

    /// The agent's signature blob (its algorithm name, then the signature)
    /// of `data` with the key `blob`; `flags` picks rsa-sha2-256 (2) or
    /// rsa-sha2-512 (4) for an RSA key.
    func sign(_ data: some Collection<UInt8>, with blob: [UInt8], flags: UInt32) throws -> ByteBuffer {
        var payload = ByteBuffer()
        payload.writeSSHBytes(blob)
        payload.writeSSHBytes(data)
        payload.writeInteger(flags)
        var reply = try requestFuture(Self.signRequest, payload: payload).wait()
        guard reply.readInteger(as: UInt8.self) == Self.signResponse,
              let signature = reply.readLengthPrefixedSlice(as: UInt32.self)
        else { throw SSHError.agentUnavailable(String(localized: "The SSH agent did not sign with the key.", bundle: .module)) }
        return signature
    }

    /// Sends one framed agent request over a non-blocking NIOPosix Unix domain socket.
    private func requestFuture(_ type: UInt8, payload: ByteBuffer) -> EventLoopFuture<ByteBuffer> {
        let loop = Self.socketGroup.next()
        let utf8Count = socketPath.utf8.count
        guard utf8Count > 0, utf8Count < Self.maxPathBytes else {
            return loop.makeFailedFuture(
                SSHError.agentUnavailable(String(localized: "\"\(socketPath)\" is not an SSH agent socket.", bundle: .module))
            )
        }
        let reply = loop.makePromise(of: ByteBuffer.self)
        let limit = TimeAmount.nanoseconds(Int64(max(timeout, 0.1) * 1_000_000_000))
        let deadline = loop.scheduleTask(in: limit) {
            reply.fail(SSHError.agentUnavailable(String(localized: "The SSH agent stopped answering.", bundle: .module)))
        }
        reply.futureResult.whenComplete { _ in deadline.cancel() }

        let path = socketPath
        var outbound = ByteBufferAllocator().buffer(capacity: 5 + payload.readableBytes)
        outbound.writeInteger(UInt32(payload.readableBytes + 1))
        outbound.writeInteger(type)
        outbound.writeImmutableBuffer(payload)

        ClientBootstrap(group: loop)
            .connectTimeout(limit)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandlers(
                        ByteToMessageHandler(AgentFrameDecoder()),
                        AgentReplyHandler(reply: reply)
                    )
                }
            }
            .connect(unixDomainSocketPath: path)
            .whenComplete { [outbound] result in
                switch result {
                case let .success(channel):
                    reply.futureResult.whenComplete { _ in channel.close(promise: nil) }
                    channel.writeAndFlush(outbound).whenFailure { error in
                        reply.fail(SSHError.agentUnavailable(String(localized: "The SSH agent stopped answering.", bundle: .module)))
                        _ = error
                        channel.close(promise: nil)
                    }
                case let .failure(error):
                    let reason = SSHTransport.describe(error)
                    reply.fail(SSHError.agentUnavailable(String(localized: "Could not reach the SSH agent at \(path) (\(reason)).", bundle: .module)))
                }
            }
        return reply.futureResult
    }
}

private struct AgentFrameDecoder: ByteToMessageDecoder {
    typealias InboundOut = ByteBuffer

    mutating func decode(context: ChannelHandlerContext, buffer: inout ByteBuffer) throws -> DecodingState {
        guard let length = buffer.getInteger(at: buffer.readerIndex, as: UInt32.self) else {
            return .needMoreData
        }
        guard length > 0, length <= 256 * 1024 else {
            throw SSHError.agentUnavailable(String(localized: "The SSH agent sent a malformed reply.", bundle: .module))
        }
        guard buffer.readableBytes >= 4 + Int(length) else {
            return .needMoreData
        }
        buffer.moveReaderIndex(forwardBy: 4)
        let frame = buffer.readSlice(length: Int(length))!
        context.fireChannelRead(wrapInboundOut(frame))
        return .continue
    }
}

private final class AgentReplyHandler: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer

    private let reply: EventLoopPromise<ByteBuffer>
    private var resolved = false

    init(reply: EventLoopPromise<ByteBuffer>) {
        self.reply = reply
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard !resolved else { return }
        resolved = true
        let body = unwrapInboundIn(data)
        if body.getInteger(at: body.readerIndex, as: UInt8.self) == SSHAgent.failure {
            reply.fail(SSHError.agentUnavailable(String(localized: "The SSH agent refused the request.", bundle: .module)))
        } else {
            reply.succeed(body)
        }
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        if !resolved {
            resolved = true
            reply.fail(SSHError.agentUnavailable(String(localized: "The SSH agent stopped answering.", bundle: .module)))
        }
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        if !resolved {
            resolved = true
            let mapped = (error as? SSHError)
                ?? SSHError.agentUnavailable(String(localized: "The SSH agent stopped answering.", bundle: .module))
            reply.fail(mapped)
        }
        context.close(promise: nil)
    }
}

// MARK: Keys

extension SSHAgent {
    /// What signing in with the agent offers, key by key in the agent's
    /// order, each key's signature algorithms most preferred first: an RSA
    /// key's SHA-512, then SHA-256, then SHA-1. Key types the agent holds
    /// but cannot sign in with here (certificates) are left out.
    func offers(wait: AgentWait) async throws -> [[NIOSSHPrivateKey]] {
        try await identities().map { identity -> [NIOSSHPrivateKey] in
            switch identity.type {
            case "ssh-ed25519": [key(AgentEd25519.self, identity, wait)]
            case "ecdsa-sha2-nistp256": [key(AgentP256.self, identity, wait)]
            case "ecdsa-sha2-nistp384": [key(AgentP384.self, identity, wait)]
            case "ecdsa-sha2-nistp521": [key(AgentP521.self, identity, wait)]
            case "sk-ssh-ed25519@openssh.com": [key(AgentSKEd25519.self, identity, wait)]
            case "sk-ecdsa-sha2-nistp256@openssh.com": [key(AgentSKP256.self, identity, wait)]
            case "ssh-rsa": [key(AgentRSASHA512.self, identity, wait), key(AgentRSASHA256.self, identity, wait), key(AgentRSASHA1.self, identity, wait)]
            default: []
            }
        }
    }

    private func key<Algorithm: AgentAlgorithm>(_: Algorithm.Type, _ identity: Identity, _ wait: AgentWait) -> NIOSSHPrivateKey {
        NIOSSHPrivateKey(custom: AgentKey<Algorithm>(agent: self, blob: identity.blob, wait: wait))
    }
}

/// How one kind of agent key is named and signed. swift-nio-ssh names a
/// custom key, its blob and its signature with one static prefix, so each
/// kind is a type; an RSA key is offered once per signature algorithm,
/// with that algorithm as its blob's type, as RSAUserKey does.
protocol AgentAlgorithm: Sendable {
    static var name: String { get }
    static var flags: UInt32 { get }
}

extension AgentAlgorithm {
    static var flags: UInt32 { 0 }
}

enum AgentEd25519: AgentAlgorithm { static let name = "ssh-ed25519" }
enum AgentP256: AgentAlgorithm { static let name = "ecdsa-sha2-nistp256" }
enum AgentP384: AgentAlgorithm { static let name = "ecdsa-sha2-nistp384" }
enum AgentP521: AgentAlgorithm { static let name = "ecdsa-sha2-nistp521" }
enum AgentSKEd25519: AgentAlgorithm { static let name = "sk-ssh-ed25519@openssh.com" }
enum AgentSKP256: AgentAlgorithm { static let name = "sk-ecdsa-sha2-nistp256@openssh.com" }
enum AgentRSASHA512: AgentAlgorithm {
    static let name = "rsa-sha2-512"
    static let flags: UInt32 = 4
}

enum AgentRSASHA256: AgentAlgorithm {
    static let name = "rsa-sha2-256"
    static let flags: UInt32 = 2
}

enum AgentRSASHA1: AgentAlgorithm { static let name = "ssh-rsa" }

final class AgentKey<Algorithm: AgentAlgorithm>: NIOSSHPrivateKeyProtocol, Sendable {
    static var keyPrefix: String { Algorithm.name }

    let agent: SSHAgent
    let blob: [UInt8]
    let wait: AgentWait

    init(agent: SSHAgent, blob: [UInt8], wait: AgentWait) {
        self.agent = agent
        self.blob = blob
        self.wait = wait
    }

    var publicKey: NIOSSHPublicKeyProtocol {
        AgentPublicKey<Algorithm>(blob: blob)
    }

    func signature<D: DataProtocol>(for data: D) throws -> NIOSSHSignatureProtocol {
        var signature = try wait.measure { try agent.sign(Array(data), with: blob, flags: Algorithm.flags) }
        guard signature.readSSHText() == Algorithm.name else {
            throw AgentSignedAnotherAlgorithm(algorithm: Algorithm.name)
        }
        return AgentSignature<Algorithm>(rawRepresentation: Data(signature.readableBytesView))
    }
}

/// How long signing in has waited for the agent, which may be asking the
/// person (a confirmation, Touch ID): that is not the server being slow.
final class AgentWait: Sendable {
    private let state = Mutex<(total: Duration, since: ContinuousClock.Instant?)>((.zero, nil))

    func measure<T>(_ body: () throws -> T) rethrows -> T {
        state.withLock { $0.since = .now }
        defer {
            state.withLock { state in
                state.total += state.since.map { .now - $0 } ?? .zero
                state.since = nil
            }
        }
        return try body()
    }

    /// The time waited so far, a wait still going on included.
    var waited: Duration {
        state.withLock { $0.total + ($0.since.map { .now - $0 } ?? .zero) }
    }
}

/// The agent signed, but not with the algorithm asked for: an agent that
/// does not know the flags for RSA's SHA-2 signatures. The key's next
/// algorithm may still do.
struct AgentSignedAnotherAlgorithm: Error {
    let algorithm: String

    var sshError: SSHError {
        .agentUnavailable(String(localized: "The SSH agent signed with another algorithm than \(algorithm).", bundle: .module))
    }
}

final class AgentPublicKey<Algorithm: AgentAlgorithm>: NIOSSHPublicKeyProtocol, Sendable {
    static var publicKeyPrefix: String { Algorithm.name }

    /// The blob after its type name, which swift-nio-ssh writes itself.
    let body: [UInt8]

    init(blob: [UInt8]) {
        var buffer = ByteBuffer(bytes: blob)
        _ = buffer.readSSHText()
        body = Array(buffer.readableBytesView)
    }

    private init(body: [UInt8]) {
        self.body = body
    }

    var rawRepresentation: Data { Data(body) }

    /// Never asked of a client's own key.
    func isValidSignature<D: DataProtocol>(_: NIOSSHSignatureProtocol, for _: D) -> Bool { false }

    func write(to buffer: inout ByteBuffer) -> Int {
        buffer.writeBytes(body)
    }

    static func read(from buffer: inout ByteBuffer) throws -> Self {
        Self(body: buffer.readBytes(length: buffer.readableBytes) ?? [])
    }
}

/// The signature after its algorithm name, as the agent made it (for a
/// security key, with its flags and counter).
struct AgentSignature<Algorithm: AgentAlgorithm>: NIOSSHSignatureProtocol, Sendable {
    static var signaturePrefix: String { Algorithm.name }

    let rawRepresentation: Data

    func write(to buffer: inout ByteBuffer) -> Int {
        buffer.writeBytes(rawRepresentation)
    }

    static func read(from buffer: inout ByteBuffer) throws -> Self {
        Self(rawRepresentation: Data(buffer.readBytes(length: buffer.readableBytes) ?? []))
    }
}
