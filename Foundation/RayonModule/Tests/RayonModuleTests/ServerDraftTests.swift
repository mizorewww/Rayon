//
//  ServerDraftTests.swift
//  RayonModuleTests
//

import Foundation
@testable import RayonModule
import Testing

@Suite
struct ServerDraftTests {
    private func draft(address: String = "192.0.2.1", port: String = "22") -> ServerDraft {
        var draft = ServerDraft()
        draft.address = address
        draft.port = port
        return draft
    }

    @Test(arguments: ["0", "00", "65536", "-1", "", "ssh", "2 2"])
    func invalidPortsAreRefused(port: String) {
        #expect(draft(port: port).problem == .invalidPort)
    }

    @Test(arguments: ["1", "22", "65535", " 22 "])
    func validPortsPass(port: String) {
        #expect(draft(port: port).problem == nil)
    }

    @Test
    func addressJumpServerAndVNCPortAreValidatedInContext() {
        #expect(draft(address: "   ").problem == .emptyAddress)

        var jumpDraft = draft()
        jumpDraft.transport = .proxyJump
        #expect(jumpDraft.problem == .noJumpServer)
        jumpDraft.proxyJumpMachineID = UUID()
        #expect(jumpDraft.problem == nil)

        var vncDraft = draft()
        vncDraft.vncPort = "0"
        #expect(vncDraft.problem == nil)
        vncDraft.remoteDesktopProtocol = .vnc
        #expect(vncDraft.problem == .invalidVNCPort)
        vncDraft.vncPort = ""
        #expect(vncDraft.problem == nil)
    }

    @Test
    func applyTrimsAndKeepsFieldsTheEditorDoesNotShow() {
        var machine = RDMachine(remoteAddress: "old", remotePort: "22")
        machine.uuFPS = 30
        machine.lastBanner = "hello"
        var draft = ServerDraft(machine, folder: "")
        draft.address = " host.example "
        draft.port = " 2222 "
        draft.name = "  "
        draft.startFolder = ""
        draft.serviceTokenID = "id"
        let saved = draft.apply(to: machine, folderId: nil)
        #expect(saved.remoteAddress == "host.example")
        #expect(saved.remotePort == "2222")
        #expect(saved.name == "host.example")
        #expect(saved.fileTransferLoginPath == "/")
        #expect(saved.cloudflareServiceTokenID.isEmpty)
        #expect(saved.uuFPS == 30 && saved.lastBanner == "hello")
        #expect(ServerDraft(saved, folder: "").apply(to: saved, folderId: nil) == saved)
    }
}
