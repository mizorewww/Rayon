//
//  SidebarView+macOS.swift
//  Rayon
//
//  What is open, host by host, with a row for every terminal and page. The
//  Library (home, servers, identities, snippets…) stays at the bottom, where
//  opening and closing sessions does not move it; its title folds it into a
//  row of icons. Below it, iCloud's state and Settings.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct SidebarView: View {
        let deckStore: ShellDeckStore
        @ObservedObject private var router = AppRouter.shared
        @ObservedObject private var terminals = TerminalManager.shared
        @State private var collapsed: Set<SessionOwner> = []
        /// While ⌘ is held, the rows say which key goes with it.
        @State private var showsShortcuts = false
        @State private var shortcutsDelay: Task<Void, Never>?
        @FocusState private var isListFocused: Bool

        private var selection: Binding<Route?> {
            Binding(get: { router.route }, set: { if let route = $0 { router.route = route } })
        }

        var body: some View {
            let open = router.openRoutes
            List(selection: selection) {
                ForEach(router.openHosts) { host in
                    Section(isExpanded: isExpanded(host.owner)) {
                        ForEach(host.routes, id: \.self) { route in
                            SessionRow(
                                route: route,
                                front: router.terminalInFront,
                                bracket: bracket(of: route, among: host.routes),
                                shortcut: showsShortcuts ? Self.shortcut(of: route, among: open) : nil,
                                page: deckStore.terminal
                            )
                            .tag(route)
                        }
                    } header: {
                        OpenHostHeader(host: host, isCollapsed: collapsed.contains(host.owner))
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if open.isEmpty {
                    Text("Nothing open. Press + to connect.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
            .focused($isListFocused)
            // AppKit gives the list the focus after a click selects a row, so
            // a click on a terminal would leave the keyboard here, and any
            // other the selection in the accent color. Reached with the
            // keyboard, the list keeps the focus.
            .onChange(of: isListFocused) { _, isFocused in
                guard isFocused, NSApp.currentEvent?.type != .keyDown, deckStore.terminal.renaming == nil else { return }
                if let terminal = router.terminalInFront {
                    terminal.setShown(true, focus: true)
                } else {
                    isListFocused = false
                }
            }
            .onModifierKeysChanged(mask: .command, initial: false) { _, keys in
                shortcutsDelay?.cancel()
                guard keys == .command else { return showsShortcuts = false }
                // Not for every ⌘C on the way.
                shortcutsDelay = Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    if !Task.isCancelled { showsShortcuts = true }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    SidebarLibrary()
                    SidebarFooter()
                }
                .overlay(alignment: .top) {
                    ClosedTerminalNotice()
                        .padding(.horizontal, 10)
                        .alignmentGuide(.top) { $0[.bottom] + RX.Space.s2 }
                }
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

        /// ⌘1…⌘8 go to that session, ⌘9 to the last.
        static func shortcut(of route: Route, among open: [Route]) -> String? {
            open.firstIndex(of: route).flatMap { SessionTabs.shortcut(index: $0, count: open.count) }
        }

        /// How the rows of a split are held together; those of its panes that
        /// are on another host stay out of it.
        private func bracket(of route: Route, among routes: [Route]) -> SplitBracket.Part? {
            guard case let .terminal(id) = route, let split = terminals.splitGroup(containing: id),
                  let index = routes.firstIndex(of: route) else { return nil }
            func isInSplit(_ index: Int) -> Bool {
                guard routes.indices.contains(index), case let .terminal(other) = routes[index] else { return false }
                return split.memberIDs.contains(other)
            }
            return switch (isInSplit(index - 1), isInSplit(index + 1)) {
            case (false, true): .first
            case (true, true): .middle
            case (true, false): .last
            case (false, false): nil
            }
        }
    }

    // MARK: - Library

    private struct SidebarLibrary: View {
        private var store: RayonStore { .shared }
        @ObservedObject private var router = AppRouter.shared
        @ObservedObject private var forwards = PortForwardBackend.shared
        @AppSetting(AppSettings.libraryShowsIcons) private var showsIcons

        private struct Place: Identifiable {
            let route: Route
            let title: LocalizedStringResource
            let systemImage: String
            var detail = ""

            var id: Route { route }
        }

        private var places: [Place] {
            func count(_ number: Int) -> String { number > 0 ? number.formatted() : "" }
            let running = forwards.container.count
            return [
                Place(route: .home, title: "Home", systemImage: "house"),
                Place(route: .dashboard, title: "Dashboard", systemImage: "square.grid.2x2"),
                Place(route: .servers, title: "Servers", systemImage: "server.rack", detail: count(store.machineCount)),
                Place(route: .identities, title: "Identities", systemImage: "person.badge.key", detail: count(store.identityCount)),
                Place(route: .snippets, title: "Snippets", systemImage: "chevron.left.forwardslash.chevron.right", detail: count(store.snippetCount)),
                Place(
                    route: .portForward, title: "Port Forward", systemImage: "arrow.left.arrow.right",
                    detail: running > 0 ? String(localized: "\(running) on") : count(store.portForwardCount)
                ),
                Place(route: .desktops, title: "Remote Desktop", systemImage: "display", detail: count(store.remoteDesktopCount)),
            ]
        }

        var body: some View {
            VStack(spacing: 0) {
                Hairline()
                Button {
                    withAnimation(.rxMove) { showsIcons.toggle() }
                } label: {
                    HStack {
                        Text("Library")
                        Spacer(minLength: 0)
                        Image(systemName: showsIcons ? "chevron.up" : "chevron.down")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showsIcons ? "Show as a List" : "Show as Icons")
                .padding(.top, RX.Space.s1)
                if showsIcons {
                    HStack(spacing: 0) {
                        ForEach(places) { place in
                            Button { router.route = place.route } label: {
                                Image(systemName: place.systemImage)
                                    .frame(maxWidth: .infinity, minHeight: 28)
                            }
                            .buttonStyle(SidebarButtonStyle(isSelected: router.route == place.route))
                            .help(place.title)
                            .accessibilityLabel(place.title)
                        }
                    }
                } else {
                    ForEach(places) { place in
                        Button { router.route = place.route } label: {
                            HStack(spacing: RX.Space.s2) {
                                Image(systemName: place.systemImage)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                                Text(place.title)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Text(place.detail)
                                    .font(.subheadline)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                        }
                        .buttonStyle(SidebarButtonStyle(isSelected: router.route == place.route))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, RX.Space.s2)
        }
    }

    /// A row outside the list, selected and hovered as the list's are.
    private struct SidebarButtonStyle: ButtonStyle {
        let isSelected: Bool
        @State private var isHovered = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .contentShape(Rectangle())
                .background(
                    isSelected ? AnyShapeStyle(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                        : AnyShapeStyle(isHovered || configuration.isPressed ? Color.rxRowHover : .clear),
                    in: RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                )
                .onHover { isHovered = $0 }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    // MARK: - Footer

    private struct SidebarFooter: View {
        @ObservedObject private var sync = CloudSyncModel.shared

        var body: some View {
            VStack(spacing: 0) {
                Hairline()
                HStack(spacing: RX.Space.s2) {
                    Button { AppRouter.shared.openSettings("sync") } label: {
                        Label(title, systemImage: systemImage)
                            .font(.subheadline)
                            .foregroundStyle(needsAttention ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    }
                    .buttonStyle(SidebarButtonStyle(isSelected: false))
                    .help(sync.statusText)
                    Button { AppRouter.shared.openSettings() } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 26)
                    }
                    .buttonStyle(SidebarButtonStyle(isSelected: false))
                    .help("Settings (⌘,)")
                    .accessibilityLabel("Settings")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }

        private var title: LocalizedStringResource {
            switch sync.status {
            case .off, .unavailable: "iCloud sync is off"
            case .noAccount, .accountChanged, .failed: "iCloud needs attention"
            case .syncing: "Syncing…"
            case .idle: "iCloud up to date"
            }
        }

        private var systemImage: String {
            switch sync.status {
            case .off, .unavailable: "icloud.slash"
            case .noAccount, .accountChanged, .failed: "exclamationmark.icloud"
            case .syncing: "arrow.triangle.2.circlepath.icloud"
            case .idle: "checkmark.icloud"
            }
        }

        private var needsAttention: Bool {
            switch sync.status {
            case .noAccount, .accountChanged, .failed: true
            case .off, .unavailable, .syncing, .idle: false
            }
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

    // MARK: - Undo

    /// The terminal closed last, for as long as it can be taken back. The
    /// sidebar shows it; the page does while the sidebar is hidden.
    struct ClosedTerminalNotice: View {
        @ObservedObject private var terminals = TerminalManager.shared

        var body: some View {
            Group {
                if let closed = terminals.closedLast?.context {
                    let title = closed.tabTitle(number: nil)
                    HStack(spacing: RX.Space.s2) {
                        Text("Closed “\(title)”")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        Button("Undo") {
                            withAnimation(.rxMove) { _ = terminals.reopenClosed() }
                            AppRouter.shared.route = .terminal(closed.id)
                        }
                        .controlSize(.small)
                    }
                    .font(.callout)
                    .padding(.leading, RX.Space.s3)
                    .padding(.trailing, RX.Space.s2)
                    .padding(.vertical, RX.Space.s2)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                            .strokeBorder(Color.rxHairline)
                    }
                    .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onAppear { AccessibilityNotification.Announcement(String(localized: "Closed “\(title)”")).post() }
                }
            }
            .animation(.rxMove, value: terminals.closedLast)
        }
    }

#endif
