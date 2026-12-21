//
//  RDMachine+SSH.swift
//  RayonModule
//
//  How a saved server is reached and signed in to: its transport (TCP,
//  Cloudflare Access, UU Remote, a ProxyJump chain), its identity or else
//  every identity that signs in automatically, and the host key, which is
//  only trusted once the person has seen its fingerprint.
//

import Foundation
import os
import RayonSSH

public extension RDMachine {
    /// Why signing in to a server failed, worded for the person.
    struct SSHFailure: Error, LocalizedError, Sendable {
        public let message: String
        /// The server could not be reached, as opposed to refusing the identities.
        public let unreachable: Bool
        /// The cause, for the day's telemetry count.
        var outcome: TelemetryReport.ConnectionOutcome = .other

        public var errorDescription: String? { message }
    }

    /// Connects and signs in with `identity`, or else with each identity
    /// that authenticates automatically, one connection per identity.
    /// Returns the connection and the identity that signed in.
    ///
    /// A `background` connect (a reconnect nobody asked for) does not ask
    /// again about a host key the person turned down, and is left out of
    /// the day's telemetry, which counts the connections people open.
    func connectSSH(
        identity: RDIdentity?,
        autoIdentities: [RDIdentity],
        timeout: Duration,
        background: Bool = false,
        hint: (@Sendable (String) -> Void)? = nil
    ) async throws -> (SSHConnection, RDIdentity) {
        do {
            let (connection, identity) = try await connectSSH(identity: identity, autoIdentities: autoIdentities, timeout: timeout, background: background, hint: hint, visited: [])
            if !background {
                Telemetry.record(.connection(transport.telemetryTransport, .success, auth: identity.telemetryAuthMethod))
            }
            return (connection, identity)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if !background {
                Telemetry.record(.connection(transport.telemetryTransport, (error as? SSHFailure)?.outcome ?? .other, auth: nil))
            }
            throw error
        }
    }

    /// The machine's own identity when it has one, else the automatic ones;
    /// what the terminal, files, monitor, forwards and snippets all use.
    func connectSSH(
        timeout: Duration? = nil,
        background: Bool = false,
        hint: (@Sendable (String) -> Void)? = nil
    ) async throws -> (SSHConnection, RDIdentity) {
        let identity = RayonStore.workerAssociatedIdentity(for: self)
        if associatedIdentity != nil, identity == nil {
            throw SSHFailure(message: String(localized: "The identity this server signs in with no longer exists.", bundle: .module), unreachable: false)
        }
        return try await connectSSH(
            identity: identity,
            autoIdentities: RayonStore.workerIdentitiesForAutoAuth,
            timeout: timeout ?? .seconds(max(5, AppSettings.connectionTimeout.value)),
            background: background,
            hint: hint
        )
    }

    private func connectSSH(
        identity: RDIdentity?,
        autoIdentities: [RDIdentity],
        timeout: Duration,
        background: Bool,
        hint: (@Sendable (String) -> Void)?,
        visited: Set<UUID>
    ) async throws -> (SSHConnection, RDIdentity) {
        let candidates = identity.map { [$0] } ?? autoIdentities
        var reasons: [String] = []
        /// Whether a server turned an identity down: it was reached.
        var reachedServer = false
        for candidate in candidates {
            // The name sshd sees: the server's override wins over the identity's.
            let username = candidate.loginUsername(override: sshUsernameOverride)
            let credentials: [SSHCredential]
            do {
                credentials = try candidate.sshCredentials()
            } catch {
                reasons.append(String(localized: "\(username) with \(candidate.signInDescription): \(error.localizedDescription)", bundle: .module))
                continue
            }
            hint?("[i] \(String(localized: "Signing in as \(username) with \(candidate.signInDescription)", bundle: .module))")
            do {
                let connection = try await connect(
                    username: username,
                    credentials: credentials,
                    timeout: timeout,
                    background: background,
                    visited: visited
                )
                candidate.recordUse()
                return (connection, candidate)
            } catch SSHError.authenticationFailed {
                reachedServer = true
                reasons.append(String(localized: "\(username) with \(candidate.signInDescription) was not accepted.", bundle: .module))
            } catch let SSHError.agentUnavailable(reason) {
                reasons.append(String(localized: "\(username) with \(candidate.signInDescription): \(reason)", bundle: .module))
            }
        }
        // When no identity got as far as the server (there were none, or
        // none had a password or key), a server that cannot be reached
        // says so first: choosing another identity would not help.
        if !reachedServer {
            try await reach(timeout: timeout, background: background, visited: visited)
        }
        guard !candidates.isEmpty else {
            throw SSHFailure(message: String(localized: "No identity to sign in with. Choose one for the server, or let an identity authenticate automatically.", bundle: .module), unreachable: false, outcome: .noCredentials)
        }
        throw SSHFailure(
            message: ([String(localized: "Could not sign in to \(name.isEmpty ? remoteAddress : name).", bundle: .module)] + reasons).joined(separator: "\n"),
            unreachable: false,
            // Without a server's answer, no identity had a key or password it could offer.
            outcome: reachedServer ? .authFailed : .noCredentials
        )
    }

