//
//  SidebarView+macOS.swift
//  Rayon
//
//  Home, Dashboard · Manage · Sessions (one row per server with open sessions;
//  the page's toolbar switches between its Terminal, Files, Editor, Monitor
//  and Desktop), with Settings pinned at the bottom (⌘,).
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct SidebarView: View {
        private var store: RayonStore { .shared }
        @ObservedObject var router = AppRouter.shared
        @ObservedObject var terminals = TerminalManager.shared
        @ObservedObject var monitors = MonitorCenter.shared
        @ObservedObject var transfers = FileTransferManager.shared
        @ObservedObject var editors = EditorCenter.shared
        @ObservedObject var desktops = RemoteDesktopManager.shared

        /// A place (Home, Servers…) or a server with open sessions. Selecting a
        /// server shows the tool it showed last; the toolbar switcher changes tools.
        enum Item: Hashable {
            case place(Route)
            case owner(SessionOwner)
        }

        var selection: Binding<Item?> {
            Binding(get: {
                if router.route.isSession {
                    return router.owner(of: router.route).map(Item.owner)
                }
                return .place(router.route)
            }, set: { item in
                switch item {
                case let .place(route): router.route = route
                case let .owner(owner): router.show(owner)
                case nil: break
                }
            })
        }

        var body: some View {
            List(selection: selection) {
                place(.home, "Home", systemImage: "house")
                place(.dashboard, "Dashboard", systemImage: "square.grid.2x2")

                Section("Manage") {
                    place(.servers, "Servers", systemImage: "server.rack", badge: store.machineCount)
                    place(.identities, "Identities", systemImage: "person.badge.key", badge: store.identityCount)
                    place(.snippets, "Snippets", systemImage: "chevron.left.forwardslash.chevron.right", badge: store.snippetCount)
                    place(.portForward, "Port Forward", systemImage: "arrow.left.arrow.right", badge: store.portForwardCount)
                    place(.desktops, "Remote Desktop", systemImage: "display", badge: store.remoteDesktopCount)
                }

                let owners = router.openOwners
                if !owners.isEmpty {
                    Section("Sessions") {
                        ForEach(owners, id: \.self) { owner in
                            OwnerSidebarRow(owner: owner)
                                .tag(Item.owner(owner))
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarSettingsFooter()
            }
        }

        private func place(_ route: Route, _ title: LocalizedStringResource, systemImage: String, badge: Int = 0) -> some View {
            Label(title, systemImage: systemImage)
                .badge(badge)
                .tag(Item.place(route))
        }
    }

    /// Isolates hover state from `SidebarView` so hovering or clicking Settings
    /// (and `MainWindow` losing hover as `SettingsWindow` opens in front of it)
    /// never re-evaluates `SidebarView.body` or flickers sidebar icons.
    private struct SidebarSettingsFooter: View {
        @Environment(\.controlActiveState) private var controlActiveState
        @State private var isHovered = false

        var body: some View {
            VStack(spacing: 0) {
                Hairline()
                Button {
                    AppRouter.shared.openSettings()
                } label: {
                    HStack(spacing: RX.Space.s2) {
                        Label("Settings", systemImage: "gearshape")
                        Spacer(minLength: RX.Space.s2)
                        Text(verbatim: "⌘,")
                            .font(.rxCaption)
                            .foregroundStyle(.tertiary)
                    }
                    .opacity(controlActiveState == .inactive ? 0.55 : 1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous))
                    .background(
                        RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                            .fill(isHovered ? Color.rxRowHover : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .help("Settings (⌘,)")
                .accessibilityLabel("Settings")
            }
        }
    }

    /// A server with open sessions (or a Quick Connect / Local terminal): its
    /// name, then small symbols for the tools that are open.
    private struct OwnerSidebarRow: View {
        let owner: SessionOwner
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @ObservedObject var terminals = TerminalManager.shared
        @ObservedObject var transfers = FileTransferManager.shared
        @ObservedObject var editors = EditorCenter.shared
        @ObservedObject var monitors = MonitorCenter.shared
        @ObservedObject var desktops = RemoteDesktopManager.shared

        private var title: String {
            switch owner {
            case let .server(id):
                return ActiveSessionDirectory.serverTitle(for: id)
            case let .command(id):
                return terminals.sessionContexts.first { $0.id == id }?.displayName ?? String(localized: "Terminal")
            case .local:
                return String(localized: "Local Terminal")
            }
        }

        private var iconName: String {
            switch owner {
            case .server: "server.rack"
            case .command: "terminal"
            case .local: "laptopcomputer"
            }
        }

        private static func openTools(for routes: [Route]) -> [ServerTool] {
            ServerTool.allCases.filter { tool in
                routes.contains { route in
                    switch (tool, route) {
                    case (.terminal, .terminal), (.files, .transfer), (.editor, .editor), (.monitor, .monitor), (.desktop, .desktop): return true
                    default: return false
                    }
                }
            }
        }

        var body: some View {
            let ownerRoutes = AppRouter.shared.routes(of: owner)
            let tools = Self.openTools(for: ownerRoutes)
            Label {
                HStack(spacing: RX.Space.s2) {
                    RedactableText(title, redacted: owner != .local && redaction == .all)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if case .server = owner, !tools.isEmpty {
                        Spacer(minLength: 0)
                        HStack(spacing: 3) {
                            ForEach(tools) { tool in
                                Image(systemName: tool.systemImage)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                }
            } icon: {
                Image(systemName: iconName)
            }
            .accessibilityElement(children: .combine)
            .help("\(tools.map { String(localized: $0.title) }.formatted(.list(type: .and))) open")
            .contextMenu { menu(for: ownerRoutes) }
        }

        @ViewBuilder private func menu(for routes: [Route]) -> some View {
            ForEach(routes, id: \.self) { route in
                switch route {
                case let .terminal(id):
                    if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                        let tabs = context.tabSiblings
                        let number = tabs.count > 1 ? (tabs.firstIndex { $0.id == id }).map { " \($0 + 1)" } ?? "" : ""
                        if context.closed { Button("Reconnect Terminal\(number)") { context.reconnect() } }
                        Button("Close Tab\(number)") { TerminalSessionActions.close(context) }
                    }
                case let .transfer(id):
                    if let context = transfers.transfers.first(where: { $0.id == id }) {
                        Button("Close Files") { FileTransferSessionActions.close(context) }
                    }
                case let .editor(id):
                    if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                        Button("Close Editor") { EditorSessionActions.close(workspace) }
                    }
                case let .monitor(id):
                    Button("Close Monitor") { MonitorCenter.shared.end(id) }
                case let .desktop(id):
                    Button("Close Desktop") { RemoteDesktopManager.shared.end(id) }
                default:
                    EmptyView()
                }
            }
            if routes.count > 1 {
                Divider()
                Button("Close All") {
                    let unsaved = routes.contains { route in
                        guard case let .editor(id) = route else { return false }
                        return editors.workspaces.first { $0.id == id }?.hasUnsavedChanges ?? false
                    }
                    Indicator.confirm(
                        message: "Close everything open on \(title)?",
                        informative: unsaved ? "Unsaved changes in the editor will be lost." : nil,
                        confirmTitle: unsaved ? "Discard Changes and Close" : "Close All",
                        destructive: true,
                        skippable: !unsaved
                    ) { confirmed in
                        if confirmed { AppRouter.shared.closeAll(owner) }
                    }
                }
            }
        }
    }

#endif
