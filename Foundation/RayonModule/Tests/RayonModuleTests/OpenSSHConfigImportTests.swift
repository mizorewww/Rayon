import Foundation
@testable import RayonModule
import Testing

@Suite("OpenSSH Config Import")
@MainActor
struct OpenSSHConfigImportTests {
    @Test("Expands Include globs, guards cycles, and applies Host * defaults")
    func includeGlobsCyclesAndWildcardDefaults() throws {
        let testStorage = try TestStorage()
        let store = RayonStore(storage: testStorage.storage)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rayon-ssh-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let confDir = dir.appendingPathComponent("conf.d", isDirectory: true)
        try FileManager.default.createDirectory(at: confDir, withIntermediateDirectories: true)

        let alphaURL = confDir.appendingPathComponent("10-alpha.conf")
        let betaURL = confDir.appendingPathComponent("20-beta.conf")

        // Mutual Include cycle between 10-alpha.conf and 20-beta.conf must terminate cleanly.
        try """
        Include 20-beta.conf
        Host bastion
            HostName 198.51.100.1
            User ops
            Port 2222
        """.write(to: alphaURL, atomically: true, encoding: .utf8)

        try """
        Include 10-alpha.conf
        Host app-prod
            HostName 10.0.1.25
            ProxyJump bastion
        """.write(to: betaURL, atomically: true, encoding: .utf8)

        let rootConfig = """
        Include conf.d/*.conf

        Host *
            User deploy
            Port 2200
        """

        let result = store.importOpenSSHConfig(rootConfig, baseDirectory: dir)
        #expect(result.importedServers == 2)

        let bastion = try #require(store.machine(matchingAlias: "bastion"))
        #expect(bastion.remoteAddress == "198.51.100.1")
        #expect(bastion.remotePort == "2222")
        #expect(bastion.sshUsername == "ops")

        let appProd = try #require(store.machine(matchingAlias: "app-prod"))
        #expect(appProd.remoteAddress == "10.0.1.25")
        #expect(appProd.remotePort == "2200")
        #expect(appProd.sshUsername == "deploy")
        #expect(appProd.transport == .proxyJump)
        #expect(appProd.proxyJumpMachineID == bastion.id)

        withExtendedLifetime(testStorage) {}
    }
}
