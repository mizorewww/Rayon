//
//  ServerActions.swift
//  Rayon
//
//  What can be done to saved servers, the same on every platform; opening
//  their tools and their editor is in ServerActions+macOS / +iOS.
//

import MachineStatusView
import RayonModule
import SwiftUI

@MainActor
enum ServerActions {
    static func duplicate(_ machine: RDMachine.ID) {
        guard var copy = RayonStore.shared.machine(machine) else { return }
        copy.id = UUID()
        copy.name = nameOfCopy(copy.name, among: RayonStore.shared.machines.map(\.name))
        copy.lastConnection = Date(timeIntervalSince1970: 0)
        copy.lastBanner = ""
        RayonStore.shared.save(copy)
    }

    /// "web copy", and "web copy 2" and so on while that is taken.
    static func nameOfCopy(_ name: String, among taken: [String]) -> String {
        let first = String(localized: "\(name) copy")
        guard taken.contains(first) else { return first }
        return (2...).lazy.map { "\(first) \($0)" }.first { !taken.contains($0) } ?? first
    }

    /// Asks, then deletes the servers and ends their monitors.
    static func delete(_ machines: [RDMachine.ID], onDeleted: (() -> Void)? = nil) {
        let store = RayonStore.shared
        guard !machines.isEmpty else { return }
        let message: LocalizedStringResource = machines.count == 1
            ? (store.machine(machines[0]).map { "Delete \($0.nameInSentences)?" } ?? "Delete this server?")
            : "Delete \(machines.count) servers?"
        let hasUURemoteDevice = machines.contains { store.machine($0)?.isUURemoteDevice == true }
        let informative: LocalizedStringResource = switch (machines.count == 1, hasUURemoteDevice) {
        case (true, false): "Port forwards through it stop working."
        case (false, false): "Port forwards through them stop working."
        case (true, true): "Port forwards through it stop working. A UU Remote device stays on your UU Remote account, which Rayon cannot remove it from; Rayon stops listing it."
        case (false, true): "Port forwards through them stop working. A UU Remote device stays on your UU Remote account, which Rayon cannot remove it from; Rayon stops listing it."
        }
        Indicator.confirm(
            message: message,
            informative: informative,
            confirmTitle: "Delete",
            destructive: true
        ) { confirmed in
            guard confirmed else { return }
            UURemoteAccount.shared.forgetDevices(ofDeleting: machines)
            for machine in machines {
                if let session = MonitorCenter.shared.session(for: machine) {
                    MonitorCenter.shared.end(session.id)
                }
            }
            store.deleteMachines(machines)
            store.cleanRecentIfNeeded()
            onDeleted?()
        }
    }

    /// For a server whose keys were replaced: its next host key is saved.
    static func forgetHostKey(_ machine: RDMachine.ID) {
        guard let read = RayonStore.shared.machine(machine) else { return }
        Indicator.confirm(
            message: "Forget the host key of \(read.nameInSentences)?",
            informative: "The key the server presents on the next connection is saved as its key. Do this only when you know its keys were replaced.",
            confirmTitle: "Forget"
        ) { confirmed in
            guard confirmed else { return }
            read.forgetHostKey()
        }
    }

    /// The next terminal checks the server for Ghostty's terminfo again and
    /// installs it if it is missing (say, after ~/.terminfo was cleared).
    static func reinstallTerminfo(_ machine: RDMachine.ID) {
        RayonStore.shared.updateMachine(machine) { $0.forgetGhosttyTerminfo() }
    }

    static func copyAddress(_ machine: RDMachine.ID) {
        guard let read = RayonStore.shared.machine(machine) else { return }
        Pasteboard.copy("\(read.remoteAddress):\(read.remotePort)")
    }

    static func copyCommand(_ machine: RDMachine.ID) {
        guard let read = RayonStore.shared.machine(machine) else { return }
        Pasteboard.copy(read.getCommand { RayonStore.shared.machine($0) })
    }
}

/// Open a tool (Mac: also New Terminal, View Desktop Only, Show in Menu
/// Bar; iPhone and iPad: UU Remote in picture in picture); Edit, Move to
/// Folder, Duplicate; Copy Address (a UU device's id), Copy SSH Command,
/// Forget Host Key, Check Terminfo Again; Delete.
struct ServerContextMenu: View {
    let machine: RDMachine.ID
    /// False where the tools already sit beside the menu (a tile's ⋯ button).
    var includesTools = true

