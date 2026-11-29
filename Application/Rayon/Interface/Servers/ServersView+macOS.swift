//
//  ServersView+macOS.swift
//  Rayon
//
//  All servers in Finder-style List or Folder Icon view: collapsible folder
//  sections and drag-and-drop between folders, double-click to open folders or
//  terminals, multi-selection actions, search, redaction, Open Terminals… and
//  New Server.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    enum ServersDisplayMode: String {
        case list
        case icons
    }

    struct ServersView: View {
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @AppStorage("servers.displayMode") private var displayMode: ServersDisplayMode = .list

        @State private var searchText = ""
        @State private var selection = Set<RDMachine.ID>()
        @State private var sortOrder = [KeyPathComparator(\RDMachine.name, comparator: .localizedStandard)]
        @State private var openedFolderID: RDFolder.ID?

        var body: some View {
            PageScaffold(
                scrolls: false,
                search: $searchText,
                searchPrompt: "Search servers",
                primary: ToolbarAction("New Server", systemImage: "plus", primary: true) {
                    createServer()
                }
            ) {
                Picker("View", selection: $displayMode) {
                    Image(systemName: "list.bullet")
                        .accessibilityLabel("List")
                        .help("Show servers in a list")
                        .tag(ServersDisplayMode.list)
                    Image(systemName: "square.grid.2x2")
                        .accessibilityLabel("Folders")
                        .help("Show servers in folders")
                        .tag(ServersDisplayMode.icons)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Switch between list and folder views")
            } trailing: {
                FolderToolbarMenu(importSSHConfig: importSSHConfigFromToolbar)
                RedactionMenu()
                Button { AppRouter.shared.openTerminals() } label: {
                    Label("Open Terminals…", systemImage: "rectangle.stack.badge.plus")
                }
                .help("Pick several servers and open a terminal on each")
                .disabled(!store.hasMachines)
            } header: {
                VStack(alignment: .leading, spacing: RX.Space.s3) {
                    PageTitle("Servers")
                    if redaction != .none {
                        RedactionBanner()
                    }
                }
            } content: {
                ServersContent(
                    displayMode: displayMode,
                    searchText: searchText,
                    selection: $selection,
                    sortOrder: $sortOrder,
                    openedFolderID: $openedFolderID,
                    importSSHConfig: importSSHConfigFromToolbar
                )
            }
            .focusedSceneValue(\.deleteSelection, selection.isEmpty ? nil : { ServerActions.delete(Array(selection)) })
        }

        private func createServer() {
            if displayMode == .icons,
               let openedFolderID,
               let folder = store.folder(openedFolderID),
               !folder.isLinked
            {
                ServerActions.create(inFolder: folder.name)
            } else {
                ServerActions.create()
            }
        }

        private func importSSHConfigFromToolbar() {
            OpenSSHConfigFilePicker.importFromPanel(into: store)
        }
    }

    /// Isolates `store.machines` / `store.folders` observation inside the page
    /// content so server updates never rebuild `PageScaffold` or `NSToolbarView`.
    private struct ServersContent: View {
        let displayMode: ServersDisplayMode
        let searchText: String
        @Binding var selection: Set<RDMachine.ID>
        @Binding var sortOrder: [KeyPathComparator<RDMachine>]
        @Binding var openedFolderID: RDFolder.ID?
        let importSSHConfig: () -> Void

        private var store: RayonStore { .shared }
        private var groupCache: ServerGroupCache { .shared }
        @State private var collapsedFolderIDs = Set<String>()

        var body: some View {
            if !store.hasMachines, !store.hasFolders {
                ContentUnavailableView {
                    Label("No servers yet", systemImage: "server.rack")
                } actions: {
                    Button("New Server") { ServerActions.create() }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .rxCard()
                .contextMenu {
                    ServersBackgroundContextMenu(importSSHConfig: importSSHConfig)
                }
            } else {
                let groups = groupCache.groups(in: store, matching: searchText, sortedBy: sortOrder)
                switch displayMode {
                case .list:
                    ServersTable(
                        groups: groups,
                        hasFolders: store.hasFolders,
                        searchText: searchText,
                        identityUsernames: store.identityUsernames,
                        selection: $selection,
                        sortOrder: $sortOrder,
                        collapsedFolderIDs: $collapsedFolderIDs,
                        importSSHConfig: importSSHConfig
                    )
                    .overlay {
                        if !searchText.isEmpty, groups.isEmpty {
                            ContentUnavailableView.search(text: searchText)
                        }
                    }
                case .icons:
                    ServersFinderGridView(
                        groups: groups,
                        searchText: searchText,
                        sortOrder: sortOrder,
                        identityUsernames: store.identityUsernames,
                        selection: $selection,
                        openedFolderID: $openedFolderID,
                        importSSHConfig: importSSHConfig
                    )
                }
            }
        }
    }

    struct FolderCollapseControls {
        let canExpandAll: Bool
        let canCollapseAll: Bool
        let expandAll: () -> Void
        let collapseAll: () -> Void
    }

    /// Background right-click menu on empty space in List or Folder Icon view.
    struct ServersBackgroundContextMenu: View {
        var openedFolder: RDFolder? = nil
        let importSSHConfig: () -> Void
        var folderControls: FolderCollapseControls? = nil

        var body: some View {
            if let openedFolder, !openedFolder.isLinked {
                Button("New Server in \"\(openedFolder.name)\"…", systemImage: "plus") {
                    ServerActions.create(inFolder: openedFolder.name)
                }
            } else {
                Button("New Server…", systemImage: "plus") {
                    ServerActions.create()
                }
            }
            Button("New Folder…", systemImage: "folder.badge.plus") {
                FolderActions.newFolder()
            }
            Button("Import ~/.ssh/config…", systemImage: "square.and.arrow.down", action: importSSHConfig)
            if let folderControls {
                Divider()
                Button("Expand All Folders", systemImage: "arrow.up.left.and.arrow.down.right") {
                    withAnimation(.rxQuick) { folderControls.expandAll() }
                }
                .disabled(!folderControls.canExpandAll)
                Button("Collapse All Folders", systemImage: "arrow.down.right.and.arrow.up.left") {
                    withAnimation(.rxQuick) { folderControls.collapseAll() }
                }
                .disabled(!folderControls.canCollapseAll)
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
        let hasFolders: Bool
        let searchText: String
        let identityUsernames: [RDIdentity.ID: String]
        @Binding var selection: Set<RDMachine.ID>
        @Binding var sortOrder: [KeyPathComparator<RDMachine>]
        @Binding var collapsedFolderIDs: Set<String>
        let importSSHConfig: () -> Void
        @ObservedObject private var monitors = MonitorCenter.shared
        @AppSetting(AppSettings.serverRedaction) private var redaction
        /// Which columns are shown, their order and widths.
        @SceneStorage("ServersTableColumns.v3") private var columns = TableColumnCustomization<RDMachine>()

        var body: some View {
            let sessionsByMachine = Dictionary(
                monitors.sessions.map { ($0.machine.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let collapseControls: FolderCollapseControls? = hasFolders ? FolderCollapseControls(
                canExpandAll: !collapsedFolderIDs.isEmpty,
                canCollapseAll: groups.contains { !collapsedFolderIDs.contains($0.id) },
                expandAll: { collapsedFolderIDs.removeAll() },
                collapseAll: { collapsedFolderIDs = Set(groups.map(\.id)) }
            ) : nil

            Table(of: RDMachine.self, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
                TableColumn("Name", value: \.name, comparator: .localizedStandard) { machine in
                    VStack(alignment: .leading, spacing: 1) {
                        RedactableText(machine.name, redacted: redaction == .all)
                            .lineLimit(1)
                        if !machine.comment.isEmpty, redaction == .none {
                            Text(machine.comment)
                                .font(.rxHelp)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .width(min: 74, ideal: 90)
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
                .width(min: 82, ideal: 98)
                .customizationID("address")

                TableColumn("Identity") { machine in
                    Text(ServerIdentityDisplay.name(for: machine, in: identityUsernames))
                        .foregroundStyle(machine.associatedIdentity == nil ? .secondary : .primary)
                        .lineLimit(1)
                }
                .width(min: 48, ideal: 58, max: 120)
                .customizationID("identity")

                TableColumn("CPU") { machine in
                    MonitorSessionReader(session: sessionsByMachine[machine.id]) { state in
                        if let cpu = state.cpu {
                            Text("\(RXFormat.percent(cpu))%")
                                .monospacedDigit()
                                .lineLimit(1)
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                }
                .width(min: 36, ideal: 40, max: 52)
                .customizationID("cpu")

                TableColumn("Last used", value: \.lastConnection) { machine in
                    Text(RXFormat.relative(machine.lastConnection))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .width(min: 56, ideal: 66, max: 104)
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
                .width(min: 140, ideal: 146, max: 162)
                .customizationID("tools")
            } rows: {
                if !hasFolders, groups.count == 1, groups[0].name.isEmpty {
                    ForEach(groups[0].machines) { machine in
                        TableRow(machine)
                            .draggable(machine.id.uuidString)
                    }
                } else {
                    ForEach(groups) { group in
                        Section(isExpanded: expandedBinding(for: group.id)) {
                            ForEach(group.machines) { machine in
                                TableRow(machine)
                                    .draggable(machine.id.uuidString)
                            }
                        } header: {
                            FolderHeader(
                                name: group.name,
                                folder: group.folder,
                                machines: group.machines.map(\.id),
                                isExpanded: expandedBinding(for: group.id)
                            )
                        }
                    }
                }
            }
            .rxTableCard()
            .contextMenu(forSelectionType: RDMachine.ID.self) { chosen in
                if chosen.isEmpty {
                    ServersBackgroundContextMenu(
                        importSSHConfig: importSSHConfig,
                        folderControls: collapseControls
                    )
                } else {
                    ServerSelectionContextMenu(chosen: chosen)
                }
            } primaryAction: { chosen in
                for machine in chosen { ServerTool.terminal.show(machine) }
            }
        }

        private func expandedBinding(for groupID: String) -> Binding<Bool> {
            Binding(
                get: { !searchText.isEmpty || !collapsedFolderIDs.contains(groupID) },
                set: { expanded in
                    if expanded {
                        collapsedFolderIDs.remove(groupID)
                    } else {
                        collapsedFolderIDs.insert(groupID)
                    }
                }
            )
        }
    }

    enum ServerIdentityDisplay {
        static func name(for machine: RDMachine, in usernames: [RDIdentity.ID: String]) -> String {
            guard let uid = machine.associatedIdentity else {
                return machine.sshUsernameOverride.map { String(localized: "\($0) · Automatic") } ?? String(localized: "Automatic")
            }
            guard let username = usernames[uid], !username.isEmpty else {
                return String(localized: "Missing")
            }
            return machine.sshUsernameOverride ?? username
        }
    }

    /// Primary `Terminal` button plus compact bordered icon buttons for `Files`,
    /// `Monitor`, and `Desktop`, fitting every tool cleanly even at 940×600.
    struct ServerToolButtons: View {
        let machine: RDMachine

        var body: some View {
            HStack(spacing: 3) {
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
    struct UUDeviceStatus: View {
        let machine: RDMachine
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            let device = account.devices.first { $0.deviceID == machine.uuDeviceID }
            HStack(spacing: RX.Space.s2) {
                StatusDot(device.map { $0.isOnline ? .success : .off } ?? .off, size: .small)
                Text(device.map { $0.isOnline ? "UU Remote · Online" : "UU Remote · Offline" } ?? "UU Remote")
                    .foregroundStyle(device?.isOnline == true ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
    }

    /// Mounted only on UU Remote rows to disable tools when signed out or offline.
    struct UUDeviceReachable<Content: View>: View {
        let deviceID: String
        @ViewBuilder let content: Content
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            let device = account.devices.first { $0.deviceID == deviceID }
            content.disabled(!account.isLoggedIn || device?.isOnline == false)
        }
    }

#endif
