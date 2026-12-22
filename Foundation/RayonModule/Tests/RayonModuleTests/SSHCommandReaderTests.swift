//
//  SSHCommandReaderTests.swift
//  RayonModuleTests
//

import Foundation
@testable import RayonModule
import Testing

@Suite
struct SSHCommandReaderTests {
    struct CommandCase: Sendable {
        let input: String
        let user: String
        let host: String
        let port: String
        let canonical: String
    }

    @Test(arguments: [
        CommandCase(input: "ssh root@example.com", user: "root", host: "example.com", port: "22", canonical: "ssh root@example.com -p 22"),
        CommandCase(input: "ssh ubuntu@10.0.0.8 -p 2222", user: "ubuntu", host: "10.0.0.8", port: "2222", canonical: "ssh ubuntu@10.0.0.8 -p 2222"),
        CommandCase(input: "ssh  root@example.com  -p  2222", user: "root", host: "example.com", port: "2222", canonical: "ssh root@example.com -p 2222"),
        CommandCase(input: "ssh Root@Example.COM -p 2222", user: "Root", host: "Example.COM", port: "2222", canonical: "ssh Root@Example.COM -p 2222"),
        CommandCase(input: "SSH root@example.com", user: "root", host: "example.com", port: "22", canonical: "ssh root@example.com -p 22"),
        CommandCase(input: "ssh -p 2222 ubuntu@10.0.0.8", user: "ubuntu", host: "10.0.0.8", port: "2222", canonical: "ssh ubuntu@10.0.0.8 -p 2222"),
        CommandCase(input: "ssh deploy@192.168.1.10 -p 2200", user: "deploy", host: "192.168.1.10", port: "2200", canonical: "ssh deploy@192.168.1.10 -p 2200"),
        CommandCase(input: "ssh root@example.com:2222", user: "root", host: "example.com", port: "2222", canonical: "ssh root@example.com -p 2222"),
        CommandCase(input: "ssh -p 2222 root@example.com:3333", user: "root", host: "example.com:3333", port: "2222", canonical: "ssh root@example.com:3333 -p 2222"),
        CommandCase(input: "ssh root@2001:db8::1", user: "root", host: "2001:db8::1", port: "22", canonical: "ssh root@2001:db8::1 -p 22"),
    ])
    func parsesDirectSSHCommands(_ item: CommandCase) throws {
        let reader = try #require(SSHCommandReader(command: item.input))
        #expect(reader.username == item.user)
        #expect(reader.remoteAddress == item.host)
        #expect(reader.remotePort == item.port)
        #expect(reader.command == item.canonical)
        #expect(!reader.usesCloudflareAccess)
        #expect(reader.machine.transport == .direct)
    }

    @Test(arguments: [
        "ssh example.com",
        "ssh @example.com",
        "ssh root@",
        "ssh",
        "mosh root@example.com",
        "ssh root@example.com -p abc",
        "ssh root@example.com -p 70000",
        "ssh root@example.com -v",
        "ssh -i key.pem root@example.com",
        "ssh -p 2222",
        "ssh root@example.com -p",
        "ssh -p abc root@example.com",
        "ssh root@example.com:",
        "ssh root@example.com:abc",
        "ssh root@example.com:70000",
        "ssh user:name@example.com",
        "ssh -o StrictHostKeyChecking=no root@example.com",
        "ssh -o 'ProxyCommand=nc -X 5 -x proxy:1080 %h %p' root@example.com",
        "ssh -o 'ProxyCommand=cloudflared access ssh root@example.com",
    ])
    func rejectsMalformedOrUnsupportedCommands(command: String) {
        #expect(SSHCommandReader(command: command) == nil)
    }

    @Test
    func titleIsWhatToTypeIntoQuickConnect() throws {
        #expect(SSHCommandReader(command: "ssh root@example.com")?.title == "root@example.com")
        #expect(SSHCommandReader(command: "ssh root@example.com -p 2222")?.title == "root@example.com:2222")
        #expect(SSHCommandReader(command: "ssh root@fe80::1 -p 2222")?.title == "root@fe80::1 -p 2222")
        let proxied = try #require(SSHCommandReader(command: "ssh \(SSHCommandReader.cloudflareProxyOption) root@example.com"))
        #expect(proxied.title == "\(SSHCommandReader.cloudflareProxyOption) root@example.com -p 22")
    }

