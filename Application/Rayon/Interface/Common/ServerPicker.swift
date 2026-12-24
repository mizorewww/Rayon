//
//  ServerPicker.swift
//  Rayon
//
//  Servers to act on (Open Terminals, Batch Startup, Run snippet, Deploy
//  Public Key): a Table on the Mac, a List on iPhone and iPad. An offline
//  UU Remote device cannot be picked.
//

import RayonDesign
import RayonModule
import SwiftUI

struct ServerPicker: View {
    let title: LocalizedStringResource
    var lead: LocalizedStringResource?
    let confirmTitle: LocalizedStringResource
    /// Hears the servers picked, in the store's order; nothing when cancelled.
    let onComplete: @MainActor ([RDMachine.ID]) -> Void

    @Environment(\.dismiss) private var dismiss
    private var store: RayonStore { .shared }
    #if os(macOS)
        @ObservedObject private var uuAccount = UURemoteAccount.shared
    #endif
    @AppSetting(AppSettings.serverRedaction) private var redaction
    @State private var selection = Set<RDMachine.ID>()
    @State private var searchText = ""
    @State private var sortOrder = [KeyPathComparator(\RDMachine.name, comparator: .localizedStandard)]

    private var machines: [RDMachine] {
        let matching = searchText.isEmpty ? store.machines : store.machines.filter {
            $0.isQualifiedForSearch(text: searchText) || (store.folder($0.folderId)?.name ?? "").localizedStandardContains(searchText)
        }
        return matching.sorted(using: sortOrder)
    }

    private var picked: [RDMachine.ID] {
        store.machines.filter { selection.contains($0.id) && isReachable($0) }.map(\.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RX.Space.s3) {
            #if os(macOS)
                TextField("Search servers", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                table
            #else
                list
            #endif
            HStack {
                Text("\(picked.count) selected")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(allSelected ? "Deselect All" : "Select All") {
                    let ids = machines.filter(isReachable).map(\.id)
                    if allSelected { selection.subtract(ids) } else { selection.formUnion(ids) }
                }
                .controlSize(.small)
                .disabled(!machines.contains(where: isReachable))
            }
            #if os(iOS)
                .padding(.horizontal, RX.Space.s4)
                .padding(.bottom, RX.Space.s2)
            #endif
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(confirmTitle) {
                    let result = picked
                    dismiss()
                    onComplete(result)
                }
                .disabled(picked.isEmpty)
            }
        }
        .modalSheet(title, subtitle: lead.map { String(localized: $0) }, width: 540, height: 420)
    }

    private var allSelected: Bool {
        let reachable = machines.filter(isReachable)
        return !reachable.isEmpty && reachable.allSatisfy { selection.contains($0.id) }
    }

    /// An offline UU Remote device can't be reached for anything picked here.
    private func isReachable(_ machine: RDMachine) -> Bool {
        uuOnline(machine) != false
    }

    /// Whether a UU Remote device is online; nil for any other server, and
    /// on iOS, which has no UU Remote.
    private func uuOnline(_ machine: RDMachine) -> Bool? {
        #if os(macOS)
            guard machine.isUURemoteDevice else { return nil }
            return uuAccount.devices.first { $0.deviceID == machine.uuDeviceID }?.isOnline ?? false
        #else
            nil
        #endif
    }

    @ViewBuilder private func address(_ machine: RDMachine) -> some View {
        #if os(macOS)
            if let online = uuOnline(machine) {
                ViewThatFits(in: .horizontal) {
                    Text(online ? "UU Remote · Online" : "UU Remote · Offline")
                    // Whether it can be reached counts most.
                    Text(online ? "Online" : "Offline")
                }
                .lineLimit(1)
                .foregroundStyle(.secondary)
            } else {
                serverAddress(machine)
            }
        #else
            serverAddress(machine)
        #endif
    }

    private func serverAddress(_ machine: RDMachine) -> some View {
        RedactableText(machine.displayAddress, redacted: redaction != .none)
            .font(.rxCode)
            .foregroundStyle(.secondary)
    }

    #if os(macOS)
        private var table: some View {
            Table(machines, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name, comparator: .localizedStandard) { machine in
                    RedactableText(machine.name, redacted: redaction == .all)
                        .opacity(isReachable(machine) ? 1 : 0.5)
                }
                TableColumn("Address", value: \.remoteAddress, comparator: .localizedStandard) { machine in
                    address(machine)
                        .skippedByTypeSelect()
                }
                TableColumn("Folder") { machine in
                    Text(store.folder(machine.folderId)?.name ?? String(localized: "Default"))
                        .foregroundStyle(.secondary)
                        .skippedByTypeSelect()
                }
            }
            .alternatingRowBackgrounds(.disabled)
            .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 1)
            )
            .overlay {
                if store.machines.isEmpty {
                    ContentUnavailableView("No servers yet", systemImage: "server.rack")
                } else if machines.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
    #else
        private var list: some View {
            List(machines, selection: $selection) { machine in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        RedactableText(machine.name, redacted: redaction == .all)
                            .foregroundStyle(.rxInk)
                        address(machine)
                            .font(.caption)
                    }
                    Spacer()
                    if let folder = store.folder(machine.folderId) {
                        RXTag("\(folder.name)")
                    }
                }
                .opacity(isReachable(machine) ? 1 : 0.5)
            }
            .environment(\.editMode, .constant(.active))
            .searchable(text: $searchText, prompt: "Search servers")
            .overlay {
                if store.machines.isEmpty {
                    ContentUnavailableView("No servers yet", systemImage: "server.rack")
                } else if machines.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
    #endif
}

extension ServerPicker {
    /// Asks for servers over the window in front; `onComplete` hears a
    /// selection, not a cancel.
    @MainActor
    static func present(
        title: LocalizedStringResource,
        lead: LocalizedStringResource? = nil,
        confirmTitle: LocalizedStringResource,
        onComplete: @escaping @MainActor ([RDMachine.ID]) -> Void
    ) {
        let picker = ServerPicker(title: title, lead: lead, confirmTitle: confirmTitle) { picked in
            if !picked.isEmpty { onComplete(picked) }
        }
        #if os(macOS)
            AppRouter.shared.present { _ in picker }
        #else
            RayonUtil.presentModalSheet(rootView: picker)
        #endif
    }
}
