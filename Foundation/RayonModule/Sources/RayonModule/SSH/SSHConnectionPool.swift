//
//  SSHConnectionPool.swift
//  RayonModule
//
//  One SSH connection per server, shared: the terminal, files, monitor,
//  forwards, snippets and the VNC tunnel each lease it and open their own
//  channels on it. The connection closes when the last lease is released,
//  and a lease taken after it dropped connects again.
//

import CryptoKit
import Foundation
import os
import RayonSSH

public actor SSHConnectionPool {
    public static let shared = SSHConnectionPool()

    private struct Entry {
        let id = UUID()
        let connecting: Task<(SSHConnection, RDIdentity), Error>
        var leases = 1
        /// Leases asked for and not cancelled since.
        var wanted = 1
    }

    private var entries: [String: Entry] = [:]

    /// A lease on the server's connection, connecting when there is none.
    /// Cancelling every task that waits for it ends the connecting.
    /// `hint` hears about each identity tried while connecting. A
    /// `background` lease (a reconnect nobody asked for) does not ask again
    /// about a host key the person turned down.
    public func lease(
        for machine: RDMachine,
        background: Bool = false,
        hint: (@Sendable (String) -> Void)? = nil
    ) async throws -> SSHLease {
        let key = Self.key(for: machine)
        if let entry = entries[key] {
            // Counted before waiting: were the connect to fail meanwhile,
            // the first lease giving up would otherwise drop the entry,
            // and this one connect (and ask about the host key) again.
            // One still connecting is shared even when it fails.
            entries[key]?.leases += 1
            entries[key]?.wanted += 1
            let shared = try await finish(entry, key: key)
            guard !shared.connection.isActive else { return shared }
            // It has dropped since: replaced.
            if entries[key]?.id == entry.id { entries[key] = nil }
            return try await lease(for: machine, background: background, hint: hint)
        }
        let entry = Entry(connecting: Task { try await machine.connectSSH(background: background, hint: hint) })
        entries[key] = entry
        return try await finish(entry, key: key)
    }

    private func finish(_ entry: Entry, key: String) async throws -> SSHLease {
        do {
            let (connection, identity) = try await withTaskCancellationHandler {
                try await entry.connecting.value
            } onCancel: {
                Task { await self.giveUp(key: key, id: entry.id) }
            }
            try Task.checkCancellation()
            return SSHLease(connection: connection, identity: identity) { [weak self] in
                await self?.release(key: key, id: entry.id)
            }
        } catch {
            await release(key: key, id: entry.id)
            throw Task.isCancelled ? CancellationError() : error
        }
    }

    /// One waiting task was cancelled. After the last one there is nobody
    /// to connect for, and a lease taken from now on connects anew.
    private func giveUp(key: String, id: UUID) async {
        guard entries[key]?.id == id else { return }
        entries[key]?.wanted -= 1
        guard let entry = entries[key], entry.wanted == 0 else { return }
        entries[key] = nil
        entry.connecting.cancel()
        // It may have connected all the same.
        if let (connection, _) = try? await entry.connecting.value {
            await connection.close()
        }
    }

    private func release(key: String, id: UUID) async {
        guard var entry = entries[key], entry.id == id else { return }
        entry.leases -= 1
        guard entry.leases <= 0 else {
            entries[key] = entry
            return
        }
        entries[key] = nil
        if let (connection, _) = try? await entry.connecting.value {
            await connection.close()
        }
    }

    /// Everything that decides how the server is reached and signed in to,
    /// down to the identities' secrets and those of its jump hosts: a
    /// connection signed in with a password or key since changed is not
    /// handed out again.
    public static func connectionKey(
        for machine: RDMachine,
        identity: (RDMachine) -> RDIdentity? = { RayonStore.workerAssociatedIdentity(for: $0) },
        autoIdentities: () -> [RDIdentity] = { RayonStore.workerIdentitiesForAutoAuth },
        jumpMachine: (RDMachine.ID) -> RDMachine? = { RayonStore.workerMachine(for: $0) },
        visited: Set<RDMachine.ID> = []
    ) -> String {
        let identities = machine.associatedIdentity == nil
            ? autoIdentities()
            : identity(machine).map { [$0] } ?? []
        var visited = visited
        visited.insert(machine.id)
        let jump = machine.proxyJumpMachineID
            .flatMap { visited.contains($0) ? nil : jumpMachine($0) }
            .map { connectionKey(for: $0, identity: identity, autoIdentities: autoIdentities, jumpMachine: jumpMachine, visited: visited) } ?? ""
        return [
            machine.id.uuidString,
            machine.remoteAddress,
            machine.remotePort,
            machine.sshUsername,
            machine.associatedIdentity?.uuidString ?? "",
            "\(machine.transport)",
            machine.proxyJumpMachineID?.uuidString ?? "",
            machine.uuDeviceID,
            machine.uuAssistID,
            secretsFingerprint([machine.cloudflareServiceTokenID, machine.cloudflareServiceTokenSecret, machine.uuAssistCode], identities),
            jump,
        ].joined(separator: "\u{1F}")
    }

    static func key(for machine: RDMachine) -> String {
        connectionKey(for: machine)
    }

    /// Keys the fingerprints; made anew at each launch and never stored.
    private static let fingerprintKey = SymmetricKey(size: .bits256)

    /// An HMAC of what the identities sign in with and of `fields`, so the
    /// key never holds a secret itself, nor a digest that a guess could be
    /// checked against.
    static func secretsFingerprint(_ fields: [String], _ identities: [RDIdentity]) -> String {
        var hash = HMAC<SHA256>(key: fingerprintKey)
        func feed(_ value: String) {
            var value = value
            value.withUTF8 { buffer in
                hash.update(data: UnsafeRawBufferPointer(buffer))
            }
            var separator: UInt8 = 0
            withUnsafeBytes(of: &separator) { hash.update(data: $0) }
        }
        for field in fields {
            feed(field)
        }
        for identity in identities {
            feed(identity.id.uuidString)
            feed(identity.username)
            feed(identity.password)
            feed(identity.privateKey)
            feed(identity.publicKey)
            feed(identity.useSSHAgent ? "agent" : "")
        }
        let mac = hash.finalize()
        return String(unsafeUninitializedCapacity: 64) { output in
            let digits: StaticString = "0123456789abcdef"
            digits.withUTF8Buffer { table in
                var offset = 0
                for byte in mac {
                    output[offset] = table[Int(byte >> 4)]
                    output[offset + 1] = table[Int(byte & 0x0F)]
                    offset += 2
                }
            }
            return 64
        }
    }
}

/// A share of a pooled connection. Release it when done; one that is
/// dropped unreleased is released then.
public final class SSHLease: Sendable {
    public let connection: SSHConnection
    /// The identity the connection signed in with.
    public let identity: RDIdentity
    private let releaser: OSAllocatedUnfairLock<(@Sendable () async -> Void)?>

    init(connection: SSHConnection, identity: RDIdentity, release: @escaping @Sendable () async -> Void) {
        self.connection = connection
        self.identity = identity
        releaser = OSAllocatedUnfairLock(initialState: release)
    }

    public func release() {
        guard let release = releaser.withLock({ value in defer { value = nil }; return value }) else { return }
        Task { await release() }
    }

    deinit {
        release()
    }
}
