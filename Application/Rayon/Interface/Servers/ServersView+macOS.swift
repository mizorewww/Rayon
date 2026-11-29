//
//  ServersView+macOS.swift
//  Rayon
//
//  All servers in a Table, a section per folder: sortable columns that can
//  be hidden, several selected at once for Open Terminals, Move to Folder
//  and Delete, a double click or Return for a terminal; search, redaction,
//  Open Terminals… and New Server.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct ServersView: View {
        @EnvironmentObject var store: RayonStore
        @AppSetting(AppSettings.serverRedaction) private var redaction

        @State private var searchText = ""
        @State private var selection = Set<RDMachine.ID>()
        @State private var sortOrder = [KeyPathComparator(\RDMachine.name, comparator: .localizedStandard)]
        @State private var groupCache = ServerGroupCache()

        var body: some View {
            PageScaffold(
                scrolls: false,
                search: $searchText,
                searchPrompt: "Search servers",
                primary: ToolbarAction("New Server", systemImage: "plus", primary: true) {
                    ServerActions.create()
                }
            ) {
            } trailing: {
                FolderToolbarMenu(importSSHConfig: importSSHConfigFromToolbar)
                RedactionMenu()
                Button { AppRouter.shared.openTerminals() } label: {
                    Label("Open Terminals…", systemImage: "rectangle.stack.badge.plus")
                }
                .help("Pick several servers and open a terminal on each")
                .disabled(store.machines.isEmpty)
            } header: {
                VStack(alignment: .leading, spacing: RX.Space.s3) {
                    PageTitle("Servers")
                    if redaction != .none {
                        RedactionBanner()
                    }
                }
            } content: {
                if store.machines.isEmpty, store.folders.isEmpty {
                    ContentUnavailableView {
                        Label("No servers yet", systemImage: "server.rack")
                    } actions: {
                        Button("New Server") { ServerActions.create() }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .rxCard()
                } else {
                    let groups = groupCache.groups(in: store, matching: searchText, sortedBy: sortOrder)
                    ServersTable(groups: groups, selection: $selection, sortOrder: $sortOrder)
                        .overlay {
                            if !searchText.isEmpty, groups.isEmpty {
                                ContentUnavailableView.search(text: searchText)
                            }
                        }
                }
            }
            .focusedSceneValue(\.deleteSelection, selection.isEmpty ? nil : { ServerActions.delete(Array(selection)) })
        }

        private func importSSHConfigFromToolbar() {
            let sshDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
            OpenPanel.present(
                message: "Choose an OpenSSH config file (e.g. ~/.ssh/config)",
                prompt: "Import",
                directory: sshDir,
                canChooseFiles: true,
                canChooseDirectories: false,
                allowsMultipleSelection: false,
                canCreateDirectories: false,
                showsHiddenFiles: true
            ) { urls in
                guard let url = urls.first else { return }
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    Indicator.error(String(localized: "Could not read \(url.lastPathComponent) as UTF-8 text."))
                    return
                }
                _ = store.importOpenSSHConfig(text, baseDirectory: url.deletingLastPathComponent())
            }
        }
    }

    private struct FolderToolbarMenu: View {
        let importSSHConfig: () -> Void
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            Menu {
                Button { FolderActions.newFolder() } label: {
                    Label("New Folder…", systemImage: "folder.badge.plus")
                }
                Button(action: importSSHConfig) {
                    Label("Import ~/.ssh/config…", systemImage: "square.and.arrow.down")
                }
                Button { FolderActions.linkUURemote() } label: {
                    Label(account.isLoggedIn ? "UU Remote Account…" : "Link UU Remote Account…", systemImage: "link")
                }
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .help("Make a folder, or fill one from a UU Remote account")
        }
    }

    /// None → Sensitive hides addresses → All hides names too.
    struct RedactionMenu: View {
        @EnvironmentObject var store: RayonStore
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            Menu {
                Picker("Privacy", selection: $redaction) {
                    Label("Show Everything", systemImage: "eye").tag(RDMachine.RedactedLevel.none)
                    Label("Hide Addresses", systemImage: "eye.slash").tag(RDMachine.RedactedLevel.sensitive)
                    Label("Hide Names and Addresses", systemImage: "eye.slash.fill").tag(RDMachine.RedactedLevel.all)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label {
                    Text("Privacy")
                } icon: {
                    Image(systemName: redaction == .none ? "eye" : "eye.slash")
                        .accessibilityLabel("Privacy")
                }
            }
            .help(redaction.tooltip)
            .accessibilityLabel("Privacy")
            .accessibilityValue(redaction.tooltip)
        }
    }

    /// States that details are hidden and offers the way back.
    struct RedactionBanner: View {
        @EnvironmentObject var store: RayonStore
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                Image(systemName: "eye.slash")
                    .foregroundStyle(.rxInkSecondary)
                Text(redaction == .all ? "Names and addresses hidden" : "Addresses hidden")
                    .font(.rxBody)
                    .foregroundStyle(.rxInkSecondary)
                Button("Show") { redaction = .none }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .frame(height: RX.controlHeight)
            .background(Capsule().fill(Color.rxPill))
        }
    }

    // MARK: - Table

    private struct ServersTable: View {
        let groups: [ServerGroup]
        @Binding var selection: Set<RDMachine.ID>
        @Binding var sortOrder: [KeyPathComparator<RDMachine>]
        @EnvironmentObject var store: RayonStore
        @ObservedObject private var monitors = MonitorCenter.shared
        @AppSetting(AppSettings.serverRedaction) private var redaction
        /// Which columns are shown, their order and widths.
        @SceneStorage("ServersTableColumns") private var columns = TableColumnCustomization<RDMachine>()

        var body: some View {
            let sessionsByMachine = Dictionary(
                monitors.sessions.map { ($0.machine.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            Table(of: RDMachine.self, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
                TableColumn("Name", value: \.name, comparator: .localizedStandard) { machine in
                    VStack(alignment: .leading, spacing: 1) {
                        RedactableText(machine.name, redacted: redaction == .all)
                            .lineLimit(1)
                        if !machine.comment.isEmpty, redaction == .none {
                            Text(machine.comment)
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkSecondary)
                                .lineLimit(1)
                        }
                    }
                }
                .width(min: 92, ideal: 135)
                .customizationID("name")

                TableColumn("Address", value: \.remoteAddress, comparator: .localizedStandard) { machine in
                    if machine.isUURemoteDevice {
                        UUDeviceStatus(machine: machine)
                    } else {
                        RedactableText(machine.displayAddress, redacted: redaction != .none)
                            .font(.rxCode)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .width(min: 92, ideal: 135)
                .customizationID("address")

                TableColumn("Identity") { machine in
                    Text(identityName(machine))
                        .foregroundStyle(machine.associatedIdentity == nil ? Color.rxInkSecondary : Color.rxInk)
                        .lineLimit(1)
                }
                .width(min: 62, ideal: 84, max: 140)
                .customizationID("identity")

                TableColumn("CPU") { machine in
                    MonitorSessionReader(session: sessionsByMachine[machine.id]) { state in
                        if let cpu = state.cpu {
                            Text("\(RXFormat.percent(cpu))%")
                                .monospacedDigit()
                                .lineLimit(1)
                        } else {
                            Text("—").foregroundStyle(.rxInkSecondary)
                        }
                    }
                }
                .width(min: 48, ideal: 58, max: 84)
                .customizationID("cpu")

                TableColumn("Last used", value: \.lastConnection) { machine in
                    Text(RXFormat.relative(machine.lastConnection))
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                }
                .width(min: 72, ideal: 94, max: 136)
                .customizationID("lastUsed")

                TableColumn("Tools") { machine in
                    Group {
                        if machine.isUURemoteDevice {
                            UUDeviceReachable(deviceID: machine.uuDeviceID) {
                                ServerToolButtons(machine: machine)
                            }
                        } else {
                            ServerToolButtons(machine: machine)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 168, ideal: 176)
                .customizationID("tools")
            } rows: {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.machines) { TableRow($0) }
                    } header: {
                        FolderHeader(name: group.name, count: group.machines.count)
                    }
                }
            }
            .rxTableCard()
            .contextMenu(forSelectionType: RDMachine.ID.self) { chosen in
                if chosen.count == 1, let machine = chosen.first {
                    ServerContextMenu(machine: machine)
                } else if !chosen.isEmpty {
                    let machines = store.machines.map(\.id).filter(chosen.contains)
                    Button("Open \(machines.count) Terminals", systemImage: ServerTool.terminal.systemImage) {
                        for machine in machines { AppRouter.shared.openTerminal(machine: machine) }
                    }
                    MoveToFolderMenu(machines: machines)
                    Section {
                        Button("Delete \(machines.count) Servers…", systemImage: "trash", role: .destructive) {
                            ServerActions.delete(machines)
                        }
                    }
                }
            } primaryAction: { chosen in
                for machine in chosen { ServerTool.terminal.show(machine) }
            }
        }

        private func identityName(_ machine: RDMachine) -> String {
            guard let uid = machine.associatedIdentity else {
                return machine.sshUsernameOverride.map { String(localized: "\($0) · Automatic") } ?? String(localized: "Automatic")
            }
            guard let identity = store.identity(uid), !identity.username.isEmpty else {
                return String(localized: "Missing")
            }
            return machine.sshLoginUsername(identity: identity)
        }
    }

    /// Primary `Terminal` button plus compact bordered icon buttons for `Files`,
    /// `Monitor`, and `Desktop`, fitting every tool cleanly even at 940×600.
    private struct ServerToolButtons: View {
        let machine: RDMachine

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                Button(ServerTool.terminal.title) { ServerTool.terminal.show(machine.id) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(ServerTool.terminal.help(for: machine))
                let others: [ServerTool] = machine.hasRemoteDesktop ? [.files, .monitor, .desktop] : [.files, .monitor]
                ForEach(others) { tool in
                    Button { tool.show(machine.id) } label: {
                        Label(tool.title, systemImage: tool.systemImage)
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(tool.help(for: machine))
                    .accessibilityLabel(tool.title)
                }
            }
            .fixedSize()
        }
    }

    /// Mounted only on UU Remote rows so SSH rows never subscribe to `UURemoteAccount`.
    private struct UUDeviceStatus: View {
        let machine: RDMachine
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            let device = account.devices.first { $0.deviceID == machine.uuDeviceID }
            HStack(spacing: RX.Space.s2) {
                StatusDot(device.map { $0.isOnline ? .success : .off } ?? .off, size: .small)
                Text(device.map { $0.isOnline ? "UU Remote · Online" : "UU Remote · Offline" } ?? "UU Remote")
                    .foregroundStyle(device?.isOnline == true ? Color.rxInk : Color.rxInkSecondary)
                    .lineLimit(1)
            }
        }
    }

    /// Mounted only on UU Remote rows to disable tools when signed out or offline.
    private struct UUDeviceReachable<Content: View>: View {
        let deviceID: String
        @ViewBuilder let content: Content
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            let device = account.devices.first { $0.deviceID == deviceID }
            content.disabled(!account.isLoggedIn || device?.isOnline == false)
        }
    }

#endif
