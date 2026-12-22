//
//  RayonStore+OpenSSHConfig.swift
//  RayonModule
//
//  Saves the servers of an OpenSSH configuration, with the keys and the
//  jump servers it names.
//

import Foundation

public extension RayonStore {
    /// Imports the servers `text` names into the "SSH Config" folder; one
    /// already saved under the same name is left as it is. Keys the
    /// configuration names are looked for where it says, then in
    /// `keyDirectory`.
    @discardableResult
    func importOpenSSHConfig(_ text: String, baseDirectory: URL? = nil, keyDirectory: URL? = nil) -> (importedServers: Int, importedIdentities: Int) {
        let directory = baseDirectory ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
        var importer = OpenSSHConfigImporter(config: OpenSSHConfig(text, directory: directory), store: self, keyDirectory: keyDirectory)
        return importer.run()
    }
}

@MainActor
private struct OpenSSHConfigImporter {
    static let groupName = "SSH Config"

    let config: OpenSSHConfig
    let store: RayonStore
    let keyDirectory: URL?

    /// The servers to save, jump servers named only in a `ProxyJump` too.
    private var machines: [RDMachine] = []
    private var identities: [RDIdentity] = []

    init(config: OpenSSHConfig, store: RayonStore, keyDirectory: URL?) {
        self.config = config
        self.store = store
        self.keyDirectory = keyDirectory
    }

    mutating func run() -> (importedServers: Int, importedIdentities: Int) {
        let hosts = config.aliases
            .filter { alias in !store.machines.contains { $0.name == alias } }
            .map { config.host($0) }
        machines = hosts.map { machine(for: $0) }
        for (index, host) in hosts.enumerated() {
            // A `Host *` may send every server through one it matches too.
            guard host.jumps.first?.host != host.alias else { continue }
            var previous: RDMachine?
            for jump in host.jumps { previous = jumpServer(jump, through: previous, for: machines[index].id) }
            guard let previous else { continue }
            machines[index].transport = .proxyJump
            machines[index].proxyJumpMachineID = previous.id
        }
        guard !machines.isEmpty else { return (0, 0) }
        let folder = store.folder(named: Self.groupName) ?? store.createFolder(named: Self.groupName)
        for identity in identities { store.save(identity) }
        for var machine in machines {
            machine.folderId = folder.id
            store.save(machine)
        }
        return (machines.count, identities.count)
    }

    private mutating func machine(for host: OpenSSHConfig.Host) -> RDMachine {
        RDMachine(
            remoteAddress: host.hostName,
            remotePort: host.port ?? "22",
            name: host.alias,
            lastConnection: Date(timeIntervalSince1970: 0),
            comment: String(localized: "Imported from ~/.ssh/config", bundle: .module),
            associatedIdentity: identity(for: host),
            sshUsername: host.user ?? ""
        )
    }

    /// The server a hop goes to: one there is already when it is the same
    /// in what the hop says, else one of its own.
    private mutating func jumpServer(_ jump: OpenSSHConfig.Jump, through previous: RDMachine?, for target: RDMachine.ID) -> RDMachine {
        let candidates = (machines + store.machines).filter { machine in
            machine.id != target
                && (jump.user == nil || jump.user == machine.sshUsername)
                && (jump.port == nil || jump.port == machine.remotePort)
                && (previous == nil || previous?.id == machine.proxyJumpMachineID)
        }
        if let same = candidates.first(where: { $0.name == jump.host }) ?? candidates.first(where: { $0.remoteAddress == jump.host }) {
            return same
        }
        var host = config.host(jump.host)
        // Named as `ssh -J` takes it, with the hops before it.
        host.alias = [previous.map { $0.name + "," }, jump.user.map { $0 + "@" }, jump.host, jump.port.map { ":" + $0 }].compactMap { $0 }.joined()
        host.user = jump.user ?? host.user
        host.port = jump.port ?? host.port
        var machine = machine(for: host)
        if let previous {
            machine.transport = .proxyJump
            machine.proxyJumpMachineID = previous.id
        }
        machines.append(machine)
        return machine
    }

    /// The identity a host signs in with: the one holding its key, else one
    /// for its user, else the SSH agent. Nil when it names neither.
    private mutating func identity(for host: OpenSSHConfig.Host) -> RDIdentity.ID? {
        let key = host.identityFile.flatMap(readKey)
        guard host.user != nil || key != nil else { return nil }
        let known = store.identities + identities
        let existing = if let key {
            known.first { $0.privateKey == key.privateKey }
        } else {
            known.first { $0.username == host.user } ?? known.first { $0.useSSHAgent && $0.group == Self.groupName }
        }
        if let existing { return existing.id }
        var identity = RDIdentity(
            username: host.user ?? "",
            privateKey: key?.privateKey ?? "",
            publicKey: key?.publicKey ?? "",
            comment: String(localized: "Imported from ssh_config (\(host.alias))", bundle: .module),
            group: Self.groupName
        )
        identity.useSSHAgent = key == nil
        identities.append(identity)
        return identity.id
    }

    private func readKey(_ file: URL) -> (privateKey: String, publicKey: String)? {
        let candidates = [file, keyDirectory?.appendingPathComponent(file.lastPathComponent)].compactMap { $0 }
        guard let found = candidates.first(where: { FileManager.default.isReadableFile(atPath: $0.path) }),
              let privateKey = try? String(contentsOf: found, encoding: .utf8), RDIdentity.looksLikePrivateKey(privateKey)
        else { return nil }
        return (privateKey, (try? String(contentsOf: found.appendingPathExtension("pub"), encoding: .utf8)) ?? "")
    }
}
