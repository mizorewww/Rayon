//
//  RemoteDesktopsView+iOS.swift
//  Rayon
//
//  Remote Desktop: every server with a VNC desktop and whether it is open,
//  and the screen-sharing Macs and VNC servers nearby.
//

#if os(iOS)
    import RayonModule
    import SwiftUI

    struct RemoteDesktopsView: View {
        private var store: RayonStore { .shared }
        @ObservedObject var desktops = RemoteDesktopManager.shared
        @ObservedObject var nearby = VNCDiscovery.shared

        @State private var searchText = ""
        @State private var openNewServer = false
        @State private var editing: RDMachine.ID?

        private var servers: [RDMachine] {
            store.remoteDesktopServers(matching: searchText)
        }

        var body: some View {
            List {
                serversSection
                nearbySection
            }
            .rxGroupedList()
            .searchable(text: $searchText, prompt: "Search desktops")
            .navigationTitle("Remote Desktop")
            .toolbar {
                ToolbarItem {
                    Button {
                        openNewServer = true
                    } label: {
                        Label("New Server", systemImage: "plus")
                    }
                }
            }
            .onAppear { nearby.start() }
            .onDisappear { nearby.stop() }
            .sheet(isPresented: $openNewServer) {
                ServerEditor()
            }
            .sheet(item: Binding(get: { editing.map(EditTarget.init) }, set: { editing = $0?.id })) { target in
                ServerEditor(machine: target.id)
            }
        }

        private struct EditTarget: Identifiable { let id: RDMachine.ID }

        // MARK: - Servers

        @ViewBuilder private var serversSection: some View {
            Section {
                if store.machines.allSatisfy({ !$0.hasRemoteDesktop }) {
                    ContentUnavailableView {
                        Label("No remote desktops", systemImage: "display")
                    } description: {
                        Text("Choose VNC under Remote Desktop when you edit a server.")
                    } actions: {
                        Button("New Server") { openNewServer = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .rxListRow()
                } else if servers.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .rxListRow()
                } else {
                    ForEach(servers) { machine in
                        // The session `openDesktop` would show: same server, same protocol.
                        DesktopServerRow(
                            machine: machine,
                            session: desktops.sessions.first {
                                $0.machine.id == machine.id && $0.protocolType == machine.remoteDesktopProtocol
                            },
                            edit: { editing = machine.id }
                        )
                        .rxListRow()
                    }
                }
            } header: {
                RXSectionHeader("Servers")
            }
        }

        // MARK: - Nearby

        /// Bonjour `_rfb._tcp`: Macs with Screen Sharing on, and VNC servers.
        @ViewBuilder private var nearbySection: some View {
            Section {
                if let failure = nearby.failure {
                    HelpText(verbatim: failure, isError: true)
                        .rxListRow()
                } else if nearby.hosts.isEmpty {
                    HStack(spacing: RX.Space.s2) {
                        if nearby.isSearching { ProgressView() }
                        Text(nearby.isSearching
                            ? "Looking for Macs with Screen Sharing and VNC servers on this network…"
                            : "None found. On a Mac, turn on Screen Sharing in System Settings › General › Sharing.")
                            .font(.footnote)
                            .foregroundStyle(.rxInkSecondary)
                    }
                    .rxListRow()
                } else {
                    ForEach(nearby.hosts) { host in
                        NearbyHostRow(host: host) { editing = $0 }
                            .rxListRow()
                    }
                }
            } header: {
                RXSectionHeader("Nearby")
            }
        }
    }

    /// A screen-sharing host on the network: saved already (Connect), or Add,
    /// which saves it and opens the editor for the account to sign in with.
    private struct NearbyHostRow: View {
        let host: VNCDiscoveredHost
        let edit: (RDMachine.ID) -> Void
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            let saved = store.machines.first(where: host.matches)
            HStack(spacing: RX.Space.s3) {
                Image(systemName: "macbook.and.iphone")
                    .foregroundStyle(.rxAccent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    RedactableText(host.displayName, redacted: redaction == .all)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    RedactableText("\(host.hostName):\(host.port)", redacted: redaction != .none)
                        .font(.footnote)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                    if let saved {
                        Text(redaction == .all || saved.name == host.displayName ? "Saved" : "Saved as \(saved.name)")
                            .font(.caption)
                            .foregroundStyle(.rxInkSecondary)
                    }
                }
                Spacer()
                if let saved {
                    Button("Connect") { ServerActions.openDesktop(saved.id) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    // A Mac asks for an account: the editor is where it goes.
                    Button("Add…") {
                        let machine = host.makeMachine()
                        store.save(machine)
                        edit(machine.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityHint("Save as a VNC server and enter the Mac's username and password")
                }
            }
        }
    }

    /// A server with a desktop: name, protocol and target, whether it is open,
    /// and Connect / Show; the server's actions on a long press.
    private struct DesktopServerRow: View {
        let machine: RDMachine
        /// The open session, if any; observed so the dot follows its phase.
        let session: RemoteDesktopSession?
        let edit: () -> Void
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            HStack(spacing: RX.Space.s3) {
                Image(systemName: "display")
                    .foregroundStyle(.rxAccent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    RedactableText(machine.name, redacted: redaction == .all)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    RedactableText(machine.remoteDesktopTarget(uuDeviceOnline: nil), redacted: redaction != .none)
                        .font(.footnote)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let session {
                        RemoteDesktopSessionPhaseLabel(session: session)
                    }
                }
                Spacer()
                Button(session == nil ? "Connect" : "Show") { ServerActions.openDesktop(machine.id) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .contentShape(Rectangle())
            .swipeActions {
                if let session {
                    Button("Close", role: .destructive) { RemoteDesktopManager.shared.end(session.id) }
                        .tint(.rxDanger)
                }
                Button(action: edit) {
                    Label("Edit", systemImage: "pencil")
                }
                .tint(.rxAccent)
            }
            .contextMenu {
                ServerContextMenu(machine: machine.id)
                if let session {
                    Button(role: .destructive) { RemoteDesktopManager.shared.end(session.id) } label: {
                        Label("Close Desktop", systemImage: "xmark")
                    }
                    .destructiveIcon()
                }
            }
        }
    }

#endif
