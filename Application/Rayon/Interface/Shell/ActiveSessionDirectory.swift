//
//  ActiveSessionDirectory.swift
//  Rayon
//
//  Shared lookup and teardown across open Terminal, SFTP, Editor, Monitor and
//  Remote Desktop sessions on macOS and iOS.
//

import MachineStatusView
import RayonModule
import SwiftUI

@MainActor
enum ActiveSessionDirectory {
    static func machineSummary(for id: RDMachine.ID) -> RayonStore.MachineSummary? {
        if let saved = RayonStore.shared.machineSummary(for: id) { return saved }
        return ephemeralMachine(for: id).map(RayonStore.MachineSummary.init)
    }

    /// Resolves a server from `RayonStore` or, for an unsaved/ephemeral session,
    /// from whichever active session owns `id`.
    static func machine(for id: RDMachine.ID) -> RDMachine? {
        if let saved = RayonStore.shared.machine(id) { return saved }
        return ephemeralMachine(for: id)
    }

    private static func ephemeralMachine(for id: RDMachine.ID) -> RDMachine? {
        if let terminal = TerminalManager.shared.sessionContexts.first(where: { $0.remoteType == .machine && $0.machine.id == id }) {
            return terminal.machine
        }
        if let transfer = FileTransferManager.shared.transfers.first(where: { $0.machine.id == id }) {
            return transfer.machine
        }
        if let editor = EditorCenter.shared.workspaces.first(where: { $0.context.machine.id == id }) {
            return editor.context.machine
        }
        if let monitor = MonitorCenter.shared.session(for: id) {
            return monitor.machine
        }
        if let desktop = RemoteDesktopManager.shared.session(for: id) {
            return desktop.machine
        }
        return nil
    }

    static func serverTitle(for id: RDMachine.ID) -> String {
        let name = machineSummary(for: id)?.name ?? ""
        return name.isEmpty ? String(localized: "Server") : name
    }

    static func hasSession(_ machine: RDMachine.ID, _ tool: ServerTool) -> Bool {
        switch tool {
        case .terminal:
            TerminalManager.shared.sessionContexts.contains { $0.remoteType == .machine && $0.machine.id == machine }
        case .files:
            FileTransferManager.shared.transfers.contains { $0.machine.id == machine }
        case .editor:
            EditorCenter.shared.workspaces.contains { $0.context.machine.id == machine }
        case .monitor:
            MonitorCenter.shared.session(for: machine) != nil
        case .desktop:
            RemoteDesktopManager.shared.session(for: machine) != nil
        }
    }

    /// Asks before everything open on a server closes: always when that loses
    /// what was typed in the editor.
    static func confirmClosing(everythingOn name: String, losingChanges: Bool, then close: @escaping @MainActor () -> Void) {
        Indicator.confirm(
            message: "Close everything open on \(name)?",
            informative: losingChanges ? "Unsaved changes in the editor will be lost." : nil,
            confirmTitle: losingChanges ? "Discard Changes and Close" : "Close All",
            destructive: true,
            skippable: !losingChanges
        ) { confirmed in
            if confirmed { MainActor.assumeIsolated { close() } }
        }
    }

    static func closeServerSessions(_ machine: RDMachine.ID) {
        for terminal in TerminalManager.shared.sessionContexts where terminal.remoteType == .machine && terminal.machine.id == machine {
            TerminalManager.shared.closeSession(withContextID: terminal.id)
        }
        for workspace in EditorCenter.shared.workspaces where workspace.context.machine.id == machine {
            EditorCenter.shared.end(workspace.id)
        }
        for context in FileTransferManager.shared.transfers where context.machine.id == machine {
            FileTransferManager.shared.end(for: context.id)
        }
        if let session = MonitorCenter.shared.session(for: machine) {
            MonitorCenter.shared.end(session.id)
        }
        if let session = RemoteDesktopManager.shared.session(for: machine) {
            RemoteDesktopManager.shared.end(session.id)
        }
    }
}