    /// Opens the server's transport without signing in; throws an
    /// unreachable failure when it cannot be opened.
    private func reach(timeout: Duration, background: Bool, visited: Set<UUID>) async throws {
        let transport = try await makeTransport(timeout: timeout, background: background, visited: visited)
        do {
            try await transport.reach(host: remoteAddress, port: sshPort, timeout: timeout)
        } catch let SSHError.connectionFailed(reason, cause) {
            throw SSHFailure(message: transport.isWebSocket ? cloudflareReason(reason) : reason, unreachable: true, outcome: .init(cause))
        } catch let refusal as SSHWebSocketEndpoint.Refusal {
            throw SSHFailure(message: cloudflareReason(refusal), unreachable: true, outcome: .tunnelFailed)
        } catch let failure as SSHFailure {
            throw failure
        } catch {
            throw SSHFailure(message: SSHTransport.describe(error), unreachable: true, outcome: .init(SSHTransport.cause(of: error)))
        }
    }

    /// The port connected to, and the host key saved under: 22 when the
    /// server's port is empty or not a number.
    var sshPort: Int {
        Int(remotePort) ?? 22
    }

    /// One connection attempt; asks about the host key and tries again
    /// when the person trusts it.
    private func connect(
        username: String,
        credentials: [SSHCredential],
        timeout: Duration,
        background: Bool,
        visited: Set<UUID>
    ) async throws -> SSHConnection {
        let host = remoteAddress
        let port = sshPort
        while true {
            let transport = try await makeTransport(timeout: timeout, background: background, visited: visited)
            let configuration = SSHConnection.Configuration(
                host: host,
                port: port,
                username: username,
                credentials: credentials,
                transport: transport,
                timeout: timeout,
                hostKeyStatus: { KnownHosts.shared.status(of: $0, host: host, port: port) }
            )
            do {
                let start = ContinuousClock.now
                let connection = try await SSHConnection.connect(configuration)
                if !background { Telemetry.record(.connectLatency(.now - start)) }
                return connection
            } catch let error as SSHError {
                switch error {
                case let .unknownHostKey(key):
                    guard await HostKeyTrust.confirm(KnownHosts.shared.question(offering: key, host: host, port: port), background: background) else {
                        // Nothing mismatched: the person turned down a key never seen before.
                        throw SSHFailure(message: String(localized: "The host key of \(host) was not trusted.", bundle: .module), unreachable: true, outcome: .hostKeyDeclined)
                    }
                    KnownHosts.shared.trust(key, host: host, port: port)
                case let .hostKeyChanged(offered, _):
                    guard await HostKeyTrust.confirm(KnownHosts.shared.question(offering: offered, host: host, port: port), background: background) else {
                        throw SSHFailure(message: error.localizedDescription, unreachable: true, outcome: .hostKeyMismatch)
                    }
                    KnownHosts.shared.trust(offered, host: host, port: port)
                case .authenticationFailed, .agentUnavailable:
                    throw error
                case let .connectionFailed(reason, cause):
                    throw SSHFailure(message: transport.isWebSocket ? cloudflareReason(reason) : reason, unreachable: true, outcome: .init(cause))
                default:
                    throw SSHFailure(message: error.localizedDescription, unreachable: true, outcome: error == .timedOut ? .timeout : .other)
                }
            } catch let refusal as SSHWebSocketEndpoint.Refusal {
                throw SSHFailure(message: cloudflareReason(refusal), unreachable: true, outcome: .tunnelFailed)
            }
        }
    }

    private func makeTransport(timeout: Duration, background: Bool, visited: Set<UUID>) async throws -> SSHTransport {
        switch transport {
        case .direct:
            return .tcp
        case .cloudflareAccess:
            var headers: [(String, String)] = []
            if !cloudflareServiceTokenID.isEmpty || !cloudflareServiceTokenSecret.isEmpty {
                headers = [("Cf-Access-Client-Id", cloudflareServiceTokenID), ("Cf-Access-Client-Secret", cloudflareServiceTokenSecret)]
            }
            let host = Self.cloudflareHostname(remoteAddress)
            guard !host.isEmpty else {
                throw SSHFailure(message: String(localized: "\"\(remoteAddress)\" is not a host name Cloudflare can serve.", bundle: .module), unreachable: true, outcome: .tunnelFailed)
            }
            return .webSocket(SSHWebSocketEndpoint(host: host, headers: headers))
        case .uuRemote:
            #if os(macOS)
                let machine = self
                return .socket { try await machine.openUUSSHStream(timeout: timeout) }
            #else
                throw SSHFailure(message: String(localized: "\(name) is not available in this build.", bundle: .module), unreachable: true, outcome: .tunnelFailed)
            #endif
        case .proxyJump:
            guard let jumpID = proxyJumpMachineID else {
                throw SSHFailure(message: String(localized: "ProxyJump server is not selected.", bundle: .module), unreachable: true)
            }
            var visited = visited
            visited.insert(id)
            guard !visited.contains(jumpID), visited.count <= 5 else {
                throw SSHFailure(message: String(localized: "ProxyJump chain contains a loop.", bundle: .module), unreachable: true)
            }
            guard let bastion = RayonStore.workerMachine(for: jumpID) else {
                throw SSHFailure(message: String(localized: "The configured ProxyJump server no longer exists.", bundle: .module), unreachable: true)
            }
            do {
                let (connection, _) = try await bastion.connectSSH(
                    identity: RayonStore.workerAssociatedIdentity(for: bastion),
                    autoIdentities: RayonStore.workerIdentitiesForAutoAuth,
                    timeout: timeout,
                    background: background,
                    hint: nil,
                    visited: visited
                )
                return .jump(connection)
            } catch let failure as SSHFailure {
                throw SSHFailure(message: String(localized: "Jump host \(bastion.name): \(failure.message)", bundle: .module), unreachable: true, outcome: failure.outcome)
            }
        }
    }

