//
//  UURemoteFolderSyncTests.swift
//  RayonModuleTests
//

@testable import RayonModule
import XCTest

final class UURemoteFolderSyncTests: XCTestCase {
    private func device(_ id: String, _ alias: String, platform: Int = 4) -> UUDeviceInfo {
        var device = UUDeviceInfo()
        device.deviceID = id
        device.alias = alias
        device.platform = platform
        device.status = "CONNECTED"
        return device
    }

    private let folder = UUID()

    /// Applies the changes the way the store does.
    private func apply(_ devices: [UUDeviceInfo], ownDeviceID: String = "", hidden: Set<String> = [], to machines: inout [RDMachine]) {
        let changes = UURemoteFolderSync.changes(devices: devices, folder: folder, ownDeviceID: ownDeviceID, hidden: hidden, machines: machines)
        for machine in changes.save {
            if let index = machines.firstIndex(where: { $0.id == machine.id }) {
                machines[index] = machine
            } else {
                machines.append(machine)
            }
        }
        machines.removeAll { changes.delete.contains($0.id) }
    }

    func testDesktopDevicesBecomeServersInTheFolder() {
        var machines: [RDMachine] = []
        apply([device("d1", "Mac"), device("p1", "Phone", platform: 2)], to: &machines)
        XCTAssertEqual(machines.map(\.name), ["Mac"])
        XCTAssertEqual(machines.first?.folderId, folder)
        XCTAssertEqual(machines.first?.remoteDesktopProtocol, .uuRemote)
    }

    func testRenamedDevicesRenameUntouchedServersOnly() {
        var machines: [RDMachine] = []
        apply([device("d1", "Mac"), device("d2", "PC")], to: &machines)
        let index = machines.firstIndex { $0.uuDeviceID == "d2" }!
        machines[index].name = "Gaming rig"
        apply([device("d1", "Mac mini"), device("d2", "PC 2")], to: &machines)
        XCTAssertEqual(Set(machines.map(\.name)), ["Mac mini", "Gaming rig"])
    }

    func testDevicesLeavingTheAccountLeaveTheFolder() {
        var machines: [RDMachine] = []
        apply([device("d1", "Mac"), device("d2", "PC")], to: &machines)
        // One moved out by the user stays wherever it is.
        let index = machines.firstIndex { $0.uuDeviceID == "d2" }!
        machines[index].folderId = UUID()
        apply([], to: &machines)
        XCTAssertEqual(machines.map(\.uuDeviceID), ["d2"])
    }

    func testRayonItselfIsNotAServer() {
        var machines: [RDMachine] = []
        apply([device("me", "Rayon", platform: 1), device("d1", "Mac")], ownDeviceID: "me", to: &machines)
        XCTAssertEqual(machines.map(\.uuDeviceID), ["d1"])
    }

    /// Rayon's sign-in on another device, renamed so its name no longer
    /// says Rayon, is known by its id.
    func testRayonsOtherSignInsAreNotServersWhateverTheirName() {
        var machines: [RDMachine] = []
        apply([device("other", "Office PC", platform: 1), device("d1", "Mac")], hidden: ["other"], to: &machines)
        XCTAssertEqual(machines.map(\.uuDeviceID), ["d1"])
    }

    /// A device whose server the person deleted stays out of the folder,
    /// and a device hidden after it became a server leaves it.
    func testADeletedDevicesServerDoesNotComeBack() {
        var machines: [RDMachine] = []
        apply([device("d1", "Mac"), device("d2", "PC")], to: &machines)
        let deleted = Set(machines.filter { $0.uuDeviceID == "d2" }.map(\.id))
        let leaving = UURemoteFolderSync.devicesLeaving(deleted, of: machines)
        XCTAssertEqual(leaving, ["d2"])
        machines.removeAll { deleted.contains($0.id) }
        apply([device("d1", "Mac"), device("d2", "PC")], hidden: leaving, to: &machines)
        XCTAssertEqual(machines.map(\.uuDeviceID), ["d1"])
        apply([device("d1", "Mac"), device("d2", "PC")], hidden: ["d1", "d2"], to: &machines)
        XCTAssertEqual(machines, [])
    }

