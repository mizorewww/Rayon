//
//  TerminalView+iOS.swift
//  Rayon
//
//  Created by Lakr Aream on 2022/3/2.
//
//  A server's terminals, as on the Mac: tabs (grouped into pills when split
//  together, dragged to reorder), find in scrollback, snippets, and a status
//  line. Where the screen is wide enough (iPad) split tabs show side by side
//  or stacked, and a tab dragged onto the terminal snaps to the side it is
//  dropped on; on a narrow screen only the tab in front shows.
//

#if os(iOS)
    import RayonModule
    import RayonTerminal
    import MachineStatusView
    import SwiftUI
    import UniformTypeIdentifiers

    struct TerminalView: View {
        @ObservedObject var context: TerminalContext

        @State var interfaceToken = UUID()

        @AppSetting(AppSettings.terminalFontSize) private var fontSize
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @ObservedObject var terminals = TerminalManager.shared

        @Environment(\.dismiss) private var dismiss
        @Environment(\.inServerWorkspace) private var inServerWorkspace
        @Environment(\.verticalSizeClass) private var verticalSizeClass

        /// The tab in front; `context` until another tab is chosen.
        @State private var focusedID: TerminalContext.ID?
        /// The tabs of this screen as last seen, to pick a neighbour when the
        /// tab in front closes.
        @State private var lastSiblingIDs: [TerminalContext.ID] = []
        @State private var draggedTabID: TerminalContext.ID?
        @State private var activeSnapZone: TerminalSnapZone?
        @State private var pageWidth: CGFloat = 400
        @State private var showSearch = false
        @FocusState private var isSearchFocused: Bool
        @State private var searchQuery = ""
        @State private var showSnippets = false
        /// A shortcut changes the tab in front, which is typed into next.
        @State private var takesKeyboard = false
        /// The terminal had the keyboard before the find bar or the snippets
        /// took it, and has it again when they close.
        @State private var returnsKeyboard = false

        /// Below this width only the tab in front shows, and splits are not offered.
        private static let splitMinimumWidth: CGFloat = 600

        private var focused: TerminalContext {
            if let focusedID, let found = terminals.sessionContexts.first(where: { $0.id == focusedID }) {
                return found
            }
            return context
        }

        /// With its host's address only while addresses are shown.
        private var title: String {
            if redaction == .none { return focused.navigationTitle }
            return focused.hostName(shownBy: redaction) ?? String(localized: "Terminal")
        }

        private var siblings: [TerminalContext] { focused.tabSiblings }

        /// By the whole page: the snippets beside the terminal, which show only
        /// here, make the terminal itself narrower.
        private var canSplit: Bool { pageWidth >= Self.splitMinimumWidth }

        private var panes: [TerminalContext] {
            canSplit ? terminals.visiblePanes(for: focused) : [focused]
        }

        private var splitOrientation: TerminalManager.SplitOrientation {
            terminals.splitGroup(containing: focused.id)?.orientation ?? .horizontal
        }

        var body: some View {
            VStack(spacing: 0) {
                if siblings.count > 1 {
                    TerminalTabStrip(
                        current: focused,
                        draggedTabID: $draggedTabID,
                        canSplit: canSplit,
                        select: { focus($0) },
                        newTab: { openAnotherTab() }
                    )
                    .padding(.horizontal, RX.Space.s3)
                    .padding(.vertical, RX.Space.s1)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                HStack(spacing: RX.Space.s3) {
                    VStack(spacing: 0) {
                        if showSearch {
                            TerminalFindBar(
                                context: focused,
                                query: $searchQuery,
                                isPresented: $showSearch,
                                focusTrigger: $isSearchFocused
                            )
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                        canvas
                    }
                    .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                    .animation(.rxMove, value: focused.closed && panes.count == 1)
                    if showSnippets, canSplit {
                        TerminalSnippetPanel(context: focused) {
                            withAnimation(.rxMove) { showSnippets = false }
                        }
                        .frame(width: 280)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, canSplit ? RX.Space.s3 : 2)
                // An iPhone held sideways has no line to spare.
                if verticalSizeClass != .compact {
                    TerminalStatusBar(context: focused)
                        .padding(.horizontal, RX.Space.s3)
                }
            }
            .animation(.rxMove, value: siblings.count > 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
            .background(RXBackdrop().ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .focusedSceneValue(\.terminalCommands, commands)
            .sheet(isPresented: Binding(get: { showSnippets && !canSplit }, set: { showSnippets = $0 })) {
                NavigationStack {
                    TerminalSnippetPanel(context: focused, inSheet: true) {
                        showSnippets = false
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .onAppear {
                if focusedID == nil { focusedID = context.id }
                lastSiblingIDs = siblings.map(\.id)
                claimPanes()
            }
            .onDisappear {
                TerminalFocus.shared.remove(screen: interfaceToken)
            }
            // The capture is the focus before the change: SwiftUI runs the
            // previous body's action.
            .onChange(of: focusedID) { [focusedID] _ in
                claimPanes()
                moveSearch(from: focusedID)
            }
            .onChange(of: showSearch) { passKeyboard(opened: $0, besideAnother: showSnippets) }
            .onChange(of: showSnippets) { passKeyboard(opened: $0, besideAnother: showSearch) }
            .onChange(of: terminals.splitGroups) { _ in claimPanes() }
            .onChange(of: canSplit) { _ in claimPanes() }
            .onChange(of: terminals.sessionContexts.map(\.id)) { ids in
                sessionsChanged(ids)
            }
            .onReceive(TerminalFocus.shared.requests) { id in
                guard id != focusedID, siblings.contains(where: { $0.id == id }) else { return }
                focus(id)
            }
        }

        // MARK: - Canvas

        private var canvas: some View {
            GeometryReader { geo in
                ZStack {
                    splitSurfaces
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let zone = activeSnapZone {
                        TerminalSnapPreviewOverlay(zone: zone, containerSize: geo.size)
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(
                    of: [.rayonTerminal],
                    delegate: TerminalSnapDropDelegate(
                        containerSize: geo.size,
                        enabled: canSplit,
                        draggedTabID: $draggedTabID,
                        activeSnapZone: $activeSnapZone
                    ) { droppedID, zone in
                        withAnimation(.rxMove) {
                            if let shown = terminals.applySnap(droppedID: droppedID, onto: focused, zone: zone) {
                                focus(shown)
                            }
                        }
                    }
                )
            }
        }

        @ViewBuilder private var splitSurfaces: some View {
            let panes = panes
            if panes.count == 1, let single = panes.first {
                paneSurface(for: single, showHeader: false, totalPanes: 1, index: 0)
            } else if splitOrientation == .grid {
                VStack(spacing: 1) {
                    ForEach(SplitGrid.rows(Array(panes.enumerated())), id: \.first?.element.id) { row in
                        HStack(spacing: 1) {
                            ForEach(row, id: \.element.id) { index, pane in
                                paneSurface(for: pane, showHeader: true, totalPanes: panes.count, index: index)
                            }
                        }
                    }
                }
                .background(Color.rxHairline)
            } else if splitOrientation == .horizontal {
                HStack(spacing: 1) {
                    ForEach(Array(panes.enumerated()), id: \.element.id) { index, pane in
                        paneSurface(for: pane, showHeader: true, totalPanes: panes.count, index: index)
                    }
                }
                .background(Color.rxHairline)
            } else {
                VStack(spacing: 1) {
                    ForEach(Array(panes.enumerated()), id: \.element.id) { index, pane in
                        paneSurface(for: pane, showHeader: true, totalPanes: panes.count, index: index)
                    }
                }
                .background(Color.rxHairline)
            }
        }

        @ViewBuilder private func paneSurface(for pane: TerminalContext, showHeader: Bool, totalPanes: Int, index: Int) -> some View {
            let isFocused = pane.id == focused.id
            VStack(spacing: 0) {
                if showHeader {
                    TerminalPaneHeader(
                        pane: pane,
                        index: index,
                        isFocused: isFocused,
                        isLast: index == totalPanes - 1,
                        orientation: splitOrientation,
                        focus: { focus(pane.id) },
                        detach: {
                            withAnimation(.rxMove) {
                                terminals.ungroupSession(pane.id)
                            }
                        },
                        close: { close(pane) }
                    )
                }
                TerminalPaneSurface(pane: pane, token: interfaceToken, fontSize: fontSize, isFocused: isFocused, compact: !canSplit)
                    .id(pane.id)
                    .simultaneousGesture(TapGesture().onEnded {
                        if focusedID != pane.id { focus(pane.id) }
                    })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.rxSurface)
            .overlay(
                Rectangle()
                    .strokeBorder(showHeader && isFocused ? Color.rxAccent.opacity(0.45) : Color.clear, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }

        /// The find bar searches the pane in focus: the pane left drops its
        /// highlights and the pane focused takes the query.
        private func moveSearch(from previousID: TerminalContext.ID?) {
            guard showSearch, previousID != focused.id else { return }
            terminals.sessionContexts.first { $0.id == previousID }?.termInterface.endSearch()
            focused.termInterface.search(searchQuery)
        }

        // MARK: - Toolbar

        @ToolbarContentBuilder private var toolbar: some ToolbarContent {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    withAnimation(.rxQuick) { showSearch.toggle() }
                } label: {
                    Label("Find in Terminal", systemImage: "magnifyingglass")
                }
                Menu {
                    Section {
                        Button { openAnotherTab() } label: {
                            Label("New Terminal Tab", systemImage: "plus")
                        }
                        .disabled(focused.remoteType == .local)
                        if canSplit {
                            Button { split(.horizontal) } label: {
                                Label("Split Right", systemImage: "rectangle.split.2x1")
                            }
                            Button { split(.vertical) } label: {
                                Label("Split Down", systemImage: "rectangle.split.1x2")
                            }
                        }
                    }
                    Section {
                        Button {
                            withAnimation(.rxMove) { showSnippets.toggle() }
                        } label: {
                            Label("Snippets", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        Button { adjustFontSize(-1) } label: {
                            Label("Smaller Text", systemImage: "textformat.size.smaller")
                        }
                        .disabled(fontSize <= 4)
                        Button { adjustFontSize(1) } label: {
                            Label("Larger Text", systemImage: "textformat.size.larger")
                        }
                        .disabled(fontSize >= 30)
                    }
                    Section {
                        Button(role: .destructive) { close(focused) } label: {
                            Label("Close Tab", systemImage: "xmark")
                        }
                        .destructiveIcon()
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }

        // MARK: - Actions

        private func focus(_ id: TerminalContext.ID) {
            focusedID = id
        }

        private func passKeyboard(opened: Bool, besideAnother: Bool) {
            if opened {
                returnsKeyboard = focused.termInterface.hasKeyboard || (besideAnother && returnsKeyboard)
            } else if returnsKeyboard {
                focused.termInterface.takeKeyboard()
            }
        }

        /// Takes the panes on screen for this view, and tells the terminals that
        /// are not shown to stop drawing.
        private func claimPanes() {
            let shown = panes
            let shownIDs = Set(shown.map(\.id))
            for sibling in siblings where !shownIDs.contains(sibling.id) {
                sibling.setShown(false, focus: false)
            }
            for pane in shown {
                pane.interfaceToken = interfaceToken
                pane.setShown(true, focus: pane.id == focused.id)
            }
            // Not before the neighbour of a closed tab is in front.
            if takesKeyboard, focusedID == focused.id {
                takesKeyboard = false
                focused.termInterface.takeKeyboard()
            }
            TerminalFocus.shared.show(focused.id, on: interfaceToken)
            SessionNavigation.shared.terminalFront[focused.tabGroupKey] = focused.id
        }

        private func sessionsChanged(_ ids: [TerminalContext.ID]) {
            let alive = Set(ids)
            defer { lastSiblingIDs = siblings.map(\.id).filter(alive.contains) }
            guard let focusedID, !alive.contains(focusedID) else { return }
            // The tab in front closed: show its neighbour, or leave.
            let previous = lastSiblingIDs
            if let index = previous.firstIndex(of: focusedID) {
                let after = previous[(index + 1)...].first(where: alive.contains)
                let before = previous[..<index].last(where: alive.contains)
                if let next = after ?? before {
                    self.focusedID = next
                    return
                }
            }
            // On a server's page, the page stays for its other tools.
            if !alive.contains(context.id), !inServerWorkspace { dismiss() }
        }

        /// The Terminal menu's actions, for an iPad's hardware keyboard.
        private var commands: TerminalCommandActions {
            TerminalCommandActions(
                find: { withAnimation(.rxQuick) { showSearch.toggle() } },
                splitRight: canSplit ? { takesKeyboard = true; split(.horizontal) } : nil,
                splitDown: canSplit ? { takesKeyboard = true; split(.vertical) } : nil,
                tabCount: siblings.count,
                selectTab: { index in
                    let list = siblings
                    guard list.indices.contains(index), list[index].id != focused.id else { return }
                    takesKeyboard = true
                    focus(list[index].id)
                },
                cycleTab: { takesKeyboard = true; cycleTab($0) },
                newTab: { takesKeyboard = true; openAnotherTab() },
                closeTab: { takesKeyboard = true; close(focused) },
                adjustFontSize: { adjustFontSize($0) }
            )
        }

        private func adjustFontSize(_ delta: Int) {
            let next = min(30, max(4, fontSize + delta))
            guard next != fontSize else { return }
            fontSize = next
            for pane in panes { pane.termInterface.setTerminalFontSize(with: next) }
        }

        private func openAnotherTab() {
            TerminalManager.shared.openAnotherTab(like: focused) { created in
                focus(created.id)
            }
        }

        private func split(_ orientation: TerminalManager.SplitOrientation) {
            guard canSplit else { return }
            let anchor = focused
            let members = Set(terminals.splitGroup(containing: anchor.id)?.memberIDs ?? [anchor.id])
            // Another tab of this server not split with anything joins first.
            if let ungrouped = anchor.tabSiblings.first(where: {
                !members.contains($0.id) && terminals.splitGroup(containing: $0.id) == nil
            }) {
                withAnimation(.rxMove) {
                    terminals.groupSessions(anchorID: anchor.id, newID: ungrouped.id, orientation: orientation)
                    focus(ungrouped.id)
                }
                return
            }
            TerminalManager.shared.openAnotherTab(like: anchor) { created in
                withAnimation(.rxMove) {
                    TerminalManager.shared.groupSessions(anchorID: anchor.id, newID: created.id, orientation: orientation)
                    focus(created.id)
                }
            }
        }

        private func close(_ pane: TerminalContext) {
            TerminalSessionActions.close(pane)
        }

        private func cycleTab(_ delta: Int) {
            let list = siblings
            guard list.count > 1, let index = list.firstIndex(where: { $0.id == focused.id }) else { return }
            focus(list[(index + delta + list.count) % list.count].id)
        }
    }

    // MARK: - Pane

    /// One terminal surface, shown only by the screen that claimed it last: the
    /// same native view cannot be in two places.
    private struct TerminalPaneSurface: View {
        @ObservedObject var pane: TerminalContext
        let token: UUID
        let fontSize: Int
        let isFocused: Bool
        let compact: Bool

        var body: some View {
            VStack(spacing: 0) {
                // Nothing runs there any more that a resize could redraw, and
                // over it the card would hide what it says.
                if pane.closed { TerminalConnectionBanner(target: pane) }
                terminal
                    .overlay(alignment: .top) {
                        if !pane.closed { TerminalConnectionBanner(target: pane) }
                    }
            }
        }

        @ViewBuilder private var terminal: some View {
            if pane.interfaceToken == token {
                pane.termInterface
                    .onAppear {
                        pane.termInterface.setTerminalFontSize(with: fontSize, preferConfigured: true)
                        pane.setShown(true, focus: isFocused)
                    }
                    .onChange(of: isFocused) { focused in
                        pane.setShown(true, focus: focused)
                    }
                    .padding(compact ? 2 : 6)
            } else {
                ContentUnavailableView(
                    "Terminal moved to another window",
                    systemImage: "macwindow",
                    description: Text("This session is open in another window.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// Above each pane of a split: which pane, the orientation switch (on the
    /// last pane), Detach and Close.
    private struct TerminalPaneHeader: View {
        @ObservedObject var pane: TerminalContext
        let index: Int
        let isFocused: Bool
        let isLast: Bool
        let orientation: TerminalManager.SplitOrientation
        let focus: () -> Void
        let detach: () -> Void
        let close: () -> Void

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: RX.Space.s3) {
                    Circle()
                        .fill(isFocused ? Color.rxAccent : Color.rxInkTertiary.opacity(0.4))
                        .frame(width: 7, height: 7)
                    Text("Pane \(index + 1) · \(pane.tabTitle)")
                        .font(.caption.weight(isFocused ? .semibold : .medium))
                        .foregroundStyle(isFocused ? Color.rxInk : Color.rxInkSecondary)
                        .lineLimit(1)
                    Spacer()
                    if isLast {
                        Button {
                            withAnimation(.rxMove) {
                                TerminalManager.shared.setSplitOrientation(for: pane.id, orientation: orientation.next)
                            }
                        } label: {
                            Image(systemName: orientation.next.systemImage)
                        }
                        .accessibilityLabel("Lay out as \(orientation.next.title)")
                    }
                    Button(action: detach) {
                        Image(systemName: "rectangle.on.rectangle.slash")
                    }
                    .accessibilityLabel("Detach from split group (keep tab open)")
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                    }
                    .accessibilityLabel("Close this terminal pane")
                }
                .font(.footnote)
                .buttonStyle(.plain)
                .foregroundStyle(.rxInkSecondary)
                .padding(.horizontal, RX.Space.s3)
                .frame(height: 32)
                .background(isFocused ? Color.rxAccent.opacity(0.10) : Color.rxSurface)
                .contentShape(Rectangle())
                .onTapGesture(perform: focus)
                Hairline()
            }
        }
    }

#endif
