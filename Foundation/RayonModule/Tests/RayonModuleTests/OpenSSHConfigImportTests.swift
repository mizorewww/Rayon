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

    private func config(_ text: String) -> OpenSSHConfig {
        OpenSSHConfig(text, directory: URL(fileURLWithPath: "/etc/ssh"))
    }

    @Test("The first value of an option wins, from any block that matches, in file order")
    func firstValueWins() {
        let config = config("""
        User everyone
        Host web-1 web-2
            HostName %h.example.com
            Port = 2022   # not 22
        Host web-* !web-2
            Port 1
            IdentityFile "keys/web key"
        Match user root
            Port 3
        Host web-2
            User late
        """)
        #expect(config.aliases == ["web-1", "web-2"])
        #expect(config.host("web-1") == .init(
            alias: "web-1", hostName: "web-1.example.com", user: "everyone", port: "2022",
            identityFile: URL(fileURLWithPath: "/etc/ssh/keys/web key")
        ))
        #expect(config.host("web-2") == .init(alias: "web-2", hostName: "web-2.example.com", user: "everyone", port: "2022"))
    }

    @Test("A server's own key comes before one for a pattern")
    func ownKeyComesFirst() {
        let config = config("""
        IdentityFile /keys/default
        Host work
            IdentityFile /keys/work
        Host play
        """)
        #expect(config.host("work").identityFile?.path == "/keys/work")
        #expect(config.host("play").identityFile?.path == "/keys/default")
    }

    @Test("A file two blocks include applies to both")
    func fileIncludedTwice() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rayon-ssh-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "User deploy\nPort 2200".write(to: directory.appendingPathComponent("common"), atomically: true, encoding: .utf8)
        let config = OpenSSHConfig("Host a\nInclude common\nHost b\nInclude common", directory: directory)
        for alias in ["a", "b"] {
            #expect(config.host(alias) == .init(alias: alias, hostName: alias, user: "deploy", port: "2200"))
        }
    }

    @Test("A jump goes to the server of that name before one at that address")
    func jumpPrefersTheName() throws {
        let testStorage = try TestStorage()
        let store = RayonStore(storage: testStorage.storage)
        store.importOpenSSHConfig("""
        Host gate-root
            HostName gate.example.com
            User root
        Host gate.example.com
            User ops
        Host inner
            ProxyJump gate.example.com
        """)
        let gate = try #require(store.machines.first { $0.name == "gate.example.com" })
        #expect(store.machine(matchingAlias: "inner")?.proxyJumpMachineID == gate.id)
        withExtendedLifetime(testStorage) {}
    }

    @Test("A jump is read as [user@]host[:port], an IPv6 address or a URI", arguments: [
        ("none", []),
        ("bastion", [OpenSSHConfig.Jump(host: "bastion")]),
        ("ops@gate.example.com:2222", [.init(user: "ops", host: "gate.example.com", port: "2222")]),
        ("ssh://ops@[2001:db8::1]:22, 2001:db8::2", [.init(user: "ops", host: "2001:db8::1", port: "22"), .init(host: "2001:db8::2")]),
    ])
    func jumps(value: String, expected: [OpenSSHConfig.Jump]) {
        #expect(OpenSSHConfig.jumps(value) == expected)
    }

    @Test("Each hop of a ProxyJump is a server, and the last is the target's jump server")
    func jumpServersAreImported() throws {
        let testStorage = try TestStorage()
        let store = RayonStore(storage: testStorage.storage)
        let result = store.importOpenSSHConfig("""
        Host inner
            HostName 10.0.0.2
            ProxyJump ops@gate.example.com:2222,relay
        Host other
            HostName 10.0.0.3
            ProxyJump ops@gate.example.com:2222
        """)
        #expect(result.importedServers == 4)
        let gate = try #require(store.machine(matchingAlias: "gate.example.com"))
        #expect(gate.sshUsername == "ops")
        #expect(gate.remotePort == "2222")
        let relay = try #require(store.machine(matchingAlias: "relay"))
        #expect(relay.proxyJumpMachineID == gate.id)
        #expect(relay.name == "ops@gate.example.com:2222,relay")
        #expect(store.machine(matchingAlias: "inner")?.proxyJumpMachineID == relay.id)
        #expect(store.machine(matchingAlias: "other")?.proxyJumpMachineID == gate.id)
        #expect(store.machine(matchingAlias: "other")?.transport == .proxyJump)
        // A server is not its own jump server.
        store.importOpenSSHConfig("""
        Host door inside
        Host *
            ProxyJump door
        """)
        let door = try #require(store.machine(matchingAlias: "door"))
        #expect(door.transport == .direct)
        #expect(store.machine(matchingAlias: "inside")?.proxyJumpMachineID == door.id)
        // Again: they are there already.
        #expect(store.importOpenSSHConfig("Host inner").importedServers == 0)
        withExtendedLifetime(testStorage) {}
    }
}
