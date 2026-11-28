//
//  RemoteDesktopsView+macOS.swift
//  Rayon
//
//  Remote Desktop, a sidebar place: every server with a desktop (VNC or UU
//  Remote) and whether it is open, the screen-sharing Macs and VNC servers
//  nearby, and the UU Remote account whose devices fill a folder.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct RemoteDesktopsView: View {
        @EnvironmentObject var store: RayonStore
        @ObservedObject var desktops = RemoteDesktopManager.shared
        @ObservedObject var account = UURemoteAccount.shared
        @ObservedObject var nearby = VNCDiscovery.shared

        @State private var searchText = ""

        private var servers: [RDMachine] {
            let all = store.machines.filter(\.hasRemoteDesktop)
            let sorted = all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard !searchText.isEmpty else { return sorted }
            let key = searchText.lowercased()
            return sorted.filter {
                $0.name.lowercased().contains(key)
                    || $0.remoteAddress.lowercased().contains(key)
                    || $0.uuDeviceAlias.lowercased().contains(key)
            }
        }

        var body: some View {
            PageScaffold(
                search: $searchText,
                searchPrompt: "Search desktops",
                primary: ToolbarAction("New Server", systemImage: "plus", primary: true) {
                    ServerActions.create()
                }
            ) {
            } trailing: {
                ToolbarAction("UU Remote Account", systemImage: "person.crop.circle") { FolderActions.linkUURemote() }
            } header: {
                PageTitle("Remote Desktop", subtitle: "VNC, macOS Screen Sharing and NetEase UU Remote")
            } content: {
                VStack(alignment: .leading, spacing: RX.Space.s6) {
                    serversCard
                    nearbyCard
                    uuCard
                }
                .onAppear { nearby.start() }
                .onDisappear { nearby.stop() }
            }
        }

        // MARK: - Servers

        @ViewBuilder private var serversCard: some View {
            if store.machines.allSatisfy({ !$0.hasRemoteDesktop }) {
                ContentUnavailableView {
                    Label("No remote desktops", systemImage: "display")
                } description: {
                    Text("Choose VNC or UU Remote under Remote Desktop when you edit a server.")
                } actions: {
                    Button("New Server") { ServerActions.create() }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                .rxCard()
            } else if servers.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity)
                    .rxCard()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    CardHead("Servers")
                        .padding(.horizontal, RX.Space.s3)
                    ForEach(servers) { machine in
                        // The session `openDesktop` would show: same server, same protocol.
                        DesktopServerRow(machine: machine, session: desktops.sessions.first {
                            $0.machine.id == machine.id && $0.protocolType == machine.remoteDesktopProtocol
                        })
                    }
                }
                .rxCard(padding: RX.Space.s2)
            }
        }

        // MARK: - Nearby

        /// Bonjour `_rfb._tcp`: Macs with Screen Sharing on, and VNC servers.
        private var nearbyCard: some View {
            VStack(alignment: .leading, spacing: RX.Space.s2) {
                CardHead("Nearby")
                    .padding(.horizontal, RX.Space.s3)
                if let failure = nearby.failure {
                    HelpText(verbatim: failure, isError: true)
                        .padding(.horizontal, RX.Space.s3)
                        .padding(.bottom, RX.Space.s2)
                } else if nearby.hosts.isEmpty {
                    HStack(spacing: RX.Space.s2) {
                        if nearby.isSearching { ProgressView().controlSize(.small) }
                        Text(nearby.isSearching
                            ? "Looking for Macs with Screen Sharing and VNC servers on this network…"
                            : "None found. On a Mac, turn on Screen Sharing in System Settings › General › Sharing.")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                    }
                    .padding(.horizontal, RX.Space.s3)
                    .frame(height: RX.tableRowHeight)
                } else {
                    ForEach(nearby.hosts) { host in
                        NearbyHostRow(host: host)
                    }
                }
            }
            .rxCard(padding: RX.Space.s2)
        }

        // MARK: - UU Remote

        /// The account, and where its devices are: a folder on Servers.
        private var uuCard: some View {
            VStack(alignment: .leading, spacing: RX.Space.s2) {
                CardHead("UU Remote")
                    .padding(.horizontal, RX.Space.s3)
                HStack(spacing: RX.Space.s3) {
                    Image(systemName: account.isLoggedIn ? "person.crop.circle.fill" : "person.crop.circle")
                        .font(.title)
                        .foregroundStyle(account.isLoggedIn ? Color.rxAccent : Color.rxInkSecondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.isLoggedIn ? (account.nickname.isEmpty ? "Signed in" : "\(account.nickname)") : "Not signed in")
                            .font(.rxBody)
                            .foregroundStyle(.rxInk)
                        if let failure = account.refreshError, account.isLoggedIn {
                            Text(failure)
                                .font(.rxHelp)
                                .foregroundStyle(.rxDanger)
                        } else {
                            Text(account.isLoggedIn
                                ? "\(UURemoteAccount.deviceCount(account.desktopDevices.count)), in the \"\(account.folder(store: store)?.name ?? "UU Remote")\" folder on Servers"
                                : "Sign in, and the account's devices appear in a folder on Servers.")
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkSecondary)
                        }
                    }
                    Spacer()
                    if account.isLoggedIn {
                        Button("Show in Servers") { AppRouter.shared.route = .servers }
                            .buttonStyle(.borderless)
                    }
                    Button(account.isLoggedIn ? "Account…" : "Sign In…") { FolderActions.linkUURemote() }
                        .buttonStyle(.bordered)
                }
                .padding(.horizontal, RX.Space.s3)
                .padding(.vertical, RX.Space.s2)
            }
            .rxCard(padding: RX.Space.s2)
            .task(id: account.isLoggedIn) {
                if account.isLoggedIn { try? await account.refreshDevices() }
            }
        }
    }

    /// A screen-sharing host on the network: saved already (Connect), or Add,
    /// which saves it and opens the editor for the account to sign in with.
    private struct NearbyHostRow: View {
        let host: VNCDiscoveredHost
        @EnvironmentObject var store: RayonStore
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var hovered = false

        var body: some View {
            let saved = store.machines.first(where: host.matches)
            HStack(spacing: RX.Space.s3) {
                Image(systemName: "macbook.and.iphone")
                    .font(.title3)
                    .foregroundStyle(.rxAccent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(host.displayName)
                        .font(.rxBody)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    RedactableText("\(host.hostName):\(host.port)", redacted: redaction != .none)
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let saved {
                    Text(saved.name == host.displayName ? "Saved" : "Saved as \(saved.name)")
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                    Button("Connect") { AppRouter.shared.openDesktop(machine: saved.id) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    // A Mac asks for an account: the editor is where it goes.
                    Button("Add…") { ServerActions.create(from: host.makeMachine()) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Save as a VNC server and enter the Mac's user name and password")
                }
            }
            .padding(.horizontal, RX.Space.s3)
            .frame(height: RX.tableRowHeight)
            .rxRowBackground(selected: false, hovered: hovered)
            .onHover { hovered = $0 }
        }
    }

    /// A server with a desktop: name, protocol and target, whether it is open,
    /// and Open / Close.
    private struct DesktopServerRow: View {
        let machine: RDMachine
        @ObservedObject private var account = UURemoteAccount.shared
        /// The open session, if any; observed so the dot follows its phase.
        let session: RemoteDesktopSession?
        @EnvironmentObject var store: RayonStore
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var hovered = false

        var body: some View {
            HStack(spacing: RX.Space.s3) {
                Image(systemName: machine.remoteDesktopProtocol == .uuRemote ? "globe.asia.australia" : "display")
                    .font(.title3)
                    .foregroundStyle(.rxAccent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    RedactableText(machine.name, redacted: redaction == .all)
                        .font(.rxBody)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    RedactableText(target, redacted: redaction != .none)
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let session {
                    SessionPhaseLabel(session: session)
                }
                Button("Edit") { ServerActions.edit(machine.id) }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                if let session {
                    Button("Close") { RemoteDesktopManager.shared.end(session.id) }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
                Button(session == nil ? "Connect" : "Show") { AppRouter.shared.openDesktop(machine: machine.id) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    // A UU device the account lists as offline has no desktop to show.
                    .disabled(session == nil && uuDevice?.isOnline == false)
            }
            .padding(.horizontal, RX.Space.s3)
            .frame(height: RX.tableRowHeight)
            .rxRowBackground(selected: false, hovered: hovered)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .gesture(TapGesture(count: 2).onEnded { AppRouter.shared.openDesktop(machine: machine.id) })
            .contextMenu { ServerContextMenu(machine: machine.id) }
        }

        private var uuDevice: UUDeviceInfo? {
            account.devices.first { $0.deviceID == machine.uuDeviceID }
        }

        private var target: String {
            machine.remoteDesktopTarget(uuDevice: uuDevice)
        }
    }

    /// The phase of an open desktop as a dot and a word.
    private struct SessionPhaseLabel: View {
        @ObservedObject var session: RemoteDesktopSession

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                StatusDot(status, size: .small)
                Text(title)
                    .font(.rxHelp)
                    .foregroundStyle(.rxInkSecondary)
            }
        }

        private var status: RXStatus { session.phaseStatus }

        private var title: String { session.phaseTitle }
    }

#endif
