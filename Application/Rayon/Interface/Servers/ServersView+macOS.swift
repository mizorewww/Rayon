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

    @MainActor
    @Observable
    final class ServersPageModel {
        var searchText = ""
        var selection = Set<RDMachine.ID>()
        var sortOrder = [KeyPathComparator(\RDMachine.name, comparator: .localizedStandard)]
        var openedFolderID: RDFolder.ID?

        func createServer(displayMode: ServersDisplayMode, store: RayonStore = .shared) {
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

        func importSSHConfig(into store: RayonStore = .shared) {
            OpenSSHConfigFilePicker.importFromPanel(into: store)
        }
    }

    struct ServersLeadingToolbar: View {
        @AppStorage("servers.displayMode") private var displayMode: ServersDisplayMode = .list

        var body: some View {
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
            .toolbarOverflowMenu(String(localized: "View")) {
                [
                    NSMenuItem("List", isSelected: displayMode == .list) { displayMode = .list },
                    NSMenuItem("Folders", isSelected: displayMode == .icons) { displayMode = .icons },
                ]
            }
        }
    }

    struct ServersTrailingToolbar: View {
        @Bindable var model: ServersPageModel
        private var store: RayonStore { .shared }
        @AppStorage("servers.displayMode") private var displayMode: ServersDisplayMode = .list

        var body: some View {
            HStack(spacing: 6) {
                ToolbarSearchField(text: $model.searchText, prompt: "Search servers")
                FolderToolbarMenu(importSSHConfig: { model.importSSHConfig() })
                RedactionMenu()
                ToolbarAction(
                    "Open Terminals…",
                    systemImage: "rectangle.stack.badge.plus",
                    isEnabled: store.hasMachines,
                    help: "Pick several servers and open a terminal on each"
                ) {
                    AppRouter.shared.openTerminals()
                }
                ToolbarAction("New Server", systemImage: "plus", primary: true) {
                    model.createServer(displayMode: displayMode)
                }
            }
        }
    }

    struct ServersRouteChrome: View {
        let model: ServersPageModel

        var body: some View {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .focusedSceneValue(\.deleteSelection, model.selection.isEmpty ? nil : { [selection = model.selection] in
                    ServerActions.delete(Array(selection))
                })
        }
    }

    struct ServersView: View {
        @Bindable var model: ServersPageModel
        @Binding var columns: TableColumnCustomization<RDMachine>
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @AppStorage("servers.displayMode") private var displayMode: ServersDisplayMode = .list

        var body: some View {
            PageCanvas(scrolls: false) {
                VStack(alignment: .leading, spacing: RX.Space.s3) {
                    PageTitle("Servers")
                    if redaction != .none {
                        RedactionBanner()
                    }
                }
            } content: {
                ServersContent(
                    displayMode: displayMode,
                    searchText: model.searchText,
                    selection: $model.selection,
                    sortOrder: $model.sortOrder,
                    openedFolderID: $model.openedFolderID,
                    columns: $columns,
                    importSSHConfig: { model.importSSHConfig() }
                )
            }
        }
    }

    /// Isolates `store.machines` / `store.folders` observation inside the page
    /// content and freezes subscriptions while hidden in `KeepAliveDeck`.
    private struct ServersContent: View {
        let displayMode: ServersDisplayMode
        let searchText: String
        @Binding var selection: Set<RDMachine.ID>
        @Binding var sortOrder: [KeyPathComparator<RDMachine>]
        @Binding var openedFolderID: RDFolder.ID?
        @Binding var columns: TableColumnCustomization<RDMachine>
        let importSSHConfig: () -> Void

        private var store: RayonStore { .shared }
        private var groupCache: ServerGroupCache { .shared }
        @Environment(\.isPageVisible) private var isPageVisible
        @State private var collapsedFolderIDs = Set<String>()
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()

        private struct Snapshot {
            let hasMachines: Bool
            let hasFolders: Bool
            let groups: [ServerGroup]
            let identityUsernames: [RDIdentity.ID: String]
        }

        var body: some View {
            let snapshot = snapshotBox.snapshot(isVisible: isPageVisible) {
                let hasMachines = store.hasMachines
                let hasFolders = store.hasFolders
                return Snapshot(
                    hasMachines: hasMachines,
                    hasFolders: hasFolders,
                    groups: (!hasMachines && !hasFolders) ? [] : groupCache.groups(in: store, matching: searchText, sortedBy: sortOrder),
                    identityUsernames: (!hasMachines && !hasFolders) ? [:] : store.identityUsernames
                )
            }

            if !snapshot.hasMachines, !snapshot.hasFolders {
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
                let groups = snapshot.groups
                switch displayMode {
                case .list:
                    ServersTable(
                        groups: groups,
                        hasFolders: snapshot.hasFolders,
                        searchText: searchText,
                        identityUsernames: snapshot.identityUsernames,
                        selection: $selection,
                        sortOrder: $sortOrder,
                        collapsedFolderIDs: $collapsedFolderIDs,
                        columns: $columns,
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
                        identityUsernames: snapshot.identityUsernames,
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
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.rxInk)
                    .frame(width: 30, height: 28)
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(height: 30)
            .modifier(ToolbarGroupChrome())
            .help("Make a folder, or fill one from a UU Remote account")
            .accessibilityLabel("New Folder")
            .toolbarOverflowMenu(String(localized: "New Folder"), systemImage: "folder.badge.plus") { [isLoggedIn = account.isLoggedIn] in
                [
                    NSMenuItem("New Folder…") { FolderActions.newFolder() },
                    NSMenuItem("Import ~/.ssh/config…", run: importSSHConfig),
                    NSMenuItem(isLoggedIn ? "UU Remote Account…" : "Link UU Remote Account…") { FolderActions.linkUURemote() },
                ]
            }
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
                Image(systemName: redaction == .none ? "eye" : "eye.slash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.rxInk)
                    .frame(width: 30, height: 28)
                    .accessibilityLabel("Privacy")
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(height: 30)
            .modifier(ToolbarGroupChrome())
            .help(redaction.tooltip)
            .accessibilityLabel("Privacy")
            .accessibilityValue(redaction.tooltip)
            .toolbarOverflowMenu(String(localized: "Privacy"), systemImage: redaction == .none ? "eye" : "eye.slash") {
                [
                    NSMenuItem("Show Everything", isSelected: redaction == .none) { redaction = .none },
                    NSMenuItem("Hide Addresses", isSelected: redaction == .sensitive) { redaction = .sensitive },
                    NSMenuItem("Hide Names and Addresses", isSelected: redaction == .all) { redaction = .all },
                ]
            }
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
        @Binding var columns: TableColumnCustomization<RDMachine>
        let importSSHConfig: () -> Void
        @ObservedObject private var monitors = MonitorCenter.shared
        @AppSetting(AppSettings.serverRedaction) private var redaction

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
                .width(min: 62, ideal: 78)
                .customizationID("name")

                TableColumn("Address", value: \.remoteAddress, comparator: .localizedStandard) { machine in
                    if machine.isUURemoteDevice {
                        UUDeviceStatus(machine: machine, hidesName: redaction == .all)
                    } else {
                        RedactableText(machine.displayAddress, redacted: redaction != .none)
                            .font(.rxCode)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .width(min: 72, ideal: 86)
                .customizationID("address")

                TableColumn("Identity") { machine in
                    let identity = ServerIdentityDisplay(machine, usernames: identityUsernames)
                    Text(identity.title)
                        .foregroundStyle(identity.isMissing ? AnyShapeStyle(Color.rxWarning) : AnyShapeStyle(machine.associatedIdentity == nil ? .secondary : .primary))
                        .lineLimit(1)
                }
                .width(min: 46, ideal: 56, max: 116)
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
                .width(min: 34, ideal: 38, max: 50)
                .customizationID("cpu")

                TableColumn("Last used", value: \.lastConnection) { machine in
                    Text(RXFormat.relative(machine.lastConnection))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .width(min: 48, ideal: 58, max: 98)
                .customizationID("lastUsed")

                TableColumn("Tools") { machine in
                    ServerToolButtons(machine: machine, keepsPlaces: true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: ServerToolButtons.width, ideal: ServerToolButtons.width, max: ServerToolButtons.width + 12)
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

    /// A UU Remote device's state in place of an address.
    struct UUDeviceStatus: View {
        let machine: RDMachine
        /// Leaves out the device's own name, which can differ from the server's.
        var hidesName = false

        var body: some View {
            UUDeviceReader(machine: machine) { device, _ in
                HStack(spacing: RX.Space.s2) {
                    StatusDot(device?.isOnline == true ? .success : .off, size: .small)
                    Text(target(device))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }

        private func target(_ device: UUDeviceInfo?) -> String {
            var machine = machine
            if hidesName { machine.uuDeviceAlias = "" }
            return machine.remoteDesktopTarget(uuDevice: device)
        }
    }
#endif
