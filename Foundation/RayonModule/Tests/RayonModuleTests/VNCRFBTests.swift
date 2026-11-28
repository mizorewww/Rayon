//
//  VNCRFBTests.swift
//  RayonModuleTests
//
//  Covers VNC machine credential resolution, authentication-downgrade
//  prevention, SSH tunnel ephemeral port binding, Bonjour host matching,
//  RoyalVNCKit keycode mapping, and shared canvas geometry.
//

@testable import RayonModule
import CoreGraphics
import RayonSSH
import RoyalVNCKit
import XCTest

final class VNCRFBTests: XCTestCase {
    // MARK: Machine credential resolution

    func testVNCPasswordFallsBackToIdentity() {
        var machine = RDMachine()
        let identity = RDIdentity(username: "u", password: "identity-password")
        XCTAssertEqual(machine.resolvedVNCPassword(identity: identity), "identity-password")
        machine.vncPassword = "explicit"
        XCTAssertEqual(machine.resolvedVNCPassword(identity: identity), "explicit")
    }

    func testVNCUsernameFallsBackOnlyWithIdentityPassword() {
        let identity = RDIdentity(username: "alice", password: "login")
        var machine = RDMachine()
        XCTAssertEqual(machine.resolvedVNCUsername(identity: identity), "alice")
        // A stored VNC password is not the identity's: VNC auth, no user.
        machine.vncPassword = "vnc-only"
        XCTAssertEqual(machine.resolvedVNCUsername(identity: identity), "")
        machine.vncUsername = "bob"
        XCTAssertEqual(machine.resolvedVNCUsername(identity: identity), "bob")
    }

    @MainActor
    func testReconnectUsesTheServerAsSavedNow() throws {
        let test = try TestStorage()
        let store = test.store()
        var machine = RDMachine(remoteAddress: "127.0.0.1", remotePort: "22", name: "desktop")
        machine.vncPassword = "wrong"
        XCTAssertTrue(store.save(machine))
        let session = RemoteDesktopSession(machine: machine, protocolType: .none, store: store)
        machine.vncPassword = "corrected"
        machine.uuFPS = 30
        XCTAssertTrue(store.save(machine))
        session.connect()
        XCTAssertEqual(session.machine.vncPassword, "corrected")
        XCTAssertEqual(session.streamSettings, RemoteDesktopStreamSettings(machine: machine))
        session.disconnect()
    }

    // MARK: Security & downgrade protection

    func testSecurityNeverDowngradesToNoneWithPassword() {
        XCTAssertThrowsError(
            try VNCRFBDriver.validateAuthentication(password: "pw", username: "", requestedType: nil)
        ) { error in
            XCTAssertEqual((error as? RemoteDesktopFailure)?.message.contains("without authentication"), true)
        }
        XCTAssertThrowsError(
            try VNCRFBDriver.validateAuthentication(password: "pw", username: "alice", requestedType: nil)
        )
        XCTAssertNoThrow(
            try VNCRFBDriver.validateAuthentication(password: "", username: "", requestedType: nil)
        )
    }

    func testSecurityCredentialRequirements() {
        XCTAssertNoThrow(
            try VNCRFBDriver.validateAuthentication(password: "pw", username: "", requestedType: .vnc)
        )
        XCTAssertThrowsError(
            try VNCRFBDriver.validateAuthentication(password: "", username: "", requestedType: .vnc)
        )
        XCTAssertNoThrow(
            try VNCRFBDriver.validateAuthentication(password: "pw", username: "alice", requestedType: .appleRemoteDesktop)
        )
        XCTAssertThrowsError(
            try VNCRFBDriver.validateAuthentication(password: "pw", username: "", requestedType: .appleRemoteDesktop)
        )
        XCTAssertThrowsError(
            try VNCRFBDriver.validateAuthentication(password: "", username: "alice", requestedType: .appleRemoteDesktop)
        )
        XCTAssertThrowsError(
            try VNCRFBDriver.validateAuthentication(password: "", username: "", requestedType: .appleRemoteDesktop)
        )
    }

    // MARK: SSH loopback listener ephemeral port

    func testSSHForwardListenerExposesEphemeralLoopbackPort() async throws {
        let listener = try await SSHForwardListener.local(port: 0, targetHost: "127.0.0.1", targetPort: 5900)
        let bound = try XCTUnwrap(listener.localPort)
        XCTAssertGreaterThan(bound, 0)
        await listener.close()
    }

