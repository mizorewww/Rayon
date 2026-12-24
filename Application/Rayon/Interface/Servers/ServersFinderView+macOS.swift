//
//  ServersFinderView+macOS.swift
//  Rayon
//
//  Finder-style folder and server icon browser on macOS: folder tiles at root
//  with double-click to enter, a breadcrumb path bar inside an open folder,
//  drag-and-drop onto folder tiles or "All Servers", multi-selection, and
//  context menus on folders, servers, and empty canvas space. The hosts
//  nearby come after the servers.
//

#if os(macOS)
    import AppKit
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct ServersFinderGridView: View {
        let listing: ServersListing
        let sortOrder: [KeyPathComparator<RDMachine>]
        @Binding var selection: Set<RDMachine.ID>
        @Binding var openedFolderID: RDFolder.ID?
        let importSSHConfig: () -> Void

        private var store: RayonStore { .shared }
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var selectedFolderID: RDFolder.ID?

        private var groups: [ServerGroup] { listing.groups }
        private var searchText: String { listing.searchText }

        private var openedFolder: RDFolder? {
            openedFolderID.flatMap { store.folder($0) }
        }

        var body: some View {
            let connectedIDs = terminals.connectedMachines
            let sessionsByMachine = monitors.sessionsByMachine

            VStack(alignment: .leading, spacing: RX.Space.s3) {
                if let folder = openedFolder {
                    let folderMachines = machines(in: folder)
                    FinderPathBar(
                        folder: folder,
                        machineIDs: folderMachines.map(\.id),
                        closeFolder: closeFolder
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))

                    folderStage(
                        folder: folder,
                        machines: folderMachines,
                        connectedIDs: connectedIDs,
                        sessionsByMachine: sessionsByMachine
                    )
                } else {
                    rootStage(
                        connectedIDs: connectedIDs,
                        sessionsByMachine: sessionsByMachine
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // A click takes the keyboard from the search field, as one in the
            // list does: ⌘⌫ is then for the cards.
            .simultaneousGesture(TapGesture().onEnded { NSApp.keyWindow?.makeFirstResponder(nil) })
            // A card dropped on a folder is out of sight.
            .onChange(of: openedFolder.map { machines(in: $0).map(\.id) } ?? rootVisibleServers.map(\.machine.id)) { _, shown in
                selection.formIntersection(shown)
            }
            .onChange(of: openedFolder == nil) { _, isMissing in
                if isMissing, openedFolderID != nil {
                    openedFolderID = nil
                    selection.removeAll()
                }
            }
        }

        // MARK: - Root Stage

        @ViewBuilder
        private func rootStage(
            connectedIDs: Set<RDMachine.ID>,
            sessionsByMachine: [RDMachine.ID: MonitorSession]
        ) -> some View {
            let folderItems = visibleFolders
            let serverItems = rootVisibleServers
            let orderedServerIDs = serverItems.map(\.machine.id)

            if !searchText.isEmpty, folderItems.isEmpty, serverItems.isEmpty, listing.nearby.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .rxEmptyPage()
                    .contextMenu {
                        ServersBackgroundContextMenu(importSSHConfig: importSSHConfig)
                    }
            } else {
                GeometryReader { proxy in
                    if proxy.size.width > 0 {
                        let columns = Self.columns(for: proxy.size.width)
                        let hasFolderTiles = !folderItems.isEmpty || listing.showsSignIn
                        ScrollView {
                            ZStack(alignment: .topLeading) {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture(perform: clearSelection)
                                    .contextMenu {
                                        ServersBackgroundContextMenu(importSSHConfig: importSSHConfig)
                                    }

                                VStack(alignment: .leading, spacing: RX.Space.s5) {
                                    if hasFolderTiles {
                                        VStack(alignment: .leading, spacing: RX.Space.s2) {
                                            SectionTitle("Folders")
                                            LazyVGrid(columns: columns, alignment: .leading, spacing: RX.Space.s3) {
                                                ForEach(folderItems, id: \.folder.id) { item in
                                                    FinderFolderTile(
                                                        folder: item.folder,
                                                        machines: item.machines,
                                                        isSelected: selectedFolderID == item.folder.id,
                                                        onSelect: {
                                                            selectedFolderID = item.folder.id
                                                            selection.removeAll()
                                                        },
                                                        onOpen: {
                                                            openFolder(item.folder.id)
                                                        }
                                                    )
                                                }
                                                if listing.showsSignIn {
                                                    UUSignInTile()
                                                }
                                            }
                                        }
                                    }

                                    if !serverItems.isEmpty {
                                        VStack(alignment: .leading, spacing: RX.Space.s2) {
                                            if hasFolderTiles || listing.showsNearby {
                                                SectionTitle(searchText.isEmpty ? "Default" : "Matching Servers")
                                            }
                                            serverGrid(
                                                columns: columns,
                                                items: serverItems,
                                                orderedIDs: orderedServerIDs,
                                                connectedIDs: connectedIDs,
                                                sessionsByMachine: sessionsByMachine
                                            )
                                        }
                                    }

                                    if listing.showsNearby {
                                        VStack(alignment: .leading, spacing: RX.Space.s2) {
                                            // The title ends with a space of its own.
                                            HStack(spacing: 0) {
                                                SectionTitle("Nearby")
                                                    .fixedSize()
                                                NearbyStatus()
                                                    .font(.rxHelp)
                                            }
                                            LazyVGrid(columns: columns, alignment: .leading, spacing: RX.Space.s3) {
                                                ForEach(listing.nearby) { server in
                                                    NearbyTile(server: server, redaction: redaction)
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(.bottom, RX.Space.s4)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                            .frame(minHeight: proxy.size.height, alignment: .topLeading)
                        }
                        .scrollContentBackground(.hidden)
                    }
                }
            }
        }

        // MARK: - Open Folder Stage

        @ViewBuilder
        private func folderStage(
            folder: RDFolder,
            machines: [RDMachine],
            connectedIDs: Set<RDMachine.ID>,
            sessionsByMachine: [RDMachine.ID: MonitorSession]
        ) -> some View {
            if machines.isEmpty {
                Group {
                    if !searchText.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                    } else {
                        EmptyFolderCard(folder: folder)
                    }
                }
                .rxEmptyPage()
                .contextMenu {
                    ServersBackgroundContextMenu(
                        openedFolder: folder,
                        importSSHConfig: importSSHConfig
                    )
                }
            } else {
                let items = machines.map { FinderServerItem(machine: $0, folderBadge: nil) }
                let orderedIDs = machines.map(\.id)
                GeometryReader { proxy in
                    if proxy.size.width > 0 {
                        ScrollView {
                            ZStack(alignment: .topLeading) {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture(perform: clearSelection)
                                    .contextMenu {
                                        ServersBackgroundContextMenu(
                                            openedFolder: folder,
                                            importSSHConfig: importSSHConfig
                                        )
                                    }

                                serverGrid(
                                    columns: Self.columns(for: proxy.size.width),
                                    items: items,
                                    orderedIDs: orderedIDs,
                                    connectedIDs: connectedIDs,
                                    sessionsByMachine: sessionsByMachine
                                )
                                .padding(.bottom, RX.Space.s4)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                            .frame(minHeight: proxy.size.height, alignment: .topLeading)
                        }
                        .scrollContentBackground(.hidden)
                    }
                }
            }
        }

        /// Folders, servers and hosts nearby share one grid.
        private static func columns(for width: CGFloat) -> [GridItem] {
            DeterministicGrid.columns(for: width, minimum: ServerCard.minimumWidth, spacing: RX.Space.s3)
        }

        private func serverGrid(
            columns: [GridItem],
            items: [FinderServerItem],
            orderedIDs: [RDMachine.ID],
            connectedIDs: Set<RDMachine.ID>,
            sessionsByMachine: [RDMachine.ID: MonitorSession]
        ) -> some View {
            LazyVGrid(
                columns: columns,
                alignment: .leading,
                spacing: RX.Space.s3
            ) {
                ForEach(items, id: \.machine.id) { item in
                    let machine = item.machine
                    FinderServerTile(
                        card: ServerCard(
                            machine: machine,
                            identity: ServerIdentityDisplay(machine, usernames: listing.identityUsernames),
                            redaction: redaction,
                            isConnected: connectedIDs.contains(machine.id),
                            monitorSession: sessionsByMachine[machine.id],
                            primary: listing.filter.primaryTool,
                            folder: item.folderBadge,
                            openFolder: openFolder
                        ),
                        isSelected: selection.contains(machine.id),
                        dragPayload: FolderActions.dragPayload(
                            for: machine.id,
                            in: selection,
                            ordered: orderedIDs
                        ),
                        selectionForMenu: selection.contains(machine.id) && selection.count > 1 ? selection : [machine.id],
                        onSelect: { toggle in
                            selectedFolderID = nil
                            if toggle {
                                if selection.contains(machine.id) {
                                    selection.remove(machine.id)
                                } else {
                                    selection.insert(machine.id)
                                }
                            } else {
                                selection = [machine.id]
                            }
                        }
                    )
                }
            }
        }

        // MARK: - Data

        private struct FinderFolderItem {
            let folder: RDFolder
            let machines: [RDMachine.ID]
        }

        private struct FinderServerItem {
            let machine: RDMachine
            let folderBadge: RDFolder?
        }

        private var visibleFolders: [FinderFolderItem] {
            if searchText.isEmpty {
                return groups.compactMap { group in
                    guard let folder = group.folder else { return nil }
                    return FinderFolderItem(folder: folder, machines: group.machines.map(\.id))
                }
            }
            var seen = Set<String>()
            var result: [FinderFolderItem] = []
            for folder in store.folders where seen.insert(folder.name).inserted {
                guard folder.name.localizedStandardContains(searchText) else { continue }
                let ids = store.machines.filter { store.folderName(of: $0) == folder.name && listing.filter.includes($0) }.map(\.id)
                // None of its servers are of the kind looked for.
                if ids.isEmpty, listing.filter != .all { continue }
                result.append(FinderFolderItem(folder: folder, machines: ids))
            }
            return result
        }

        private var rootVisibleServers: [FinderServerItem] {
            if searchText.isEmpty {
                let rootMachines = groups.first(where: \.name.isEmpty)?.machines ?? []
                return rootMachines.map { FinderServerItem(machine: $0, folderBadge: nil) }
            }
            return groups.flatMap { group in
                // The others of a folder found by its name are in its tile.
                group.machines.filter { $0.isQualifiedForSearch(text: searchText) }
                    .map { FinderServerItem(machine: $0, folderBadge: group.folder) }
            }
        }

        private func machines(in folder: RDFolder) -> [RDMachine] {
            if let group = groups.first(where: { $0.name == folder.name }) {
                return group.machines
            }
            guard searchText.isEmpty else { return [] }
            return store.machines
                .filter { store.folderName(of: $0) == folder.name && listing.filter.includes($0) }
                .sorted(using: sortOrder)
        }

        private func openFolder(_ id: RDFolder.ID) {
            withAnimation(.rxQuick) {
                openedFolderID = id
                selectedFolderID = nil
                selection.removeAll()
            }
        }

        private func closeFolder() {
            withAnimation(.rxQuick) {
                openedFolderID = nil
                selectedFolderID = nil
                selection.removeAll()
            }
        }

        private func clearSelection() {
            selectedFolderID = nil
            selection.removeAll()
        }
    }

    // MARK: - Path Bar

    private struct FinderPathBar: View {
        let folder: RDFolder
        let machineIDs: [RDMachine.ID]
        let closeFolder: () -> Void
        @State private var isDropTargeted = false

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                Button(action: closeFolder) {
                    HStack(spacing: 4) {
                        Image(systemName: "server.rack")
                            .font(.caption)
                            .accessibilityHidden(true)
                        Text("All Servers")
                            .font(.rxBody)
                    }
                    .foregroundStyle(isDropTargeted ? Color.rxAccent : Color.rxInkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: RX.Radius.sm, style: .continuous)
                            .fill(isDropTargeted ? Color.rxAccentFill : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: RX.Radius.sm, style: .continuous)
                            .strokeBorder(Color.rxAccent.opacity(isDropTargeted ? 0.85 : 0), lineWidth: 1.5)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Click to return, or drop servers here to move them to Default")
                .dropDestination(for: String.self) { items, _ in
                    FolderActions.moveDroppedServers(items, toFolderNamed: "")
                } isTargeted: { targeted in
                    isDropTargeted = targeted
                }

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.rxInkTertiary)
                    .accessibilityHidden(true)

                HStack(spacing: RX.Space.s2) {
                    Image(systemName: folder.isLinked ? "link" : "folder.fill")
                        .foregroundStyle(folder.isLinked ? Color.rxInkSecondary : .rxAccent)
                        .accessibilityHidden(true)
                    Text(verbatim: folder.name)
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    Text("\(machineIDs.count)")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.rxInkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.rxSurfaceSunken))
                    if case .uuRemote = folder.source {
                        UUFolderAccountBadge(folder: folder)
                            .font(.rxHelp)
                    }
                }
                .contextMenu {
                    FolderMenuItems(name: folder.name, folder: folder, machines: machineIDs)
                }

                Spacer(minLength: RX.Space.s2)

                if folder.isLinked {
                    UUAccountButton()
                } else {
                    Button {
                        ServerActions.create(inFolder: folder.name)
                    } label: {
                        Label("New Server", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("New Server in \"\(folder.name)\"…")
                }

                Menu {
                    FolderMenuItems(name: folder.name, folder: folder, machines: machineIDs)
                } label: {
                    Label("Folder Actions", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .moreMenu()
            }
            .padding(.horizontal, RX.Space.s3)
            .padding(.vertical, RX.Space.s2)
            .rxCardChrome(radius: RX.Radius.lg)
        }
    }

    private struct EmptyFolderCard: View {
        let folder: RDFolder
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            ContentUnavailableView {
                Label("Folder is empty", systemImage: folder.isLinked ? "link" : "folder")
            } description: {
                Text(folder.isLinked
                    ? "No desktop devices on the account."
                    : "Add a new server here, or move existing servers from their menu.")
            } actions: {
                if !folder.isLinked {
                    Button("New Server in \"\(folder.name)\"") {
                        ServerActions.create(inFolder: folder.name)
                    }
                    .buttonStyle(.borderedProminent)
                } else if account.isLoggedIn {
                    Button("Refresh Devices") {
                        Task { await FolderActions.refreshLinked() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    // MARK: - Finder Folder Tile

    private struct FinderFolderTile: View {
        let folder: RDFolder
        let machines: [RDMachine.ID]
        let isSelected: Bool
        let onSelect: () -> Void
        let onOpen: () -> Void

        @State private var hovered = false
        @State private var isDropTargeted = false

        private var acceptsDrop: Bool {
            FolderActions.canAcceptDrop(folder: folder)
        }

        private var countLabel: String {
            machines.isEmpty ? String(localized: "Empty") : String(localized: "\(machines.count) servers")
        }

        var body: some View {
            HStack(spacing: RX.Space.s3) {
                Image(systemName: folder.isLinked ? "link" : "folder.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(folder.isLinked ? Color.rxInkSecondary : .rxAccent)
                    .frame(width: 26)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: folder.name)
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text(countLabel)
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                            .lineLimit(1)
                        if case .uuRemote = folder.source {
                            Text(verbatim: "·")
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkTertiary)
                            UUFolderAccountBadge(folder: folder)
                                .font(.rxHelp)
                        }
                    }
                }

                Spacer(minLength: RX.Space.s1)

                Menu {
                    FolderMenuItems(
                        name: folder.name,
                        folder: folder,
                        machines: machines,
                        openFolder: onOpen
                    )
                } label: {
                    Label("Folder Actions", systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 24, minHeight: 24)
                }
                .moreMenu()
            }
            .padding(.horizontal, 14)
            .frame(height: 60)
            .cardSurface(isHovered: hovered, isSelected: isSelected, isDropTarget: isDropTargeted)
            .onHover { hovered = $0 }
            .onTapGesture(count: 2, perform: onOpen)
            .onTapGesture(perform: onSelect)
            .dropDestination(for: String.self) { items, _ in
                FolderActions.moveDroppedServers(items, toFolderNamed: folder.name)
            } isTargeted: { targeted in
                isDropTargeted = targeted && acceptsDrop
            }
            .contextMenu {
                FolderMenuItems(
                    name: folder.name,
                    folder: folder,
                    machines: machines,
                    openFolder: onOpen
                )
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
        }
    }

    /// Where the folder of the UU Remote account will be.
    private struct UUSignInTile: View {
        var body: some View {
            HStack(spacing: RX.Space.s3) {
                Image(systemName: "link")
                    .font(.system(size: 20))
                    .foregroundStyle(.rxInkSecondary)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("UU Remote")
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                    Text("Not signed in")
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: RX.Space.s1)
                UUAccountButton()
            }
            .padding(.horizontal, 14)
            .frame(height: 60)
            .cardSurface()
            .help("Sign in, and the account's devices appear in a folder here.")
        }
    }

    private struct NearbyTile: View {
        let server: NearbyServer
        let redaction: RDMachine.RedactedLevel

        var body: some View {
            HStack(spacing: RX.Space.s3) {
                VStack(alignment: .leading, spacing: 2) {
                    RedactableText(server.host.displayName, redacted: redaction == .all)
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                    RedactableText(server.address, redacted: redaction != .none)
                        .font(.rxCode)
                        .foregroundStyle(.rxInkSecondary)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: RX.Space.s1)
                NearbyServerButton(server: server)
            }
            .padding(.horizontal, 14)
            .frame(height: 60)
            .cardSurface()
            .help(server.note(redacted: redaction == .all) ?? "")
        }
    }

    // MARK: - Finder Server Tile

    /// A server's card with Finder's manners: a click selects, a double-click
    /// opens, and a drag takes the whole selection along.
    private struct FinderServerTile: View {
        let card: ServerCard
        let isSelected: Bool
        let dragPayload: String
        let selectionForMenu: Set<RDMachine.ID>
        let onSelect: (Bool) -> Void

        @State private var hovered = false

        var body: some View {
            card
                .equatable()
                .cardSurface(isHovered: hovered, isSelected: isSelected)
                .onHover { hovered = $0 }
                .onTapGesture(count: 2) {
                    card.primary.show(card.machine.id)
                }
                .onTapGesture {
                    let commandHeld = NSApp.currentEvent?.modifierFlags.contains(.command) == true
                    onSelect(commandHeld)
                }
                .draggable(dragPayload)
                .contextMenu {
                    ServerSelectionContextMenu(chosen: selectionForMenu)
                }
                .accessibilityElement(children: .contain)
        }
    }
#endif
