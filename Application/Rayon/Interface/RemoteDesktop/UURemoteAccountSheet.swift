//
//  UURemoteAccountSheet.swift
//  Rayon
//
//  The Mac's UU Remote account modal sheet, and the Remote Desktop list
//  helpers shared by macOS and iOS.
//

import RayonDesign
import RayonModule
import SwiftUI

#if os(macOS)
    struct UURemoteAccountSheet: View {
        var onConnectDesktop: ((RDMachine.ID) -> Void)?
        var onOpenTerminal: ((RDMachine.ID) -> Void)?
        var close: (() -> Void)?
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            UURemoteAccountView(
                onConnectDesktop: onConnectDesktop ?? defaultConnectDesktop,
                onOpenTerminal: onOpenTerminal ?? defaultOpenTerminal
            )
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finish() }
                }
            }
            .editorSheet("UU Remote", width: 520, maxHeight: 520)
        }

        private func finish() {
            if let close { close() } else { dismiss() }
        }

        private var defaultConnectDesktop: (RDMachine.ID) -> Void {
            { machineID in
                finish()
                AppRouter.shared.openDesktop(machine: machineID)
            }
        }

        private var defaultOpenTerminal: (RDMachine.ID) -> Void {
            { machineID in
                finish()
                ServerTool.terminal.show(machineID)
            }
        }
    }
#endif

/// Shared filter & sort for Remote Desktop server lists on macOS and iOS.
extension RayonStore {
    func remoteDesktopServers(matching search: String) -> [RDMachine] {
        let sorted = machines
            .filter(\.hasRemoteDesktop)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard !search.isEmpty else { return sorted }
        return sorted.filter {
            $0.name.localizedStandardContains(search)
                || $0.remoteAddress.localizedStandardContains(search)
                || $0.uuDeviceAlias.localizedStandardContains(search)
        }
    }
}

/// The phase of an open remote desktop session as a status dot and label.
struct RemoteDesktopSessionPhaseLabel: View {
    @ObservedObject var session: RemoteDesktopSession

    var body: some View {
        HStack(spacing: RX.Space.s1) {
            StatusDot(session.phaseStatus, size: .small)
            Text(session.phaseTitle)
                .font(.rxHelp)
                .foregroundStyle(.rxInkSecondary)
        }
    }
}