    // MARK: Bonjour discovery matching

    func testDiscoveredHostMatchesSavedVNCServer() {
        let host = VNCDiscoveredHost(name: "Studio_Mac", hostName: "Studio-Mac.local", port: 5900)
        XCTAssertEqual(host.displayName, "Studio Mac")
        let generated = host.makeMachine()
        XCTAssertEqual(generated.remoteDesktopProtocol, .vnc)
        XCTAssertEqual(generated.remoteAddress, "Studio-Mac.local")
        XCTAssertEqual(generated.vncPort, "5900")
        XCTAssertTrue(host.matches(generated))

        var differentPort = generated
        differentPort.vncPort = "5901"
        XCTAssertFalse(host.matches(differentPort))
    }

    // MARK: Keycode & Unicode KeySym mapping

    func testKeySymsForCharacters() {
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "a"), 0x61)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "Z"), 0x5A)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "\n"), VNCKeyCode.return.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "\t"), VNCKeyCode.tab.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "\u{7F}"), VNCKeyCode.delete.rawValue)
        // Latin-1 supplement (U+00A0...U+00FF) maps to the identical KeySym.
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "é"), 0xE9)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "\u{A0}"), 0xA0)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "ü"), 0xFC)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "ÿ"), 0xFF)
        // Non-Latin-1 uses RFC 6143 0x01000000 | scalar.
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "中"), 0x0100_4E2D)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forCharacter: "Ā"), 0x0100_0100)
    }

    func testKeySymsForKeyCodesAndNonCharacterInputs() {
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 36, characters: "\r"), VNCKeyCode.return.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 53, characters: ""), VNCKeyCode.escape.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 123, characters: ""), VNCKeyCode.leftArrow.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 124, characters: ""), VNCKeyCode.rightArrow.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 126, characters: ""), VNCKeyCode.upArrow.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 125, characters: ""), VNCKeyCode.downArrow.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 122, characters: ""), VNCKeyCode.f1.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 55, characters: ""), VNCKeyCode.command.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 58, characters: ""), VNCKeyCode.option.rawValue)
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 0, characters: "a"), 0x61)

        XCTAssertNil(RemoteDesktopKeymap.keySym(forCharacter: "\u{3}"))
        XCTAssertNil(RemoteDesktopKeymap.keySym(forCharacter: "UIKeyInputLeftArrow"))
        XCTAssertNil(RemoteDesktopKeymap.keySym(forCharacter: "\u{F702}"))
        XCTAssertNil(RemoteDesktopKeymap.keySym(forCharacter: ""))
        XCTAssertEqual(RemoteDesktopKeymap.keySym(forKeyCode: 8, characters: "c"), 0x63)
    }

    // MARK: Shared canvas geometry

    func testCanvasGeometryAspectFitNormalizedPointAndScroll() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let fb = CGSize(width: 1920, height: 1080)
        let fit = RemoteDesktopCanvasGeometry.aspectFitRect(framebuffer: fb, in: bounds)
        XCTAssertEqual(fit.width, 1000, accuracy: 0.01)
        XCTAssertEqual(fit.height, 562.5, accuracy: 0.01)
        XCTAssertEqual(fit.minY, 218.75, accuracy: 0.01)

        // Center maps to (0.5, 0.5); slight letterbox slop clamps to edge; far letterbox is nil.
        let center = RemoteDesktopCanvasGeometry.normalizedPoint(location: CGPoint(x: 500, y: 500), in: fit, framebuffer: fb)
        XCTAssertEqual(try XCTUnwrap(center).x, 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(center).y, 0.5, accuracy: 0.001)

        let nearTop = RemoteDesktopCanvasGeometry.normalizedPoint(location: CGPoint(x: 500, y: fit.minY - 10), in: fit, framebuffer: fb)
        XCTAssertEqual(try XCTUnwrap(nearTop).y, 0, accuracy: 0.001)
        XCTAssertNil(RemoteDesktopCanvasGeometry.normalizedPoint(location: CGPoint(x: 500, y: 10), in: fit, framebuffer: fb))

        var scroll = RemoteDesktopCanvasGeometry.ScrollAccumulator()
        XCTAssertNil(scroll.accumulate(dx: 10, dy: -15))
        let tick = scroll.accumulate(dx: 20, dy: -20)
        XCTAssertEqual(tick?.dx, 1)
        XCTAssertEqual(tick?.dy, -1)
    }
}
