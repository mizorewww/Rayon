//
//  ServersView+iOS.swift
//  Rayon
//
//  Servers in their collapsible Finder-style folders, with drag-and-drop,
//  folder actions, redaction, ssh_config import and Batch Startup.
//

#if os(iOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct ServersView: View {
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @ObservedObject var monitors = MonitorCenter.shared
        @State private var searchKey = ""
        @State private var sshConfigSource: SSHConfigSource?
        @State private var groupCache = ServerGroupCache()
        @State private var collapsedFolderIDs = Set<String>()

        var body: some View {
            let groups = groupCache.groups(in: store, matching: searchKey)
            let sessionsByMachine = Dictionary(
                monitors.sessions.map { ($0.machine.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            Group {
                if store.machines.isEmpty, store.folders.isEmpty {
                    ContentUnavailableView {
                        Label("No servers yet", systemImage: "server.rack")
                    } actions: {
                        Button("New Server") { ServerActions.create() }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RXBackdrop().ignoresSafeArea())
                } else {
                    List {
                        if redaction != .none {
                            Section {
                                HStack {
                                    Image(systemName: "eye.slash").foregroundStyle(.rxInkSecondary)
                                    Text(redaction == .all ? "Names and addresses are hidden" : "Addresses are hidden")
                                        .font(.subheadline)
                                        .foregroundStyle(.rxInkSecondary)
                                    Spacer()
                                    Button("Show") { redaction = .none }
                                        .font(.subheadline.weight(.semibold))
                                }
                                .rxListRow()
                            }
                        }
                        ForEach(groups) { group in
                            Section(isExpanded: expandedBinding(for: group.id)) {
                                ForEach(group.machines) { machine in
                                    ServerListRow(
                                        machine: machine,
                                        monitorSession: sessionsByMachine[machine.id]
                                    )
                                    .rxListRow()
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
                    .rxGroupedList()
                    .searchable(text: $searchKey, prompt: "Search servers")
                    .overlay {
                        if !searchKey.isEmpty, groups.isEmpty {
                            ContentUnavailableView.search(text: searchKey)
                        }
                    }
                }
            }
            .navigationTitle("Servers")
            .toolbar {
                ToolbarItemGroup {
                    Menu {
                        Picker("Redaction", selection: $redaction) {
                            Label("Show Everything", systemImage: "eye").tag(RDMachine.RedactedLevel.none)
                            Label("Hide Addresses", systemImage: "eye.slash").tag(RDMachine.RedactedLevel.sensitive)
                            Label("Hide Names and Addresses", systemImage: "eye.slash.fill").tag(RDMachine.RedactedLevel.all)
                        }
                        Divider()
                        Button("New Folder…", systemImage: "folder.badge.plus") { FolderActions.newFolder() }
                        if !store.folders.isEmpty {
                            Button("Expand All Folders", systemImage: "arrow.up.left.and.arrow.down.right") {
                                withAnimation(.rxQuick) { collapsedFolderIDs.removeAll() }
                            }
                            .disabled(collapsedFolderIDs.isEmpty)
                            Button("Collapse All Folders", systemImage: "arrow.down.right.and.arrow.up.left") {
                                withAnimation(.rxQuick) { collapsedFolderIDs = Set(groups.map(\.id)) }
                            }
                            .disabled(!groups.contains { !collapsedFolderIDs.contains($0.id) })
                        }
                        Button(UURemoteAccount.shared.isLoggedIn ? "UU Remote Account…" : "Link UU Remote Account…", systemImage: "link") {
                            FolderActions.linkUURemote()
                        }
                        SSHConfigImportMenuItems(source: $sshConfigSource)
                        Divider()
                        Button {
                            ServerActions.batchStartup()
                        } label: {
                            Label("Batch Startup", systemImage: "wind")
                        }
                        .disabled(store.machines.isEmpty)
                    } label: {
                        Label("More", systemImage: redaction == .none ? "ellipsis.circle" : "eye.slash")
                    }
                    Button {
                        ServerActions.create()
                    } label: {
                        Label("New Server", systemImage: "plus")
                    }
                }
            }
            .sshConfigImporter($sshConfigSource)
        }

        private func expandedBinding(for groupID: String) -> Binding<Bool> {
            Binding(
                get: { !searchKey.isEmpty || !collapsedFolderIDs.contains(groupID) },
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

    /// A server row: name, address, state. Only rows with an active monitor
    /// subscribe to that `MonitorSession`.
    struct ServerListRow: View {
        let machine: RDMachine
        let monitorSession: MonitorSession?
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            // Beside the name, the state would leave the largest text sizes
            // a few letters of it.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: RX.Space.s3))
            Button {
                ServerActions.openTerminal(machine.id)
            } label: {
                HStack(spacing: RX.Space.s3) {
                    layout {
                        name.frame(maxWidth: .infinity, alignment: .leading)
                        state
                    }
                    Menu {
                        ServerContextMenu(machine: machine.id)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(.rxInkSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Actions")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .draggable(machine.id.uuidString)
            .contextMenu { ServerContextMenu(machine: machine.id) }
            // Not a destructive role: that removes the row before Delete is confirmed.
            .swipeActions {
                Button {
                    ServerActions.delete([machine.id])
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .tint(.rxDanger)
                Button {
                    ServerActions.edit(machine.id)
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .tint(.rxAccent)
            }
        }

        private var name: some View {
            VStack(alignment: .leading, spacing: 2) {
                RedactableText(machine.name, redacted: redaction == .all)
                    .foregroundStyle(.rxInk)
                    .lineLimit(1)
                if machine.isUURemoteDevice {
                    Text("UU Remote")
                        .font(.footnote)
                        .foregroundStyle(.rxInkSecondary)
                } else {
                    RedactableText(machine.displayAddress, redacted: redaction != .none)
                        .font(.rxCode)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .truncationMode(.middle)
                }
            }
        }

        @ViewBuilder private var state: some View {
            if let monitorSession {
                ServerRowState(session: monitorSession)
            } else {
                RXRelativeText(machine.lastConnection)
                    .font(.footnote)
                    .foregroundStyle(.rxInkSecondary)
            }
        }
    }

    private struct ServerRowState: View {
        @ObservedObject var session: MonitorSession
        var body: some View {
            VStack(alignment: .trailing, spacing: 2) {
                if session.status.hasData {
                    Text("CPU \(RXFormat.percent(Double(session.status.processor.summary.sumUsed)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.rxInkSecondary)
                }
            }
        }
    }

#endif
