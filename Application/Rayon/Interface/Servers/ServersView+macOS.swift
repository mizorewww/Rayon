//
//  ServersView+macOS.swift
//  Rayon
//
//  Everything that can be reached: this Mac, all servers, those with SSH or those with
//  a desktop, as a list or as folders. Collapsible folder sections and
//  drag-and-drop between folders, double-click to open, multi-selection
//  actions, search, redaction, Open Terminals… and New Server. The devices of
//  the UU Remote account are a folder, and the hosts nearby a group of their own.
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
        static let shared = ServersPageModel()

        var filter = ServersFilter.all
        /// What is no longer listed must not stay selected.
        var searchText = "" {
            didSet { if searchText != oldValue { selection.removeAll() } }
        }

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
        @AppStorage("servers.displayMode") private var displayMode: ServersDisplayMode = .list

        var body: some View {
            PageCanvas(scrolls: false) {
                PageTitle("Servers")
            } content: {
                VStack(alignment: .leading, spacing: RX.Space.s3) {
                    ServersViewBar(filter: $model.filter, displayMode: $displayMode)
                    ServersContent(model: model, displayMode: displayMode, columns: $columns)
                }
            }
        }
    }

    /// Which servers are listed, and how.
    private struct ServersViewBar: View {
        @Binding var filter: ServersFilter
        @Binding var displayMode: ServersDisplayMode
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            HStack(spacing: RX.Space.s3) {
                Picker("Show", selection: $filter) {
                    ForEach(ServersFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .rxSegmentedPicker()
                Spacer(minLength: 0)
                if redaction != .none {
                    RedactionBanner()
                }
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
                .rxSegmentedPicker()
            }
            .labelsHidden()
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: RX.controlHeight)
        }
    }

    /// Isolates `store.machines` / `store.folders` observation inside the page
    /// content and freezes subscriptions while hidden in `KeepAliveDeck`.
    private struct ServersContent: View {
        @Bindable var model: ServersPageModel
        let displayMode: ServersDisplayMode
        @Binding var columns: TableColumnCustomization<RDMachine>

        private var store: RayonStore { .shared }
        @ObservedObject private var nearby = VNCDiscovery.shared
        @Environment(\.isPageVisible) private var isPageVisible
        @State private var collapsedGroups = Set<String>()
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()

        private struct Snapshot {
            let machines: [RDMachine]
            let folders: [RDFolder]
            let groups: [ServerGroup]
            let identityUsernames: [RDIdentity.ID: String]
        }

        var body: some View {
            let filter = model.filter
            let searchText = model.searchText
            let snapshot = snapshotBox.snapshot(isVisible: isPageVisible) {
                Snapshot(
                    machines: store.machines,
                    folders: store.folders,
                    groups: ServerGroupCache.shared.groups(in: store, matching: searchText, sortedBy: model.sortOrder),
                    identityUsernames: store.identityUsernames
                )
            }
            let listing = ServersListing(
                filter: filter,
                searchText: searchText,
                groups: filter.apply(to: snapshot.groups),
                nearby: filter == .ssh ? [] : nearby.hosts
                    .map { NearbyServer(host: $0, among: snapshot.machines) }
                    .filter { $0.matches(search: searchText) },
                hasFolders: !snapshot.folders.isEmpty,
                hasAccountFolder: snapshot.folders.contains(where: \.isLinked),
                identityUsernames: snapshot.identityUsernames
            )
            let hasNone = !snapshot.machines.contains(where: filter.includes)

            VStack(spacing: RX.Space.s3) {
                if filter != .desktops, LocalHost.matches(search: searchText) { LocalHostRow() }
                if hasNone, searchText.isEmpty, filter != .all || snapshot.folders.isEmpty {
                    NoServersCard(filter: filter, isAlone: listing.isEmpty)
                        .contextMenu {
                            ServersBackgroundContextMenu(importSSHConfig: importSSHConfig)
                        }
                }
                if !listing.isEmpty || !searchText.isEmpty {
                    switch displayMode {
                    case .list:
                        ServersTable(
                            listing: listing,
                            selection: $model.selection,
                            sortOrder: $model.sortOrder,
                            collapsedGroups: $collapsedGroups,
                            columns: $columns,
                            importSSHConfig: importSSHConfig
                        )
                        // Nor does what is collapsed, or dropped on such a folder.
                        .onChange(of: listedIDs(in: listing)) { _, listed in
                            model.selection.formIntersection(listed)
                        }
                        .overlay {
                            if listing.isEmpty { ContentUnavailableView.search(text: searchText) }
                        }
                    case .icons:
                        ServersFinderGridView(
                            listing: listing,
                            sortOrder: model.sortOrder,
                            selection: $model.selection,
                            openedFolderID: $model.openedFolderID,
                            importSSHConfig: importSSHConfig
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // What is no longer listed must not stay selected.
            .onChange(of: displayMode) { model.selection.removeAll() }
            .onChange(of: filter) {
                model.selection.removeAll()
                if let opened = model.openedFolderID, !listing.groups.contains(where: { $0.folder?.id == opened }) {
                    model.openedFolderID = nil
                }
            }
            .onAppear { if looksAround { nearby.start() } }
            .onChange(of: looksAround) { _, looks in looks ? nearby.start() : nearby.stop() }
            .onDisappear { if looksAround { nearby.stop() } }
            .task(id: looksAround) {
                #if DEBUG
                    if PreviewSample.isActive { return }
                #endif
                if looksAround, UURemoteAccount.shared.isLoggedIn { try? await UURemoteAccount.shared.refreshDevices() }
            }
        }

        /// The servers whose rows the list has; a search opens every folder.
        private func listedIDs(in listing: ServersListing) -> Set<RDMachine.ID> {
            let open = listing.groups.filter { !listing.searchText.isEmpty || !collapsedGroups.contains($0.id) }
            return Set(open.flatMap { $0.machines.map(\.id) })
        }

        /// Hosts nearby and the state of the account's devices are kept current
        /// only while the page shows them.
        private var looksAround: Bool { isPageVisible && model.filter != .ssh }

        private func importSSHConfig() { model.importSSHConfig() }
    }

    /// What the page lists, the same for the list and for the folders.
    struct ServersListing {
        let filter: ServersFilter
        let searchText: String
        let groups: [ServerGroup]
        let nearby: [NearbyServer]
        let hasFolders: Bool
        let hasAccountFolder: Bool
        let identityUsernames: [RDIdentity.ID: String]

        /// An account that is signed in has its devices in a folder.
        var showsSignIn: Bool { filter != .ssh && !hasAccountFolder && searchText.isEmpty }

        /// Among all servers only when there is something to see; among the
        /// desktops it also says that it is looking, or found none.
        var showsNearby: Bool { !nearby.isEmpty || (filter == .desktops && searchText.isEmpty) }

        var isEmpty: Bool { groups.isEmpty && !showsSignIn && !showsNearby }
    }

    /// Fills the page when it has nothing else, else takes one row above the
    /// groups that are there.
    private struct NoServersCard: View {
        let filter: ServersFilter
        let isAlone: Bool

        var body: some View {
            if isAlone {
                ContentUnavailableView {
                    Label(title, systemImage: systemImage)
                } description: {
                    Text(advice)
                } actions: {
                    newServerButton
                }
                .rxEmptyPage()
            } else {
                HStack(spacing: RX.Space.s3) {
                    Image(systemName: systemImage)
                        .font(.system(size: 20))
                        .foregroundStyle(.rxInkSecondary)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.rxBodyStrong)
                            .foregroundStyle(.rxInk)
                        Text(advice)
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: RX.Space.s2)
                    newServerButton
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 60)
                .rxCardChrome(radius: RX.Radius.lg)
            }
        }

        private var newServerButton: some View {
            Button("New Server") { ServerActions.create() }
                .buttonStyle(.borderedProminent)
        }

        private var title: LocalizedStringResource {
            switch filter {
            case .all: "No servers yet"
            case .ssh: "No SSH servers"
            case .desktops: "No remote desktops"
            }
        }

        private var systemImage: String {
            switch filter {
            case .all: "server.rack"
            case .ssh: "terminal"
            case .desktops: "display"
            }
        }

        private var advice: LocalizedStringResource {
            filter == .desktops
                ? "Choose VNC or UU Remote under Remote Desktop when you edit a server."
                : "Saved servers keep their address, port and identity, and open a terminal, files or a monitor."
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
            // A borderless menu draws its label in the tint.
            .tint(.rxInk)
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
            // A borderless menu draws its label in the tint.
            .tint(.rxInk)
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
        private static let nearbyGroup = "nearby"

        let listing: ServersListing
        @Binding var selection: Set<RDMachine.ID>
        @Binding var sortOrder: [KeyPathComparator<RDMachine>]
        @Binding var collapsedGroups: Set<String>
        @Binding var columns: TableColumnCustomization<RDMachine>
        let importSSHConfig: () -> Void
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            let groups = listing.groups
            let primary = listing.filter.primaryTool
            let connected = terminals.connectedMachines
            let monitored = monitors.sessionsByMachine
            let nearby = Dictionary(uniqueKeysWithValues: listing.nearby.map { ($0.id, $0) })
            let collapseControls: FolderCollapseControls? = listing.hasFolders ? FolderCollapseControls(
                canExpandAll: !collapsedGroups.isEmpty,
                canCollapseAll: groups.contains { !collapsedGroups.contains($0.id) },
                expandAll: { collapsedGroups.removeAll() },
                collapseAll: { collapsedGroups = Set(groups.map(\.id)) }
            ) : nil

            Table(of: RDMachine.self, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
                TableColumn("Name", value: \.name, comparator: .localizedStandard) { machine in
                    ServerNameCell(
                        machine: machine,
                        note: nearby[machine.id]?.note(redacted: redaction == .all),
                        isConnected: connected.contains(machine.id),
                        redaction: redaction
                    )
                }
                .width(min: 62, ideal: 108)
                .customizationID("name")

                TableColumn("Address", value: \.remoteAddress, comparator: .localizedStandard) { machine in
                    ServerAddressCell(
                        machine: machine,
                        address: nearby[machine.id]?.address ?? machine.displayAddress,
                        showsDesktop: listing.filter == .desktops && nearby[machine.id] == nil,
                        redaction: redaction
                    )
                    .skippedByTypeSelect()
                }
                .width(min: 90, ideal: 138)
                .customizationID("address")

                TableColumn("Identity") { machine in
                    let identity = ServerIdentityDisplay(machine, usernames: listing.identityUsernames)
                    if nearby[machine.id] != nil {
                        Text("—").foregroundStyle(.secondary)
                    } else {
                        Text(identity.title)
                            .skippedByTypeSelect()
                            .foregroundStyle(identity.isMissing ? AnyShapeStyle(Color.rxWarning) : AnyShapeStyle(machine.associatedIdentity == nil ? .secondary : .primary))
                            .lineLimit(1)
                    }
                }
                .width(min: 46, ideal: 60, max: 116)
                .customizationID("identity")

                TableColumn("CPU") { machine in
                    MonitorSessionReader(session: monitored[machine.id]) { state in
                        if let cpu = state.cpu {
                            Text("\(RXFormat.percent(cpu))%")
                                .monospacedDigit()
                                .lineLimit(1)
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    .skippedByTypeSelect()
                }
                .width(min: 34, ideal: 34, max: 44)
                .customizationID("cpu")

                TableColumn("Last used", value: \.lastConnection) { machine in
                    Group {
                        if nearby[machine.id] == nil {
                            RXRelativeText(machine.lastConnection, unitsStyle: .abbreviated)
                        } else {
                            Text("—")
                        }
                    }
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .skippedByTypeSelect()
                }
                .width(min: 72, ideal: 80, max: 110)
                .customizationID("lastUsed")

                TableColumn("Tools") { machine in
                    Group {
                        if let nearby = nearby[machine.id] {
                            NearbyServerButton(server: nearby)
                        } else {
                            ServerToolButtons(machine: machine, primary: primary, keepsPlaces: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: ServerToolButtons.width, ideal: ServerToolButtons.width, max: ServerToolButtons.width + 12)
                .customizationID("tools")
            } rows: {
                if !listing.hasFolders, groups.count == 1, groups[0].name.isEmpty {
                    rows(of: groups[0])
                } else {
                    ForEach(groups) { group in
                        Section(isExpanded: expandedBinding(for: group.id)) {
                            rows(of: group)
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
                if listing.showsSignIn {
                    Section {
                        ForEach([RDMachine]()) { TableRow($0) }
                    } header: {
                        ServersGroupHeader(title: "UU Remote", systemImage: "link") {
                            Text("Sign in, and the account's devices appear here.")
                                .foregroundStyle(.rxInkSecondary)
                        } trailing: {
                            UUAccountButton()
                        }
                    }
                }
                if listing.showsNearby {
                    Section(isExpanded: expandedBinding(for: Self.nearbyGroup)) {
                        ForEach(listing.nearby) { server in
                            TableRow(server.row)
                                .selectionDisabled()
                        }
                    } header: {
                        ServersGroupHeader(title: "Nearby", systemImage: "dot.radiowaves.left.and.right") {
                            NearbyStatus()
                        } trailing: {
                            EmptyView()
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
                for machine in chosen { primary.show(machine) }
            }
        }

        private func rows(of group: ServerGroup) -> some TableRowContent<RDMachine> {
            ForEach(group.machines) { machine in
                TableRow(machine)
                    .draggable(machine.id.uuidString)
            }
        }

        private func expandedBinding(for groupID: String) -> Binding<Bool> {
            Binding(
                get: { !listing.searchText.isEmpty || !collapsedGroups.contains(groupID) },
                set: { expanded in
                    if expanded {
                        collapsedGroups.remove(groupID)
                    } else {
                        collapsedGroups.insert(groupID)
                    }
                }
            )
        }
    }

    private struct ServerNameCell: View {
        let machine: RDMachine
        /// Said in place of the comment.
        let note: String?
        let isConnected: Bool
        let redaction: RDMachine.RedactedLevel

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    RedactableText(machine.name, redacted: redaction == .all)
                    if isConnected {
                        StatusDot(.success, size: .small)
                            .help("A terminal is open")
                    }
                }
                if let detail = note ?? (redaction == .none && !machine.comment.isEmpty ? machine.comment : nil) {
                    Text(detail)
                        .font(.rxHelp)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            // Every row has room for two lines: a table that measures its
            // rows gives one the height of the row that was there before.
            .frame(minHeight: 31)
        }
    }

    private struct ServerAddressCell: View {
        let machine: RDMachine
        let address: String
        /// Where its desktop is, rather than its shell, and whether it is open.
        let showsDesktop: Bool
        let redaction: RDMachine.RedactedLevel

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                if machine.isUURemoteDevice {
                    UUDeviceStatus(machine: machine, hidesName: redaction == .all)
                } else {
                    RedactableText(showsDesktop ? machine.remoteDesktopTarget(uuDeviceOnline: nil) : address, redacted: redaction != .none)
                        .font(.rxCode)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if showsDesktop {
                    OpenDesktopPhase(machine: machine)
                }
            }
        }
    }

    private struct OpenDesktopPhase: View {
        let machine: RDMachine
        @ObservedObject private var desktops = RemoteDesktopManager.shared

        var body: some View {
            if let session = desktops.session(for: machine) {
                RemoteDesktopSessionPhaseLabel(session: session)
            }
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
                    ViewThatFits(in: .horizontal) {
                        Text(target(device))
                        // Whether it can be reached counts most.
                        if let device { Text(device.isOnline ? "Online" : "Offline") }
                    }
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
        }

        private func target(_ device: UUDeviceInfo?) -> String {
            var machine = machine
            if hidesName { machine.uuDeviceAlias = "" }
            return machine.remoteDesktopTarget(uuDeviceOnline: device?.isOnline)
        }
    }
#endif
