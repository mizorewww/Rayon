//
//  MonitorCenterTests.swift
//  MachineStatusViewTests
//
//  When a running monitor must reconnect with a server's edited details.
//

import MachineStatus
@testable import MachineStatusView
import RayonModule
import XCTest

@MainActor
final class MonitorCenterTests: XCTestCase {
    private let machine = RDMachine(remoteAddress: "192.0.2.1", remotePort: "22", name: "web", associatedIdentity: UUID())
    private let identity = RDIdentity(username: "root", password: "secret")

    private func connectsDifferently(
        _ machine: RDMachine,
        _ identity: RDIdentity?,
        _ newMachine: RDMachine,
        _ newIdentity: RDIdentity?,
        auto: [RDIdentity] = [],
        newAuto: [RDIdentity] = [],
        jump: RDMachine? = nil,
        newJump: RDMachine? = nil
    ) -> Bool {
        let before = SSHConnectionPool.connectionKey(
            for: machine,
            identity: { $0.id == machine.id ? identity : nil },
            autoIdentities: { auto },
            jumpMachine: { _ in jump }
        )
        let after = SSHConnectionPool.connectionKey(
            for: newMachine,
            identity: { $0.id == newMachine.id ? newIdentity : nil },
            autoIdentities: { newAuto },
            jumpMachine: { _ in newJump }
        )
        return before != after
    }

    func testWhatIsWrittenBackOrOnlyShownKeepsTheSession() {
        var edited = machine
        edited.name = "web-01"
        edited.lastBanner = "SSH-2.0-OpenSSH_9.9"
        edited.lastConnection = Date()
        edited.folderId = UUID()
        edited.modified = Date().addingTimeInterval(60)
        edited.comment = "edge"
        edited.ghosttyTerminfoVersion = "1.2"
        edited.fileTransferLoginPath = "/srv"
        edited.remoteDesktopProtocol = .vnc
        edited.vncPort = "5901"
        edited.vncUsername = "viewer"
        edited.vncPassword = "vnc"
        edited.vncShared = false
        edited.vncOverSSH = true
        edited.uuDeviceAlias = "office"
        edited.uuDisplayID = 1
        edited.uuFPS = 30
        edited.uuQuality = 3
        edited.uuTrueColor = true
        edited.uuManaged = true
        var used = identity
        used.lastRecentUsed = Date()
        used.comment = "laptop"
        used.group = "ops"
        used.authenticAutomatically = false
        XCTAssertFalse(connectsDifferently(machine, identity, edited, used))
    }

    func testANewAddressPortUserOrIdentityReconnects() {
        for edit: (inout RDMachine) -> Void in [
            { $0.remoteAddress = "192.0.2.2" },
            { $0.remotePort = "2222" },
            { $0.sshUsername = "admin" },
            { $0.associatedIdentity = UUID() },
            { $0.transport = .cloudflareAccess },
            { $0.cloudflareServiceTokenID = "token" },
            { $0.cloudflareServiceTokenSecret = "secret" },
            { $0.proxyJumpMachineID = UUID() },
            { $0.uuDeviceID = "device" },
        ] {
            var edited = machine
            edit(&edited)
            XCTAssertTrue(connectsDifferently(machine, identity, edited, identity))
        }
        var rekeyed = identity
        rekeyed.password = "changed"
        XCTAssertTrue(connectsDifferently(machine, identity, machine, rekeyed))
        for edit: (inout RDIdentity) -> Void in [
            { $0.username = "admin" },
            { $0.privateKey = "key" },
            { $0.publicKey = "ssh-ed25519 AAAA" },
            { $0.useSSHAgent = true },
        ] {
            var edited = identity
            edit(&edited)
            XCTAssertTrue(connectsDifferently(machine, identity, machine, edited))
        }
        XCTAssertTrue(connectsDifferently(machine, identity, machine, nil))

        // Jump-host and automatic-identity edits rotate monitor connections too.
        var hopped = machine
        let jumpHost = RDMachine(remoteAddress: "bastion.example", remotePort: "22", name: "bastion")
        var editedJump = jumpHost
        editedJump.remotePort = "2222"
        hopped.transport = .proxyJump
        hopped.proxyJumpMachineID = jumpHost.id
        XCTAssertTrue(connectsDifferently(hopped, identity, hopped, identity, jump: jumpHost, newJump: editedJump))

        var autoMachine = machine
        autoMachine.associatedIdentity = nil
        var rekeyedAuto = identity
        rekeyedAuto.password = "rotated"
        XCTAssertTrue(connectsDifferently(autoMachine, nil, autoMachine, nil, auto: [identity], newAuto: [rekeyedAuto]))
    }
}

final class MonitorEmptyRoundTests: XCTestCase {
    func testAServerThatNeverAnsweredIsUnavailableNotDead() {
        // Windows OpenSSH: connected, but /bin/sh never runs the script.
        XCTAssertFalse(MonitorSession.emptyRoundIsDeadLink(hasReading: false, linkAnswers: true))
    }

    func testAnEmptyRoundAfterAReadingIsADeadLink() {
        XCTAssertTrue(MonitorSession.emptyRoundIsDeadLink(hasReading: true, linkAnswers: true))
    }

    func testAServerThatRunsNothingIsOutOfReach() {
        // Paused, or a link that has not noticed it dropped.
        XCTAssertTrue(MonitorSession.emptyRoundIsDeadLink(hasReading: false, linkAnswers: false))
    }

    func testATimedOutRoundIsRetriedNotWrittenOff() {
        // A hung NFS mount under `df` stalls the first script: the server
        // runs commands, but it must not be marked as lacking a POSIX shell.
        XCTAssertTrue(MonitorSession.emptyRoundIsDeadLink(hasReading: false, linkAnswers: true, timedOut: true))
        XCTAssertTrue(MonitorSession.emptyRoundIsDeadLink(hasReading: true, linkAnswers: true, timedOut: true))
    }

    func testHistorySamplesKeepMonotonicIDsPastCapacity() {
        var history = MonitorHistory()
        for step in 0 ..< 65 {
            var status = ServerStatus()
            status.network = .init(elements: [
                .init(device: "eth0", rxBytesPerSec: step * 100, txBytesPerSec: step * 50),
            ])
            history.record(status)
        }
        XCTAssertEqual(history.receive.count, MonitorHistory.capacity)
        XCTAssertEqual(history.receive.first?.id, 5)
        XCTAssertEqual(history.receive.last?.id, 64)
        XCTAssertEqual(history.transmit.last?.id, 64)
    }
}
