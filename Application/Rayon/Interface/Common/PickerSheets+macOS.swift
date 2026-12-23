//
//  PickerSheets+macOS.swift
//  Rayon
//
//  The terminal or server a split joins on macOS.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    /// What joins the split in front, from "Split with Server…": a terminal
    /// already open, on any server, or a new one to a saved server or the
    /// local shell.
    struct SplitWithServerSheet: View {
        enum Choice: Hashable {
            case tab(TerminalContext.ID)
            case server(RDMachine.ID)
            case local
        }

        let current: TerminalContext
        /// nil when cancelled.
        let onComplete: (Choice?) -> Void

        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var uuAccount = UURemoteAccount.shared
        @State private var selection: Choice?
        @State private var searchText = ""

        private var openTabs: [TerminalContext] {
            let all = terminals.splitCandidates(for: current)
            guard !searchText.isEmpty else { return all }
            let key = searchText.lowercased()
            return all.filter {
                $0.displayName.lowercased().contains(key) || $0.tabTitle.lowercased().contains(key)
            }
        }

        private var machines: [RDMachine] {
            let all = store.machines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard !searchText.isEmpty else { return all }
            return all.filter { $0.isQualifiedForSearch(text: searchText) }
        }

        private var showsLocal: Bool {
            searchText.isEmpty || String(localized: "Local Terminal").localizedCaseInsensitiveContains(searchText)
        }

        private var isEmpty: Bool { openTabs.isEmpty && machines.isEmpty && !showsLocal }

        var body: some View {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                TextField("Search terminals and servers", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                List(selection: $selection) {
                    if !openTabs.isEmpty {
                        Section(LocalizedStringResource("Open Terminals (section)", defaultValue: "Open Terminals", comment: "Header over the terminal tabs already open")) {
                            ForEach(openTabs) { tab in
                                rowLabel(
                                    title: tab.tabTitle,
                                    detail: tab.displayName,
                                    redactDetail: tab.hostName(shownBy: redaction) == nil,
                                    systemImage: tab.closed ? "bolt.slash" : "terminal"
                                )
                                .tag(Choice.tab(tab.id))
                            }
                        }
                    }
                    if !machines.isEmpty || showsLocal {
                        Section("New Terminal") {
                            ForEach(machines) { machine in
                                serverRow(machine)
                            }
                            if showsLocal {
                                rowLabel(
                                    title: String(localized: "Local Terminal"),
                                    detail: ProcessInfo.processInfo.localHostName,
                                    systemImage: "laptopcomputer"
                                )
                                .tag(Choice.local)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .overlay {
                    if isEmpty { ContentUnavailableView.search(text: searchText) }
                }
                .contextMenu(forSelectionType: Choice.self) { _ in
                } primaryAction: { chosen in
                    if let first = chosen.first { onComplete(first) }
                }
                .rxCardChrome(radius: RX.Radius.lg)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onComplete(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Split") { onComplete(selection) }
                        .disabled(selection == nil)
                }
            }
            .modalSheet(
                "Split with Server",
                subtitle: String(localized: "Show another terminal beside this one, from any server. Three panes or more are laid out as a grid."),
                width: 520,
                height: 440
            )
        }

        @ViewBuilder
        private func serverRow(_ machine: RDMachine) -> some View {
            let online: Bool? = machine.isUURemoteDevice
                ? uuAccount.devices.first { $0.deviceID == machine.uuDeviceID }?.isOnline ?? false
                : nil
            let detail = online.map { $0 ? String(localized: "UU Remote · Online") : String(localized: "UU Remote · Offline") }
                ?? machine.addressLabel
            let label = rowLabel(
                title: machine.name,
                detail: detail,
                redactTitle: redaction == .all,
                redactDetail: online == nil && redaction != .none,
                systemImage: machine.isUURemoteDevice ? "display" : "server.rack"
            )
            if online == false {
                label
                    .opacity(0.5)
                    .selectionDisabled()
            } else {
                label
                    .tag(Choice.server(machine.id))
            }
        }

        private func rowLabel(
            title: String,
            detail: String,
            redactTitle: Bool = false,
            redactDetail: Bool = false,
            systemImage: String
        ) -> some View {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    RedactableText(title, redacted: redactTitle)
                        .font(.rxBody)
                    if !detail.isEmpty {
                        RedactableText(detail, redacted: redactDetail)
                            .font(.rxCaption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } icon: {
                // Without a color of its own, the list takes a shade of the accent.
                Image(systemName: systemImage)
                    .foregroundStyle(Color.secondary)
            }
        }
    }

#endif