    @ViewBuilder var body: some View {
        if let read = RayonStore.shared.machine(machine) {
            Section {
                if includesTools {
                    ForEach(ServerTool.available(for: read)) { tool in
                        Button(tool.openTitle, systemImage: tool.systemImage) { tool.show(machine) }
                    }
                }
                #if os(macOS)
                    if includesTools, read.hasRemoteDesktop {
                        Button("View Desktop Only", systemImage: "eye") {
                            AppRouter.shared.openDesktop(machine: machine, viewOnly: true)
                        }
                    }
                    if let desktop = RemoteDesktopManager.shared.session(for: read) {
                        Button("Close Desktop", systemImage: "xmark") { RemoteDesktopManager.shared.end(desktop.id) }
                    }
                    Button("New Terminal", systemImage: "plus.rectangle") {
                        AppRouter.shared.openTerminal(machine: machine)
                    }
                    Button("Show in Menu Bar", systemImage: "menubar.rectangle") {
                        AppRouter.shared.showInMenuBar(machine: machine)
                    }
                #else
                    if read.remoteDesktopProtocol == .uuRemote, UULocalBridge.officialAppInstalled {
                        Button("UU Remote (PiP)", systemImage: "pip") {
                            UULocalBridge.openControlInOfficialApp(for: read)
                        }
                    }
                #endif
            }
            Section {
                Button("Edit…", systemImage: "pencil") { ServerActions.edit(machine) }
                MoveToFolderMenu(machines: [machine])
                Button("Duplicate", systemImage: "plus.square.on.square") { ServerActions.duplicate(machine) }
            }
            Section {
                if read.isUURemoteDevice {
                    // Its address is the device id; no ssh command reaches it.
                    Button("Copy Device ID", systemImage: "doc.on.doc") { Pasteboard.copy(read.uuDeviceID) }
                } else {
                    Button("Copy Address", systemImage: "doc.on.doc") { ServerActions.copyAddress(machine) }
                    Button("Copy SSH Command", systemImage: "chevron.left.forwardslash.chevron.right") {
                        ServerActions.copyCommand(machine)
                    }
                }
                Button("Forget Host Key…", systemImage: "key.slash") { ServerActions.forgetHostKey(machine) }
                if read.hasGhosttyTerminfo {
                    Button("Check Terminfo Again", systemImage: "arrow.triangle.2.circlepath") {
                        ServerActions.reinstallTerminfo(machine)
                    }
                    .help("On the next terminal, check that the server still has Ghostty's terminfo, and install it if not")
                }
            }
            Section {
                Button("Delete…", systemImage: "trash", role: .destructive) { ServerActions.delete([machine]) }
                    .destructiveIcon()
            }
        }
    }
}

/// Context menu for one or several selected servers in List or Icon view.
struct ServerSelectionContextMenu: View {
    let chosen: Set<RDMachine.ID>

    @ViewBuilder var body: some View {
        if chosen.count == 1, let machine = chosen.first {
            ServerContextMenu(machine: machine)
        } else if !chosen.isEmpty {
            let machines = RayonStore.shared.machines.map(\.id).filter(chosen.contains)
            Button("Open \(machines.count) Terminals", systemImage: ServerTool.terminal.systemImage) {
                ServerActions.openTerminals(machines)
            }
            Button("New Folder with Selection (\(machines.count) Items)…", systemImage: "folder.badge.plus") {
                FolderActions.newFolder(moving: machines)
            }
            MoveToFolderMenu(machines: machines)
            Section {
                Button("Delete \(machines.count) Servers…", systemImage: "trash", role: .destructive) {
                    ServerActions.delete(machines)
                }
                .destructiveIcon()
            }
        }
    }
}

extension ServerTool {
    /// The menu item that opens the tool.
    var openTitle: LocalizedStringResource {
        switch self {
        case .terminal: "Open Terminal"
        case .files: "Open Files"
        case .editor: "Open Editor"
        case .monitor: "Open Monitor"
        case .desktop: "Open Desktop"
        }
    }
}

extension RDMachine {
    /// host, or host:port when the port is not 22.
    var displayAddress: String {
        remotePort.isEmpty || remotePort == "22" ? remoteAddress : "\(remoteAddress):\(remotePort)"
    }
}