    /// "https://host/" and "host:443" as typed are the host itself.
    static func cloudflareHostname(_ hostname: String) -> String {
        var host = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = host.range(of: "://") { host = String(host[range.upperBound...]) }
        if let slash = host.firstIndex(of: "/") { host = String(host[..<slash]) }
        if host.hasSuffix(":443") { host.removeLast(4) }
        return host
    }

    private func cloudflareReason(_ refusal: SSHWebSocketEndpoint.Refusal) -> String {
        let host = Self.cloudflareHostname(remoteAddress)
        let asksForSignIn = refusal.location?.contains("/cdn-cgi/access/") == true || [302, 401, 403].contains(refusal.status)
        guard asksForSignIn else { return String(localized: "Could not open a Cloudflare tunnel to \(host) (HTTP \(refusal.status)).", bundle: .module) }
        if !cloudflareServiceTokenID.isEmpty {
            return String(localized: "Cloudflare Access did not accept the service token for \(host). Check its Client ID and Secret, and that the application's policy allows it (Service Auth).", bundle: .module)
        }
        return String(localized: "\(host) is protected by Cloudflare Access and asks to sign in. Add a service token to the server (Edit Server › Cloudflare Access): signing in with a browser is not supported yet.", bundle: .module)
    }

    private func cloudflareReason(_ reason: String) -> String {
        String(localized: "Could not open a Cloudflare tunnel to \(Self.cloudflareHostname(remoteAddress)): \(reason)", bundle: .module)
    }
}

private extension SSHTransport {
    var isWebSocket: Bool {
        if case .webSocket = self { return true }
        return false
    }
}

extension RDIdentity {
    /// What this identity offers the server. A key's passphrase is the
    /// identity's password; a key identity does not offer the password.
    /// `environment` is where the agent's socket is found.
    func sshCredentials(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> [SSHCredential] {
        if useSSHAgent {
            #if os(macOS)
                // The agent of the person's login session, as ssh and
                // libssh2 find it; launchd sets it for every app.
                guard let socket = environment["SSH_AUTH_SOCK"], !socket.isEmpty else {
                    throw SSHFailure(message: String(localized: "No SSH agent is running for this session (SSH_AUTH_SOCK is not set).", bundle: .module), unreachable: false)
                }
                return [.agent(SSHAgent(socketPath: socket))]
            #else
                throw SSHFailure(message: String(localized: "There is no SSH agent on iOS. Give the identity its private key instead.", bundle: .module), unreachable: false)
            #endif
        }
        if !privateKey.isEmpty {
            return try [.privateKey(decryptedKey())]
        }
        if !password.isEmpty {
            return [.password(password)]
        }
        throw SSHFailure(message: String(localized: "The identity has neither a password nor a private key.", bundle: .module), unreachable: false)
    }

    /// What the identity signs in with, for a status line: its key type
    /// and, when it has them, its group and comment.
    var signInDescription: String {
        var text = getKeyType()
        if !group.isEmpty { text = String(localized: "\(text) from \(group)", bundle: .module) }
        if !comment.isEmpty { text += " (\(comment))" }
        return text
    }

    /// Stamps the identity as used, at most once a minute.
    func recordUse() {
        let id = id
        let date = Date()
        Task { @MainActor in RayonStore.shared.noteIdentityUsed(id, at: date) }
    }
}

private typealias SSHFailure = RDMachine.SSHFailure

extension RDIdentity {
    private struct DecryptedKey {
        let text: String
        let passphrase: String
        let key: SSHPrivateKey
    }

    /// Keys read so far, by identity, while the app runs: decrypting a key
    /// takes its bcrypt rounds on every connect otherwise.
    private static let decryptedKeys = OSAllocatedUnfairLock<[RDIdentity.ID: DecryptedKey]>(initialState: [:])

    /// The identity's private key, read once per key and passphrase.
    func decryptedKey() throws -> SSHPrivateKey {
        let cached = Self.decryptedKeys.withLock { $0[id] }
        if let cached, cached.text == privateKey, cached.passphrase == password { return cached.key }
        let key = try SSHPrivateKey(text: privateKey, passphrase: password)
        Self.decryptedKeys.withLock { $0[id] = DecryptedKey(text: privateKey, passphrase: password, key: key) }
        return key
    }
}
