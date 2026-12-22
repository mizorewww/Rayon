//
//  ServersFinderView+macOS.swift
//  Rayon
//
//  Finder-style folder and server icon browser on macOS: folder tiles at root
//  with double-click to enter, a breadcrumb path bar inside an open folder,
//  drag-and-drop onto folder tiles or "All Servers", multi-selection, and
//  context menus on folders, servers, and empty canvas space.
//

#if os(macOS)
    import AppKit
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct ServersFinderGridView: View {
        let groups: [ServerGroup]
        let searchText: String
        let sortOrder: [KeyPathComparator<RDMachine>]
        let identityUsernames: [RDIdentity.ID: String]
        @Binding var selection: Set<RDMachine.ID>
        @Binding var openedFolderID: RDFolder.ID?
        let importSSHConfig: () -> Void

        private var store: RayonStore { .shared }
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var selectedFolderID: RDFolder.ID?

        private var openedFolder: RDFolder? {
            openedFolderID.flatMap { store.folder($0) }
        }

        var body: some View {
            let connectedIDs = Set(
                terminals.sessionContexts.lazy
                    .filter { $0.remoteType == .machine && !$0.closed }
                    .map(\.machine.id)
            )
            let sessionsByMachine = Dictionary(
                monitors.sessions.map { ($0.machine.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )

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

            if !searchText.isEmpty, folderItems.isEmpty, serverItems.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .rxCard()
                    .contextMenu {
                        ServersBackgroundContextMenu(importSSHConfig: importSSHConfig)
                    }
            } else {
                GeometryReader { proxy in
                    if proxy.size.width > 0 {
                        let folderColumns = DeterministicGrid.columns(
                            for: proxy.size.width,
                            minimum: 204,
                            maximum: 280,
                            spacing: RX.Space.s3
                        )
                        ScrollView {
                            ZStack(alignment: .topLeading) {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture(perform: clearSelection)
                                    .contextMenu {
                                        ServersBackgroundContextMenu(importSSHConfig: importSSHConfig)
                                    }

                                VStack(alignment: .leading, spacing: RX.Space.s5) {
                                    if !folderItems.isEmpty {
                                        VStack(alignment: .leading, spacing: RX.Space.s2) {
                                            if !serverItems.isEmpty {
                                                CapsLabel("Folders")
                                            }
                                            LazyVGrid(
                                                columns: folderColumns,
                                                alignment: .leading,
                                                spacing: RX.Space.s3
                                            ) {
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
                                            }
                                        }
                                    }

                                    if !serverItems.isEmpty {
                                        VStack(alignment: .leading, spacing: RX.Space.s2) {
                                            if !folderItems.isEmpty {
                                                CapsLabel(searchText.isEmpty ? "Default" : "Matching Servers")
                                            }
                                            serverGrid(
                                                width: proxy.size.width,
                                                items: serverItems,
                                                orderedIDs: orderedServerIDs,
                                                connectedIDs: connectedIDs,
                                                sessionsByMachine: sessionsByMachine
                                            )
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .rxCard()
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
                                    width: proxy.size.width,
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

        private func serverGrid(
            width: CGFloat,
            items: [FinderServerItem],
            orderedIDs: [RDMachine.ID],
            connectedIDs: Set<RDMachine.ID>,
            sessionsByMachine: [RDMachine.ID: MonitorSession]
        ) -> some View {
            LazyVGrid(
                columns: DeterministicGrid.columns(for: width, minimum: ServerCard.minimumWidth, spacing: RX.Space.s3),
                alignment: .leading,
                spacing: RX.Space.s3
            ) {
                ForEach(items, id: \.machine.id) { item in
                    let machine = item.machine
                    FinderServerTile(
                        card: ServerCard(
                            machine: machine,
                            identity: ServerIdentityDisplay(machine, usernames: identityUsernames),
                            redaction: redaction,
                            isConnected: connectedIDs.contains(machine.id),
                            monitorSession: sessionsByMachine[machine.id],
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
                let ids = store.machines.filter { store.folderName(of: $0) == folder.name }.map(\.id)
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
                group.machines.map { FinderServerItem(machine: $0, folderBadge: group.folder) }
            }
        }

        private func machines(in folder: RDFolder) -> [RDMachine] {
            if let group = groups.first(where: { $0.name == folder.name }) {
                return group.machines
            }
            guard searchText.isEmpty else { return [] }
            return store.machines
                .filter { store.folderName(of: $0) == folder.name }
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
                    Label("All Servers", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Back to All Servers")

                Hairline(vertical: true)
                    .frame(height: 16)

                Button(action: closeFolder) {
                    HStack(spacing: 4) {
                        Image(systemName: "server.rack")
                            .font(.caption)
                            .accessibilityHidden(true)
                        Text("All Servers")
                            .font(.rxBody)
                    }
                    .foregroundStyle(isDropTargeted ? Color.rxAccent : Color.rxInkSecondary)
                    .padding(.horizontal, 8)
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
                        .foregroundStyle(.rxInkSecondary)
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

                if !folder.isLinked {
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
                    .foregroundStyle(.rxInkSecondary)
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