    @Test
    func quickConnectParsesShorthandAndTypedUsernameOverridesIdentity() throws {
        #expect(SSHCommandReader(quickConnect: "root@example.com")?.remotePort == "22")
        #expect(SSHCommandReader(quickConnect: "root@example.com:2222")?.remotePort == "2222")
        #expect(SSHCommandReader(quickConnect: "ssh root@example.com:2222")?.remotePort == "2222")
        let full = try #require(SSHCommandReader(quickConnect: "SSH -p 2222 Root@Example.COM"))
        #expect(full.username == "Root" && full.remoteAddress == "Example.COM" && full.remotePort == "2222")
        for invalid in ["", "   ", "example.com"] {
            #expect(SSHCommandReader(quickConnect: invalid) == nil)
        }

        let machine = try #require(SSHCommandReader(quickConnect: "bob@192.168.64.1:2242")).machine
        let alice = RDIdentity(username: "alice")
        #expect(machine.sshUsernameOverride == "bob")
        #expect(alice.loginUsername(override: machine.sshUsernameOverride) == "bob")
        #expect(machine.sshLoginUsername(identity: alice) == "bob")
    }

    @Test(arguments: zip(
        ["roo", "ssh ubu", "ssh root@alpha -p 22", "xyz", "ro"],
        ["ssh root@alpha -p 22", "ssh ubuntu@beta -p 2222", nil, nil, nil] as [String?]
    ))
    func suggestionCompletesPrefixSkippingEmptyShortAndExactMatches(typed: String, expected: String?) {
        let recent = ["", "ssh -J jump root@alpha", "ssh root", "ssh root@alpha -p 22", "ssh ubuntu@beta -p 2222"]
        #expect(SSHCommandReader.suggestion(for: typed, in: recent) == expected)
    }

    @Test(arguments: [
        "ssh -o 'ProxyCommand=cloudflared access ssh --hostname %h' user@host.example.com",
        "ssh -o ProxyCommand='cloudflared access ssh --hostname %h' user@host.example.com",
        "ssh -o \"ProxyCommand cloudflared access ssh --hostname %h\" user@host.example.com",
        "ssh -oProxyCommand=\"/opt/homebrew/bin/cloudflared access ssh --hostname=%h\" user@host.example.com",
        "ssh user@host.example.com -o 'proxycommand=cloudflared access tcp -T %h'",
        "ssh -o 'ProxyCommand=cloudflared access ssh' user@host.example.com",
    ])
    func parsesCloudflareProxyCommandSpellings(command: String) throws {
        let reader = try #require(SSHCommandReader(command: command))
        #expect(reader.username == "user")
        #expect(reader.remoteAddress == "host.example.com")
        #expect(reader.usesCloudflareAccess)
        #expect(reader.machine.transport == .cloudflareAccess)
    }

    @Test
    func cloudflareLiteralHostnameRoundTripAndLegacyJSONDecode() throws {
        let literal = try #require(SSHCommandReader(command: "ssh -o 'ProxyCommand=cloudflared access ssh --hostname ssh.example.com' root@alias -p 2222"))
        #expect(literal.remoteAddress == "ssh.example.com" && literal.remotePort == "2222")

        let reader = try #require(SSHCommandReader(command: "ssh -o 'ProxyCommand=cloudflared access ssh --hostname %h' user@host.example.com"))
        #expect(SSHCommandReader(command: reader.command) == reader)
        #expect(SSHCommandReader(quickConnect: "-o 'ProxyCommand=cloudflared access ssh --hostname %h' user@host.example.com") == reader)

        let json = #"{"remoteAddress":"example.com","remotePort":"22","username":"root"}"#
        let decoded = try JSONDecoder().decode(SSHCommandReader.self, from: Data(json.utf8))
        #expect(!decoded.usesCloudflareAccess)
    }
}