    /// Deleting one of two servers bound to a device keeps the device, and
    /// deleting an SSH server hides nothing.
    func testADeviceLeavesOnlyWithItsLastServer() {
        let managed = UURemoteFolderSync.makeMachine(for: device("d1", "Mac"), folder: folder)
        var own = UURemoteFolderSync.makeMachine(for: device("d1", "Mac"), folder: nil)
        own.id = UUID()
        let ssh = RDMachine(remoteAddress: "10.0.0.2", remotePort: "22", name: "box")
        XCTAssertEqual(UURemoteFolderSync.devicesLeaving([managed.id], of: [managed, own, ssh]), [])
        XCTAssertEqual(UURemoteFolderSync.devicesLeaving([managed.id, own.id], of: [managed, own, ssh]), ["d1"])
        XCTAssertEqual(UURemoteFolderSync.devicesLeaving([ssh.id], of: [managed, own, ssh]), [])
    }

    func testOnlyUUServersAreUUDevices() {
        var ssh = RDMachine(remoteAddress: "10.0.0.2", remotePort: "22", name: "box")
        ssh.remoteDesktopProtocol = .uuRemote
        ssh.uuDeviceID = "d1"
        XCTAssertFalse(ssh.isUURemoteDevice)
        XCTAssertTrue(UURemoteFolderSync.makeMachine(for: device("d1", "Mac"), folder: folder).isUURemoteDevice)
    }

    /// A sign-in of Rayon is no computer: it never becomes a server.
    func testRayonSignInsAreNotDesktops() {
        var signIn = device("c1", "Rayon", platform: 1)
        signIn.versionName = UUConstants.versionName
        var pc = device("d1", "Rayon-lab-pc", platform: 1)
        pc.versionName = "4.44.0.3919"
        var machines: [RDMachine] = []
        apply([signIn, pc], to: &machines)
        XCTAssertEqual(machines.map(\.uuDeviceID), ["d1"])
    }

    func testEveryDeviceGivesADevicesServerTheSameID() {
        var mac: [RDMachine] = [], pad: [RDMachine] = []
        apply([device("d1", "Mac")], to: &mac)
        apply([device("d1", "Mac")], to: &pad)
        XCTAssertEqual(mac.map(\.id), pad.map(\.id))
        XCTAssertEqual(mac.first?.id, UURemoteFolderSync.machineID(for: "d1"))
    }

    /// Every device signed in to the account makes the same folder, taking
    /// over the servers of an unlinked "UU Remote" folder.
    @MainActor
    func testTheAccountsFolderIsTheSameOnEveryDevice() throws {
        let test = try TestStorage()
        let store = test.store()
        let old = store.createFolder(named: "UU Remote")
        let server = RDMachine(remoteAddress: "a", remotePort: "22", name: "a", folderId: old.id)
        store.save(server)

        let folder = UURemoteFolderSync.makeFolder(userID: "42", store: store)
        XCTAssertEqual(folder.id, RDFolder.id(uuUserID: "42"))
        XCTAssertEqual(folder.source, .uuRemote(userID: "42"))
        XCTAssertEqual(store.folders.map(\.id), [folder.id])
        XCTAssertEqual(store.machine(server.id)?.folderId, folder.id)

        let other = try TestStorage()
        XCTAssertEqual(UURemoteFolderSync.makeFolder(userID: "42", store: other.store()).id, folder.id)
    }

    func testAdapterTargetsStreamSettingsAndBridgeURLs() {
        var machine = RDMachine(remoteAddress: "address-id", name: "pc")
        XCTAssertEqual(machine.uuTarget, UURemoteTarget(deviceID: "address-id"))
        machine.uuDeviceID = "device-id"
        machine.uuAssistID = "share"
        machine.uuAssistCode = "1234"
        XCTAssertEqual(machine.uuTarget, UURemoteTarget(deviceID: "device-id", assistID: "share", assistCode: "1234"))

        let settings = RemoteDesktopStreamSettings(fps: 120, quality: 3, trueColor: true)
        XCTAssertEqual(RemoteDesktopStreamSettings(UUStreamSettings(settings)), settings)

        let authURL = UULocalBridge.authorizeURL(callback: "rayon://uuremote-authorize", nonce: "abc")
        XCTAssertEqual(authURL?.scheme, "uuremote")
        XCTAssertEqual(UULocalBridge.controlURL(anonymousDeviceID: "anon", windowType: 1)?.host, "external")
    }
}
