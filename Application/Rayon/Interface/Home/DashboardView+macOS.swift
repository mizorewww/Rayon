//
//  DashboardView+macOS.swift
//  Rayon
//
//  Every saved server as a tile: the page under Home in the sidebar. Every
//  tile is the same size and presents consistent tool buttons across all servers.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct DashboardView: View {
        static let minimumTileWidth: CGFloat = 310
        static let tileHeight: CGFloat = 168

        private var store: RayonStore { .shared }
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @Environment(\.isPageVisible) private var isPageVisible
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()

        private struct Snapshot {
            let machines: [RDMachine]
            let identityNames: [RDIdentity.ID: String]
        }

        var body: some View {
            GeometryReader { proxy in
                if proxy.size.width > 0 {
                    let contentWidth = max(0, proxy.size.width - RX.Space.s6 * 2)
                    ScrollView {
                        serversSection(width: contentWidth)
                            .padding(RX.Space.s6)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
        }

        @ViewBuilder private func serversSection(width: CGFloat) -> some View {
            let snapshot: Snapshot = {
                if isPageVisible || snapshotBox.value == nil {
                    let fresh = Snapshot(
                        machines: store.machines,
                        identityNames: store.identityUsernames
                    )
                    snapshotBox.value = fresh
                    return fresh
                }
                return snapshotBox.value!
            }()

            if snapshot.machines.isEmpty {
                ContentUnavailableView {
                    Label("Save a server to reach it in one click", systemImage: "server.rack")
                } description: {
                    Text("Saved servers keep their address, port and identity, and open a terminal, files or a monitor.")
                } actions: {
                    Button("New Server") { ServerActions.create() }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: 640)
                .rxCard()
            } else {
                let connectedIDs = Set(
                    terminals.sessionContexts.lazy
                        .filter { $0.remoteType == .machine && !$0.closed }
                        .map(\.machine.id)
                )
                let sessionsByMachine = Dictionary(
                    monitors.sessions.map { ($0.machine.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                let columns = DeterministicGrid.columns(
                    for: width,
                    minimum: Self.minimumTileWidth,
                    spacing: RX.Space.s4
                )
                VStack(alignment: .leading, spacing: RX.Space.s3) {
                    SectionTitle("Servers")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    LazyVGrid(columns: columns, spacing: RX.Space.s4) {
                        ForEach(snapshot.machines) { machine in
                            ServerTile(
                                machine: machine,
                                identityName: Self.identityName(for: machine, in: snapshot.identityNames),
                                redaction: redaction,
                                isConnected: connectedIDs.contains(machine.id),
                                monitorSession: sessionsByMachine[machine.id]
                            )
                            .equatable()
                        }
                        NewServerTile()
                    }
                }
            }
        }

        private static func identityName(for machine: RDMachine, in usernames: [RDIdentity.ID: String]) -> String {
            guard let uid = machine.associatedIdentity else {
                return machine.sshUsernameOverride.map { String(localized: "\($0) · Automatic") } ?? String(localized: "Automatic")
            }
            guard let username = usernames[uid], !username.isEmpty else {
                return String(localized: "Missing")
            }
            return machine.sshUsernameOverride ?? username
        }
    }

    // MARK: - Tiles

    private let serverTileHeight: CGFloat = 168

    /// A server at a glance: name, address, state, CPU and memory while monitored,
    /// and its actions. Singleton and store observation are hoisted to `DashboardView`
    /// so non-displayed field edits (`lastBanner`) skip all tiles in O(1).
    struct ServerTile: View, Equatable {
        let machine: RDMachine
        let identityName: String
        let redaction: RDMachine.RedactedLevel
        let isConnected: Bool
        let monitorSession: MonitorSession?
        @State private var hovered = false

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.isConnected == rhs.isConnected
                && lhs.redaction == rhs.redaction
                && lhs.identityName == rhs.identityName
                && lhs.monitorSession === rhs.monitorSession
                && lhs.machine.id == rhs.machine.id
                && lhs.machine.name == rhs.machine.name
                && lhs.machine.remoteAddress == rhs.machine.remoteAddress
                && lhs.machine.remotePort == rhs.machine.remotePort
                && lhs.machine.lastConnection == rhs.machine.lastConnection
                && lhs.machine.remoteDesktopProtocol == rhs.machine.remoteDesktopProtocol
                && lhs.machine.vncPort == rhs.machine.vncPort
                && lhs.machine.uuDeviceID == rhs.machine.uuDeviceID
        }

        var body: some View {
            if machine.isUURemoteDevice {
                UUTileObserver(deviceID: machine.uuDeviceID) { statusText, offline in
                    tileBody(subtitle: .plain(statusText), offline: offline)
                }
            } else {
                tileBody(subtitle: .address(machine.remoteAddress), offline: false)
            }
        }

        private enum Subtitle {
            case plain(String)
            case address(String)
        }

        private func tileBody(subtitle: Subtitle, offline: Bool) -> some View {
            MonitorSessionReader(session: monitorSession) { state in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: RX.Space.s2) {
                        VStack(alignment: .leading, spacing: 2) {
                            RedactableText(machine.name, redacted: redaction == .all)
                                .font(.rxBodyStrong)
                                .foregroundStyle(.rxInk)
                                .lineLimit(1)
                            switch subtitle {
                            case let .plain(text):
                                Text(text)
                                    .font(.rxBody)
                                    .foregroundStyle(.rxInkSecondary)
                                    .lineLimit(1)
                            case let .address(address):
                                RedactableText(address, redacted: redaction != .none)
                                    .font(.rxCode)
                                    .foregroundStyle(.rxInkSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: RX.Space.s2)
                        if isConnected {
                            StatusDot(.success, size: .small)
                                .padding(.top, 6)
                                .help("A terminal is open")
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .animation(.rxQuick, value: isConnected)
                    Spacer(minLength: RX.Space.s2)
                    Group {
                        if let cpu = state.cpu, let memory = state.memory {
                            VStack(spacing: 6) {
                                tileBar("CPU", percent: cpu, color: .rxAccent)
                                tileBar("Memory", percent: memory, color: .rxSeries2)
                            }
                            .transition(.opacity)
                        } else {
                            VStack(spacing: 6) {
                                infoRow("Last used", RXFormat.relative(machine.lastConnection))
                                infoRow("Identity", identityName)
                            }
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.22), value: state.cpu != nil)
                    Spacer(minLength: RX.Space.s3)
                    actions(offline: offline)
                }
                .frame(height: serverTileHeight - RX.Space.s4 * 2)
            }
            .rxCard()
            .rxCardHover(hovered)
            .contentShape(RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous))
            .onHover { hovered = $0 }
            .onTapGesture { if !offline { connect() } }
            .contextMenu { ServerContextMenu(machine: machine.id) }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
        }

        private func actions(offline: Bool) -> some View {
            HStack(spacing: RX.Space.s1) {
                Button(action: connect) {
                    Label(ServerTool.terminal.title, systemImage: ServerTool.terminal.systemImage)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help(offline ? "The device is offline in UU Remote" : ServerTool.terminal.help(for: machine))
                .disabled(offline)

                let others = ServerTool.available(for: machine).filter { $0 != .terminal && $0 != .editor }
                ForEach(others) { tool in
                    Button {
                        tool.show(machine.id)
                    } label: {
                        Label(tool.title, systemImage: tool.systemImage)
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(offline ? "The device is offline in UU Remote" : tool.help(for: machine))
                    .accessibilityLabel(tool.title)
                    .disabled(offline)
                }
                Spacer(minLength: 0)
                Menu {
                    ServerContextMenu(machine: machine.id, includesTools: false)
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .moreMenu()
            }
        }

        private func connect() {
            ServerTool.terminal.show(machine.id)
        }

        private func infoRow(_ title: LocalizedStringResource, _ value: String) -> some View {
            HStack {
                CapsLabel(title)
                Spacer()
                Text(value)
                    .font(.callout)
                    .foregroundStyle(.rxInkSecondary)
                    .lineLimit(1)
            }
            .frame(height: 16)
        }

        private func tileBar(_ title: LocalizedStringResource, percent: Double, color: Color) -> some View {
            HStack(spacing: RX.Space.s2) {
                CapsLabel(title)
                    .frame(width: 56, alignment: .leading)
                UsageBar(fraction: percent / 100, color: color)
                Text("\(RXFormat.percent(percent))%")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.22), value: RXFormat.percent(percent))
                    .frame(width: 36, alignment: .trailing)
            }
            .frame(height: 16)
        }
    }

    private struct UUTileObserver<Content: View>: View {
        let deviceID: String
        @ViewBuilder let content: (String, Bool) -> Content
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            let device = account.devices.first { $0.deviceID == deviceID }
            let status: String = if let device {
                device.isOnline ? String(localized: "UU Remote · Online") : String(localized: "UU Remote · Offline")
            } else {
                String(localized: "UU Remote")
            }
            let offline = !account.isLoggedIn || device?.isOnline == false
            content(status, offline)
        }
    }

    /// The dashed tile that ends the server grid, the same size as a server tile.
    struct NewServerTile: View {
        @State private var hovered = false

        var body: some View {
            Button {
                ServerActions.create()
            } label: {
                VStack(spacing: RX.Space.s2) {
                    Image(systemName: "plus")
                        .font(.title2.weight(.medium))
                        .scaleEffect(hovered ? 1.12 : 1)
                    Text("New Server")
                        .font(.rxBody)
                }
                .foregroundStyle(hovered ? Color.rxAccent : Color.rxInkSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: serverTileHeight)
                .background(
                    RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(hovered ? Color.rxAccent : Color.rxControlBorder)
                )
                .background(
                    RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                        .fill(hovered ? Color.rxAccentFill : Color.rxSurface.opacity(0.45))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .rxCardHover(hovered)
            .onHover { hovered = $0 }
            .help("Add a server")
        }
    }

#endif
