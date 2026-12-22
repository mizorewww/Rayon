//
//  SidebarView+macOS.swift
//  Rayon
//
//  What is open comes first: Home and Dashboard, then each host with a row
//  for every terminal and page open on it. The Library (servers, identities,
//  snippets…) follows and folds away, and Settings is pinned at the bottom
//  (⌘,).
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI
    import UniformTypeIdentifiers

    struct SidebarView: View {
        let deckStore: ShellDeckStore
        private var store: RayonStore { .shared }
        @ObservedObject private var router = AppRouter.shared
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @ObservedObject private var transfers = FileTransferManager.shared
        @ObservedObject private var editors = EditorCenter.shared
        @ObservedObject private var desktops = RemoteDesktopManager.shared
        @SceneStorage("SidebarLibraryExpanded") private var libraryExpanded = true
        @State private var collapsed: Set<SessionOwner> = []
        @FocusState private var isListFocused: Bool

        private var selection: Binding<Route?> {
            Binding(get: { router.route }, set: { if let route = $0 { router.route = route } })
        }

        var body: some View {
            List(selection: selection) {
                place(.home, "Home", systemImage: "house")
                place(.dashboard, "Dashboard", systemImage: "square.grid.2x2")

                ForEach(router.openOwners, id: \.self) { owner in
                    let routes = router.routes(of: owner)
                    Section(isExpanded: isExpanded(owner)) {
                        ForEach(routes, id: \.self) { row($0).tag($0) }
                    } header: {
                        SessionOwnerHeader(owner: owner, routes: routes, isCollapsed: collapsed.contains(owner))
                    }
                }

                Section("Library", isExpanded: $libraryExpanded) {
                    place(.servers, "Servers", systemImage: "server.rack", badge: store.machineCount)
                    place(.identities, "Identities", systemImage: "person.badge.key", badge: store.identityCount)
                    place(.snippets, "Snippets", systemImage: "chevron.left.forwardslash.chevron.right", badge: store.snippetCount)
                    place(.portForward, "Port Forward", systemImage: "arrow.left.arrow.right", badge: store.portForwardCount)
                    place(.desktops, "Remote Desktop", systemImage: "display", badge: store.remoteDesktopCount)
                }
            }
            .listStyle(.sidebar)
            .labelStyle(SidebarLabelStyle())
            .focused($isListFocused)
            // AppKit selects the row first and gives the list the focus after
            // that, so a click on a terminal would leave the keyboard here.
            // Reached with the keyboard, the list keeps it.
            .onChange(of: isListFocused) { _, isFocused in
                if isFocused, NSApp.currentEvent?.type != .keyDown {
                    router.terminalInFront?.setShown(true, focus: true)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarSettingsFooter()
            }
            .toolbar {
                ToolbarItem { NewSessionMenu() }
            }
        }

        private func isExpanded(_ owner: SessionOwner) -> Binding<Bool> {
            Binding(get: { !collapsed.contains(owner) }, set: { expanded in
                if expanded { collapsed.remove(owner) } else { collapsed.insert(owner) }
            })
        }

        private func place(_ route: Route, _ title: LocalizedStringResource, systemImage: String, badge: Int = 0) -> some View {
            Label(title, systemImage: systemImage)
                .badge(badge)
                .tag(route)
        }

        @ViewBuilder private func row(_ route: Route) -> some View {
            switch route {
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    let siblings = context.tabSiblings
                    let front = router.terminalInFront
                    TerminalSidebarRow(
                        context: context,
                        current: front,
                        group: terminals.splitGroup(containing: id),
                        index: siblings.count > 1 ? siblings.firstIndex(of: context) : nil,
                        count: siblings.count,
                        // ⌘1…⌘9 pick among the front terminal's own host.
                        hasShortcut: front?.tabGroupKey == context.tabGroupKey,
                        page: deckStore.terminal
                    )
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    ToolSidebarRow(tool: .files, closeTitle: "Close Files") { FileTransferSessionActions.close(context) }
                }
            case let .editor(id):
                if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                    ToolSidebarRow(tool: .editor, closeTitle: "Close Editor") { EditorSessionActions.close(workspace) }
                }
            case let .monitor(id):
                ToolSidebarRow(tool: .monitor, closeTitle: "Close Monitor") { MonitorCenter.shared.end(id) }
            case let .desktop(id):
                ToolSidebarRow(tool: .desktop, closeTitle: "Close Desktop") { RemoteDesktopManager.shared.end(id) }
            default:
                EmptyView()
            }
        }
    }

    /// Icons in the text's own gray, not the accent color, so that the
    /// statuses are the only color. `listItemTint(.monochrome)` leaves them
    /// in the accent color while the window is active.
    private struct SidebarLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            Label {
                configuration.title
            } icon: {
                configuration.icon.foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Hosts

    /// The host a group of rows is open on, with + to open more on it.
    private struct SessionOwnerHeader: View {
        let owner: SessionOwner
        let routes: [Route]
        let isCollapsed: Bool
        @AppSetting(AppSettings.serverRedaction) private var redaction

        private var title: String {
            switch owner {
            case let .server(id): ActiveSessionDirectory.serverTitle(for: id)
            case .command: AppRouter.shared.terminals(of: owner).first?.displayName ?? String(localized: "Terminal")
            case .local: String(localized: "This Mac")
            }
        }

        private var systemImage: String {
            switch owner {
            case .server: "server.rack"
            case .command: "terminal"
            case .local: "laptopcomputer"
            }
        }

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                Label {
                    RedactableText(title, redacted: owner != .local && redaction == .all)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: systemImage)
                }
                .foregroundStyle(.primary)
                Spacer(minLength: 0)
                if isCollapsed {
                    Text(routes.count, format: .number)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Menu { openItems } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Open something else on \(title)")
                .accessibilityLabel("Open on \(title)")
            }
            .contextMenu {
                openItems
                Divider()
                Button("Close All") { closeAll() }
            }
        }

        @ViewBuilder private var openItems: some View {
            Button("New Terminal", systemImage: ServerTool.terminal.systemImage) {
                AppRouter.shared.newTerminal(on: owner)
            }
            if case let .server(id) = owner, let summary = ActiveSessionDirectory.machineSummary(for: id) {
                ForEach(ServerTool.available(for: summary).filter { $0 != .terminal }) { tool in
                    Button(tool.openTitle, systemImage: tool.systemImage) { tool.show(id) }
                }
            }
        }

        private func closeAll() {
            let unsaved = routes.contains { route in
                guard case let .editor(id) = route else { return false }
                return EditorCenter.shared.workspaces.first { $0.id == id }?.hasUnsavedChanges ?? false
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

    // MARK: - Rows

    /// One terminal: its title, and at the end what it is up to. Observes the
    /// session itself, so a retitle redraws this row and nothing else.
    private struct TerminalSidebarRow: View {
        @ObservedObject var context: TerminalContext
        /// The terminal in front, which a split starts from.
        let current: TerminalContext?
        let group: TerminalManager.SplitGroup?
        /// Its place among its host's terminals, when there are several.
        let index: Int?
        let count: Int
        let hasShortcut: Bool
        @Bindable var page: TerminalPageModel

        var body: some View {
            let title = context.tabTitle(number: index.map { $0 + 1 })
            SidebarSessionRow(closeTitle: "Close \(title)") {
                TerminalSessionActions.close(context)
            } label: {
                Label {
                    Text(title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .opacity(context.closed ? 0.6 : 1)
                } icon: {
                    Image(systemName: group?.orientation.systemImage ?? ServerTool.terminal.systemImage)
                }
            } status: {
                status
            }
            .help(title)
            .contextMenu { TerminalTabMenu(context: context, current: current) }
            .onDrag {
                page.draggedTabID = context.id
                return NSItemProvider(object: context.id.uuidString as NSString)
            }
            .onDrop(of: [.text], delegate: TerminalTabDropDelegate(targetID: context.id, draggedID: $page.draggedTabID))
        }

        @ViewBuilder private var status: some View {
            switch context.phase {
            case .connecting, .reconnecting:
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Connecting")
            case .ended:
                Image(systemName: "bolt.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Disconnected")
            case .running:
                if context.hasUnseenBell {
                    Image(systemName: "bell.badge.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Rang its bell")
                } else if hasShortcut, let index, let shortcut = SessionTabs.shortcut(index: index, count: count) {
                    Text(shortcut)
                        .font(.rxCaption)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    /// Files, the editor, the monitor or the desktop of a server.
    private struct ToolSidebarRow: View {
        let tool: ServerTool
        let closeTitle: LocalizedStringResource
        let close: () -> Void

        var body: some View {
            SidebarSessionRow(closeTitle: closeTitle, close: close) {
                Label(tool.title, systemImage: tool.systemImage)
            } status: {
                EmptyView()
            }
            .contextMenu { Button(closeTitle, action: close) }
        }
    }

    /// A session's row: under the pointer, its close button takes the place of
    /// its status.
    private struct SidebarSessionRow<RowLabel: View, Status: View>: View {
        let closeTitle: LocalizedStringResource
        let close: () -> Void
        @ViewBuilder let label: RowLabel
        @ViewBuilder let status: Status
        @State private var isHovered = false

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                label
                Spacer(minLength: 0)
                if isHovered {
                    Button(action: close) {
                        Label(closeTitle, systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .help(closeTitle)
                } else {
                    status
                }
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
        }
    }

    // MARK: - New session

    /// + at the top of the sidebar: a terminal to any server without leaving
    /// the page in front.
    private struct NewSessionMenu: View {
        private var store: RayonStore { .shared }

        var body: some View {
            Menu("New Session", systemImage: "plus") {
                Button("New Local Terminal", systemImage: "laptopcomputer") {
                    AppRouter.shared.openLocalTerminal(another: true)
                }
                Button("Open Terminals…", systemImage: "square.grid.2x2") { AppRouter.shared.openTerminals() }
                Button("New Server…", systemImage: "server.rack") { ServerActions.create() }
                if !store.machines.isEmpty {
                    Section("Servers") {
                        ForEach(store.machines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { machine in
                            Button(machine.name) { AppRouter.shared.openTerminal(machine: machine.id, another: true) }
                        }
                    }
                }
            }
            .menuIndicator(.hidden)
            .help("New Session")
        }
    }

    // MARK: - Settings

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

#endif
