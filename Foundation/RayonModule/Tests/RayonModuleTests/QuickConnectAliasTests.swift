//
//  QuickConnectAliasTests.swift
//  RayonModuleTests
//

import Foundation
@testable import RayonModule
import Testing

@Suite @MainActor
struct QuickConnectAliasTests {
    @Test(arguments: zip(
        ["myserver", "  ssh myserver ", "SSH  web.prod", "", "ssh ", "SSH", "root@myserver", "ssh -p 22 myserver", "ssh -v", "my server"],
        ["myserver", "myserver", "web.prod", nil, nil, nil, nil, nil, nil, nil] as [String?]
    ))
    func quickConnectAliasAcceptsSingleWordWithOptionalSSHPrefix(input: String, expected: String?) {
        #expect(SSHCommandReader.quickConnectAlias(input) == expected)
    }

    @Test
    func aliasMatchesSavedNameBeforeAddressAndLeavesUserAtHostAsCommand() throws {
        let test = try TestStorage()
        let store = test.store()
        let tag = UUID().uuidString.prefix(8).lowercased()
        let byName = RDMachine(remoteAddress: "192.0.2.40", remotePort: "22", name: "Web-\(tag)")
        let byAddress = RDMachine(remoteAddress: "host-\(tag).example", remotePort: "2222", name: "Other-\(tag)")
        let shadow = RDMachine(remoteAddress: "web-\(tag)", remotePort: "22", name: "Shadow-\(tag)")
        for machine in [byName, byAddress, shadow] { store.save(machine) }

        #expect(store.machine(matchingAlias: "web-\(tag)")?.id == byName.id)
        #expect(store.machine(matchingAlias: "WEB-\(tag.uppercased())")?.id == byName.id)
        #expect(store.machine(matchingAlias: "HOST-\(tag).example")?.id == byAddress.id)
        #expect(store.machine(matchingAlias: "missing-\(tag)") == nil)
        #expect(store.machine(matchingAlias: "  ") == nil)

        #expect(store.machine(matchingQuickConnect: "ssh web-\(tag)")?.id == byName.id)
        #expect(store.machine(matchingQuickConnect: "other-\(tag)")?.id == byAddress.id)
        #expect(store.machine(matchingQuickConnect: "root@web-\(tag)") == nil)
        #expect(SSHCommandReader(quickConnect: "root@myserver") != nil)
        #expect(SSHCommandReader(quickConnect: "myserver") == nil)
    }
}
