//
//  SidebarView+macOS.swift
//  Rayon
//
//  What is open, host by host, with a row for every terminal and page; this
//  Mac is always there, above the servers. The Library (home, servers,
//  identities, snippets…) stays at the bottom, where opening and closing
//  sessions does not move it; its title folds it into a row of icons. Below
//  it, iCloud's state and Settings.
//

#if os(macOS)
    import Combine
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct SidebarView: View {
        let deckStore: ShellDeckStore
        @ObservedObject private var router = AppRouter.shared
        @ObservedObject private var terminals = TerminalManager.shared
        @AppSetting(AppSettings.shortcuts) private var shortcuts
        @State private var collapsed: Set<SessionOwner> = []
        /// While ⌘ is held, the rows say which key goes with it.
        @State private var showsShortcuts = false
        @State private var shortcutsDelay: Task<Void, Never>?
        @StateObject private var anchor = WindowAnchor()

        /// None while a name is typed: around a field with the keyboard, the
        /// list selects in the accent color.
        private var selection: Binding<Route?> {
            Binding(
                get: { deckStore.terminal.renaming == nil ? router.route : nil },
                set: { if let route = $0 { router.route = route } }
            )
        }

        var body: some View {
            ScrollViewReader { reader in
                VStack(spacing: 0) {
                    list(router.openRoutes)
                    bottom
                }
                .onChange(of: router.route, initial: true) { _, route in reader.scrollTo(route) }
                // The name is typed in the terminal's row, so that has to
                // be there; the sidebar may only come up for it.
                .onChange(of: deckStore.terminal.renaming, initial: true) { _, renaming in
                    guard let terminal = terminals.sessionContexts.first(where: { $0.id == renaming }) else { return }
                    collapsed.remove(terminal.owner)
                    reader.scrollTo(Route.terminal(terminal.id))
                }
            }
        }

        /// This Mac is there with nothing open on it too.
        private var hosts: [OpenHost] {
            let open = router.openHosts
            return open.first?.owner == .local ? open : [OpenHost(owner: .local, routes: [])] + open
        }

        private func list(_ open: [Route]) -> some View {
            List(selection: selection) {
                ForEach(hosts) { host in
                    Section(isExpanded: isExpanded(host.owner)) {
                        if host.routes.isEmpty { NewLocalTerminalRow() }
                        ForEach(host.routes, id: \.self) { route in
                            SessionRow(
                                route: route,
                                front: router.terminalInFront,
                                bracket: bracket(of: route, among: host.routes),
                                shortcut: showsShortcuts ? Self.shortcut(of: route, among: open) : nil,
                                page: deckStore.terminal
                            )
                            .tag(route)
                            // The list's own selection is gray while the
                            // keyboard is elsewhere, as in a terminal.
                            .listRowBackground(
                                RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                                    .fill(route == selection.wrappedValue ? Color.rxRowSelected : .clear)
                                    .padding(.horizontal, 10)
                            )
                        }
                    } header: {
                        OpenHostHeader(host: host, isCollapsed: collapsed.contains(host.owner))
                    }
                }
            }
            .listStyle(.sidebar)
            // The Library below has rows of this size.
            .environment(\.sidebarRowSize, .medium)
            .overlay {
                if open.isEmpty {
                    Text("Nothing open. Press + to connect.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
            .background(WindowReader(anchor: anchor))
            // AppKit gives the list the focus after a click selects a row, so
            // a click on a terminal would leave the keyboard here, and any
            // other the selection in the accent color. Reached with the
            // keyboard, the list keeps the focus. Asked of the window, as
            // SwiftUI does not always hear of it.
            .onReceive(clicksIntoList) {
                DispatchQueue.main.async {
                    guard deckStore.terminal.renaming == nil else { return }
                    // Free first: a terminal that joins the window only now
                    // takes the keyboard when nothing has it.
                    anchor.window?.makeFirstResponder(nil)
                    router.terminalInFront?.setShown(true, focus: true)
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
            // The window that has the keyboard next hears of ⌘ let go.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                shortcutsDelay?.cancel()
                showsShortcuts = false
            }
            .toolbar {
                if #available(macOS 26.0, *) {
                    ToolbarItem { openers }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem { openers }
                }
            }
        }

        /// Each time a click makes the list the window's first responder.
        private var clicksIntoList: AnyPublisher<Void, Never> {
            guard let window = anchor.window else { return Empty().eraseToAnyPublisher() }
            return window.publisher(for: \.firstResponder, options: .new)
                .filter { ($0 as? NSTableView)?.effectiveStyle == .sourceList && NSApp.currentEvent?.type != .keyDown }
                .map { _ in () }
                .eraseToAnyPublisher()
        }

        private var bottom: some View {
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

        /// Narrow enough for the narrowest sidebar, beside the window's
        /// buttons and the one that hides it.
        private var openers: some View {
            ToolbarActionGroup(items: [
                ToolbarGroupItem(.commandPalette, in: shortcuts, systemImage: "magnifyingglass") { router.show(.commands) },
                ToolbarGroupItem(.newSession, in: shortcuts, systemImage: "plus") { router.show(.newSession) },
            ])
        }

        private func isExpanded(_ owner: SessionOwner) -> Binding<Bool> {
            Binding(get: { !collapsed.contains(owner) }, set: { expanded in
                if expanded { collapsed.remove(owner) } else { collapsed.insert(owner) }
            })
        }

        /// ⌘1…⌘8 go to that session, ⌘9 to the last.
        static func shortcut(of route: Route, among open: [Route]) -> String? {
            guard let index = open.firstIndex(of: route) else { return nil }
            if index < 8 { return "⌘\(index + 1)" }
            return index == open.count - 1 ? "⌘9" : nil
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
                Place(route: .servers, title: "Servers", systemImage: "server.rack", detail: count(store.machineCount)),
                Place(route: .identities, title: "Identities", systemImage: "person.badge.key", detail: count(store.identityCount)),
                Place(route: .snippets, title: "Snippets", systemImage: "chevron.left.forwardslash.chevron.right", detail: count(store.snippetCount)),
                Place(
                    route: .portForward, title: "Port Forward", systemImage: "arrow.left.arrow.right",
                    detail: running > 0 ? String(localized: "\(running) on") : count(store.portForwardCount)
                ),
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
                                    .foregroundStyle(.rxAccent)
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
                                    .foregroundStyle(.rxAccent)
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
                            .frame(height: 28)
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
                .fontWeight(isSelected ? .semibold : nil)
                .contentShape(Rectangle())
                .background(
                    isSelected ? Color.rxRowSelected : isHovered || configuration.isPressed ? .rxRowHover : .clear,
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
                        Label {
                            Text(title)
                                .foregroundStyle(needsAttention ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        } icon: {
                            Image(systemName: systemImage)
                                .foregroundStyle(needsAttention ? .orange : .rxAccent)
                        }
                        .font(.subheadline)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    }
                    .buttonStyle(SidebarButtonStyle(isSelected: false))
                    .help(sync.statusText)
                    Button { AppRouter.shared.openSettings() } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(.rxAccent)
                            .frame(width: 28, height: 26)
                    }
                    .buttonStyle(SidebarButtonStyle(isSelected: false))
                    .help(.settings)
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

    // MARK: - Undo

    /// The terminal closed last, for as long as it can be taken back. The
    /// sidebar shows it; the page does while the sidebar is hidden.
    struct ClosedTerminalNotice: View {
        @ObservedObject private var terminals = TerminalManager.shared

        var body: some View {
            Group {
                if let closed = terminals.closedLast?.context {
                    let title = closed.tabTitle
                    HStack(spacing: RX.Space.s2) {
                        // One line is too short for it in the sidebar.
                        Text("Closed “\(title)”")
                            .lineLimit(2)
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
