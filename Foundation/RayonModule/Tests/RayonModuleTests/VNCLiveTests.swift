//
//  VNCLiveTests.swift
//  RayonModuleTests
//
//  Against a real VNC server; skipped unless VNC_LIVE_PORT is set (host
//  VNC_LIVE_HOST, default 127.0.0.1; VNC_LIVE_PASSWORD if it asks for one).
//  VNC_LIVE_SNAPSHOT=<path.png> saves the latest decoded frame.
//  The SSH test also wants VNC_LIVE_SSH_PORT / _USER / _PASSWORD: an sshd
//  in the same container, forwarding to the VNC server's loopback port.
//

@testable import RayonModule
import Combine
import CoreGraphics
import CoreImage
import ImageIO
import XCTest

@MainActor
final class VNCLiveTests: XCTestCase {
    private func server() throws -> (host: String, port: UInt16, password: String) {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["VNC_LIVE_PORT"].flatMap(UInt16.init) else {
            throw XCTSkip("Set VNC_LIVE_PORT to run the live VNC tests")
        }
        return (environment["VNC_LIVE_HOST"] ?? "127.0.0.1", port, environment["VNC_LIVE_PASSWORD"] ?? "")
    }

    private func makeSession(
        host: String,
        port: UInt16,
        password: String,
        overSSH: Bool = false,
        sshPort: String = "22",
        sshUser: String = "",
        sshPassword: String = ""
    ) throws -> (session: RemoteDesktopSession, testStorage: TestStorage) {
        let test = try TestStorage()
        let store = test.store()
        // The connection looks the identity up off the main actor.
        store.publishesWorkerSnapshot = true
        var machine = RDMachine(remoteAddress: host, remotePort: sshPort, name: "live-vnc")
        machine.remoteDesktopProtocol = .vnc
        machine.vncPort = String(port)
        machine.vncPassword = password
        machine.vncShared = true
        machine.vncOverSSH = overSSH
        if overSSH {
            let identity = RDIdentity(username: sshUser, password: sshPassword)
            XCTAssertTrue(store.save(identity))
            machine.associatedIdentity = identity.id
        }
        XCTAssertTrue(store.save(machine))
        let session = RemoteDesktopSession(machine: machine, protocolType: .vnc, store: store)
        return (session, test)
    }

    func testConnectsAndDecodesFrames() async throws {
        let server = try server()
        let (session, testStorage) = try makeSession(host: server.host, port: server.port, password: server.password)
        defer {
            session.disconnect()
            _ = testStorage
        }

        let connected = expectation(description: "connected")
        let framed = expectation(description: "first frame")
        var frameCount = 0
        let token = NSObject()
        var cancellables: Set<AnyCancellable> = []

        session.$phase.sink { phase in
            if phase == .connected { connected.fulfill() }
        }.store(in: &cancellables)

        session.observeFrames(by: token, frame: { picture, _ in
            guard picture != nil else { return }
            frameCount += 1
            if frameCount == 1 { framed.fulfill() }
        }, cursor: { _ in })

        session.connect()
        await fulfillment(of: [connected, framed], timeout: 15)
        let picture = try XCTUnwrap(session.framePicture)
        XCTAssertGreaterThan(picture.surface.width, 0)

        let before = frameCount
        for step in 0 ..< 20 {
            let x = 0.1 + 0.8 * Double(step % 5) / 4
            let y = 0.1 + 0.8 * Double(step / 5) / 3
            session.pointerMoved(normalizedX: x, normalizedY: y)
            if step % 5 == 2 {
                session.pointerButton(.right, isDown: true, normalizedX: x, normalizedY: y)
                session.pointerButton(.right, isDown: false, normalizedX: x, normalizedY: y)
            }
            if step % 5 == 4 {
                session.sendKeys(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.escape))
                session.refresh()
            }
            try await Task.sleep(for: .milliseconds(200))
            if case let .failed(reason) = session.phase {
                return XCTFail("\(reason) after \(frameCount - before) more frames")
            }
        }
        XCTAssertGreaterThan(frameCount - before, 0, "updates stopped arriving")

