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
            .rxStaggerScope()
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
                columns: DeterministicGrid.columns(for: width, minimum: 256, spacing: RX.Space.s3),
                alignment: .leading,
                spacing: RX.Space.s3
            ) {
                ForEach(items, id: \.machine.id) { item in
                    let machine = item.machine
                    FinderServerTile(
                        machine: machine,
                        identityName: ServerIdentityDisplay.name(for: machine, in: identityUsernames),
                        redaction: redaction,
                        isConnected: connectedIDs.contains(machine.id),
                        isSelected: selection.contains(machine.id),
                        folderBadge: item.folderBadge,
                        monitorSession: sessionsByMachine[machine.id],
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
                        },
                        onOpenFolder: { folderID in
                            openFolder(folderID)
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
                        .foregroundStyle(folder.isLinked ? Color.rxInkSecondary : Color.rxAccent)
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
                ZStack {
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .fill(folder.isLinked ? Color.rxSurfaceSunken : Color.rxAccentFill)
                        .frame(width: 44, height: 44)
                    Image(systemName: folder.isLinked ? "link" : "folder.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(folder.isLinked ? AnyShapeStyle(Color.rxInkSecondary) : AnyShapeStyle(Color.rxAccent.gradient))
                }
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
                .opacity(hovered || isSelected ? 1 : 0.65)
            }
            .rxCard(padding: RX.Space.s3)
            .background(
                RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                    .fill(
                        isDropTargeted && acceptsDrop
                            ? Color.rxAccentFill
                            : (isSelected ? Color.rxRowSelected : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                    .strokeBorder(
                        Color.rxAccent.opacity(
                            isDropTargeted && acceptsDrop ? 0.95 : (isSelected ? 0.65 : 0)
                        ),
                        lineWidth: isDropTargeted && acceptsDrop ? 2 : 1.5
                    )
                    .allowsHitTesting(false)
            )
            .rxCardHover(hovered)
            .contentShape(RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous))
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

    private struct FinderServerTile: View {
        let machine: RDMachine
        let identityName: String
        let redaction: RDMachine.RedactedLevel
        let isConnected: Bool
        let isSelected: Bool
        let folderBadge: RDFolder?
        let monitorSession: MonitorSession?
        let dragPayload: String
        let selectionForMenu: Set<RDMachine.ID>
        let onSelect: (Bool) -> Void
        let onOpenFolder: (RDFolder.ID) -> Void

        @State private var hovered = false

        var body: some View {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                HStack(alignment: .top, spacing: RX.Space.s3) {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                            .fill(Color.rxSurfaceSunken)
                            .frame(width: 38, height: 38)
                            .overlay(
                                Image(systemName: machine.isUURemoteDevice ? "display" : "server.rack")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(isConnected ? Color.rxAccent : Color.rxInkSecondary)
                                    .accessibilityHidden(true)
                            )
                        if isConnected {
                            StatusDot(.success, size: .small)
                                .offset(x: 2, y: 2)
                                .help("A terminal is open")
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        RedactableText(machine.name, redacted: redaction == .all)
                            .font(.rxBodyStrong)
                            .foregroundStyle(.rxInk)
                            .lineLimit(1)

                        if machine.isUURemoteDevice {
                            UUDeviceStatus(machine: machine)
                                .font(.rxHelp)
                        } else {
                            RedactableText(machine.displayAddress, redacted: redaction != .none)
                                .font(.rxCode)
                                .foregroundStyle(.rxInkSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: RX.Space.s1)

                    MonitorSessionReader(session: monitorSession) { state in
                        if let cpu = state.cpu {
                            Text("CPU \(RXFormat.percent(cpu))%")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.rxAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.rxAccentFill))
                        }
                    }
                }

                HStack(spacing: RX.Space.s2) {
                    if let folderBadge {
                        Button {
                            onOpenFolder(folderBadge.id)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: folderBadge.isLinked ? "link" : "folder.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.rxAccent)
                                    .accessibilityHidden(true)
                                Text(verbatim: folderBadge.name)
                                    .font(.caption)
                                    .foregroundStyle(.rxInkSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.rxSurfaceSunken))
                        }
                        .buttonStyle(.plain)
                        .help("Open folder \"\(folderBadge.name)\"")
                    } else {
                        Text(identityName)
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: RX.Space.s1)
                    Text(RXFormat.relative(machine.lastConnection))
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkTertiary)
                        .lineLimit(1)
                }

                Hairline()

                HStack(spacing: RX.Space.s1) {
                    if machine.isUURemoteDevice {
                        UUDeviceReachable(deviceID: machine.uuDeviceID) {
                            ServerToolButtons(machine: machine)
                        }
                    } else {
                        ServerToolButtons(machine: machine)
                    }
                    Spacer(minLength: 0)
                    Menu {
                        ServerContextMenu(machine: machine.id, includesTools: false)
                    } label: {
                        Label("More", systemImage: "ellipsis")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 24, minHeight: 24)
                    }
                    .moreMenu()
                }
            }
            .rxCard(padding: RX.Space.s3)
            .background(
                RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                    .fill(isSelected ? Color.rxRowSelected : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                    .strokeBorder(Color.rxAccent.opacity(isSelected ? 0.65 : 0), lineWidth: 1.5)
                    .allowsHitTesting(false)
            )
            .rxCardHover(hovered)
            .contentShape(RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous))
            .onHover { hovered = $0 }
            .onTapGesture(count: 2) {
                ServerTool.terminal.show(machine.id)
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
