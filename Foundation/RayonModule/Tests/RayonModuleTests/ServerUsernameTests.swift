//
//  ServerUsernameTests.swift
//  RayonModuleTests
//

import Foundation
@testable import RayonModule
import Testing

@Suite @MainActor
struct ServerUsernameTests {
    struct UsernameCase: Sendable {
        let serverUsername: String
        let identityUsername: String?
        let expectedOverride: String?
        let expectedLogin: String
    }

    @Test(arguments: [
        UsernameCase(serverUsername: "", identityUsername: "root", expectedOverride: nil, expectedLogin: "root"),
        UsernameCase(serverUsername: "  deploy ", identityUsername: "root", expectedOverride: "deploy", expectedLogin: "deploy"),
        UsernameCase(serverUsername: "  deploy ", identityUsername: nil, expectedOverride: "deploy", expectedLogin: "deploy"),
        UsernameCase(serverUsername: "   ", identityUsername: nil, expectedOverride: nil, expectedLogin: ""),
    ])
    func serverUsernameOverridesIdentity(_ item: UsernameCase) {
        let machine = RDMachine(remoteAddress: "192.0.2.23", remotePort: "22", sshUsername: item.serverUsername)
        let identity = item.identityUsername.map { RDIdentity(username: $0, password: "secret") }
        #expect(machine.sshUsernameOverride == item.expectedOverride)
        #expect(machine.sshLoginUsername(identity: identity) == item.expectedLogin)
        if let identity {
            #expect(identity.loginUsername(override: machine.sshUsernameOverride) == item.expectedLogin)
        }
    }

    @Test
    func sshUsernameSurvivesRoundTripAndOpenSSHImportSharesIdentityPerKey() throws {
        let test = try TestStorage()
        let saved = try test.storage.save(RDMachine(remoteAddress: "192.0.2.20", remotePort: "22", name: "web", sshUsername: "deploy"))
        #expect(test.storage.record(RDMachine.self, id: saved.id)?.sshUsername == "deploy")

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ServerUsernameTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sharedKey = "-----BEGIN OPENSSH PRIVATE KEY-----\n\(UUID().uuidString)\n-----END OPENSSH PRIVATE KEY-----\n"
        let otherKey = "-----BEGIN OPENSSH PRIVATE KEY-----\n\(UUID().uuidString)\n-----END OPENSSH PRIVATE KEY-----\n"
        try sharedKey.write(to: directory.appendingPathComponent("shared"), atomically: true, encoding: .utf8)
        try otherKey.write(to: directory.appendingPathComponent("other"), atomically: true, encoding: .utf8)

        let tag = UUID().uuidString.prefix(8)
        let config = """
        Host alpha-\(tag)
            HostName 192.0.2.30
            User root
            IdentityFile \(directory.path)/shared

        Host beta-\(tag)
            HostName 192.0.2.31
            User deploy
            IdentityFile \(directory.path)/shared

        Host gamma-\(tag)
            HostName 192.0.2.32
            User root
            IdentityFile \(directory.path)/other
        """

        let store = test.store()
        let result = store.importOpenSSHConfig(config)
        let machines = store.machines.filter { $0.name.hasSuffix("-\(tag)") }
        #expect(result.importedServers == 3 && result.importedIdentities == 2)
        #expect(Set(machines.compactMap(\.associatedIdentity)).count == 2)

        let alpha = try #require(machines.first { $0.name == "alpha-\(tag)" })
        let beta = try #require(machines.first { $0.name == "beta-\(tag)" })
        let gamma = try #require(machines.first { $0.name == "gamma-\(tag)" })
        #expect(alpha.associatedIdentity == beta.associatedIdentity)
        #expect(alpha.associatedIdentity != gamma.associatedIdentity)
        let shared = try #require(store.associatedIdentity(for: beta))
        #expect(shared.privateKey == sharedKey)
        #expect(beta.sshLoginUsername(identity: shared) == "deploy")
        #expect(alpha.sshLoginUsername(identity: shared) == "root")
    }
}