        if let path = ProcessInfo.processInfo.environment["VNC_LIVE_SNAPSHOT"],
           let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)
        {
            let surface = try XCTUnwrap(session.framePicture).surface
            let image = try XCTUnwrap(CIContext().createCGImage(CIImage(ioSurface: surface), from: CGRect(x: 0, y: 0, width: surface.width, height: surface.height)))
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
    }

    func testRefusesNoAuthServerWhenPasswordIsSet() async throws {
        let server = try server()
        guard server.password.isEmpty else {
            throw XCTSkip("Needs a server without a password (VNC_LIVE_PASSWORD unset)")
        }
        let (session, testStorage) = try makeSession(host: server.host, port: server.port, password: "configured")
        defer {
            session.disconnect()
            _ = testStorage
        }

        let ended = expectation(description: "failed")
        var failure: String?
        var cancellables: Set<AnyCancellable> = []
        session.$phase.sink { phase in
            if case let .failed(reason) = phase {
                failure = reason
                ended.fulfill()
            }
        }.store(in: &cancellables)

        session.connect()
        await fulfillment(of: [ended], timeout: 15)
        XCTAssertTrue(failure?.contains("without authentication") == true, failure ?? "no failure")
    }

    func testConnectsOverSSHDirectTCPIP() async throws {
        let server = try server()
        let environment = ProcessInfo.processInfo.environment
        guard let sshPort = environment["VNC_LIVE_SSH_PORT"],
              let user = environment["VNC_LIVE_SSH_USER"],
              let sshPassword = environment["VNC_LIVE_SSH_PASSWORD"]
        else {
            throw XCTSkip("Set VNC_LIVE_SSH_PORT, _USER and _PASSWORD to run the VNC-over-SSH test")
        }

        let (session, testStorage) = try makeSession(
            host: server.host,
            port: 5900,
            password: server.password,
            overSSH: true,
            sshPort: sshPort,
            sshUser: user,
            sshPassword: sshPassword
        )
        // The container's host key is a new one each time.
        let prompt = HostKeyTrust.prompt
        HostKeyTrust.prompt = { _ in .trusted }
        defer {
            session.disconnect()
            HostKeyTrust.prompt = prompt
            KnownHosts.shared.forget(host: server.host, port: Int(sshPort) ?? 22)
            _ = testStorage
        }

        let connected = expectation(description: "connected")
        let framed = expectation(description: "first frame")
        var frameCount = 0
        let token = NSObject()
        var cancellables: Set<AnyCancellable> = []

        session.$phase.sink { phase in
            if phase == .connected { connected.fulfill() }
        }.store(in: &cancellables)

        session.observeFrames(by: token, frame: { picture, _ in
            guard picture != nil else { return }
            frameCount += 1
            if frameCount == 1 { framed.fulfill() }
        }, cursor: { _ in })

        session.connect()
        await fulfillment(of: [connected, framed], timeout: 15)
        let surface = try XCTUnwrap(session.framePicture).surface
        XCTAssertGreaterThan(surface.width * surface.height * 4, 2 * 1024 * 1024, "use a desktop of at least 1024x512")

        let before = frameCount
        for _ in 0 ..< 5 {
            session.refresh()
            try await Task.sleep(for: .milliseconds(500))
        }
        try await Task.sleep(for: .seconds(2))
        if case let .failed(reason) = session.phase {
            XCTFail(reason)
        }
        XCTAssertGreaterThanOrEqual(frameCount - before, 1, "full frames stopped arriving")
    }

    func testWrongPasswordIsRejected() async throws {
        let server = try server()
        guard !server.password.isEmpty else {
            throw XCTSkip("Needs a server with a password (VNC_LIVE_PASSWORD)")
        }
        let (session, testStorage) = try makeSession(host: server.host, port: server.port, password: server.password + "x")
        defer {
            session.disconnect()
            _ = testStorage
        }

        let ended = expectation(description: "failed")
        var failure: String?
        var cancellables: Set<AnyCancellable> = []
        session.$phase.sink { phase in
            if case let .failed(reason) = phase {
                failure = reason
                ended.fulfill()
            }
        }.store(in: &cancellables)

        session.connect()
        await fulfillment(of: [ended], timeout: 15)
        XCTAssertNotNil(failure)
    }
}
