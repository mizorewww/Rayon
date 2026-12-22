//
//  UURemoteAccountSheet.swift
//  Rayon
//
//  Unified cross-platform UU Remote account modal sheet and shared Remote
//  Desktop list helpers across macOS and iOS.
//

import RayonDesign
import RayonModule
import SwiftUI

struct UURemoteAccountSheet: View {
    var onConnectDesktop: ((RDMachine.ID) -> Void)?
    var onOpenTerminal: ((RDMachine.ID) -> Void)?
    var close: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            UURemoteAccountView(
                onConnectDesktop: onConnectDesktop ?? defaultConnectDesktop,
                onOpenTerminal: onOpenTerminal ?? defaultOpenTerminal
            )
            #if os(macOS)
            .padding(.horizontal, RX.Space.s4)
            .padding(.vertical, RX.Space.s1)
            #else
            .padding(RX.Space.s4)
            #endif
        }
        #if os(macOS)
        // The scroll view ends at the sheet's edge, not at the cards', whose
        // shadows it would cut off.
        .padding(.horizontal, -RX.Space.s4)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { finish() }
            }
        }
        .modalSheet("UU Remote", width: 540, height: 460)
    }

    private func finish() {
        if let close { close() } else { dismiss() }
    }

    private var defaultConnectDesktop: (RDMachine.ID) -> Void {
        { machineID in
            finish()
            #if os(macOS)
                AppRouter.shared.openDesktop(machine: machineID)
            #else
                ServerActions.openDesktop(machineID)
            #endif
        }
    }

    private var defaultOpenTerminal: (RDMachine.ID) -> Void {
        { machineID in
            finish()
            #if os(macOS)
                ServerTool.terminal.show(machineID)
            #else
                TerminalManager.shared.begin(for: machineID)
            #endif
        }
    }
}

/// Shared filter & sort for Remote Desktop server lists on macOS and iOS.
extension RayonStore {
    func remoteDesktopServers(matching search: String) -> [RDMachine] {
        let sorted = machines
            .filter(\.hasRemoteDesktop)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard !search.isEmpty else { return sorted }
        let key = search.lowercased()
        return sorted.filter {
            $0.name.lowercased().contains(key)
                || $0.remoteAddress.lowercased().contains(key)
                || $0.uuDeviceAlias.lowercased().contains(key)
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
