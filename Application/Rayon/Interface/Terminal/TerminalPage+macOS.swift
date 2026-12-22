//
//  TerminalPage+macOS.swift
//  Rayon
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import RayonTerminal
    import MachineStatusView
    import SwiftUI
    import UniformTypeIdentifiers

    @MainActor
    @Observable
    final class TerminalPageModel {
        var showSearch = false
        var searchQuery = ""
        var searchFocusRequest = 0
        var showSnippetDrawer = false
        /// The terminal whose name is being typed in the sidebar.
        var renaming: TerminalContext.ID?
        /// The terminal being dragged, from the sidebar or the tab strip, to
        /// reorder it or to split the terminal it is dropped on.
        var draggedTabID: TerminalContext.ID?

        func triggerFind() {
            if showSearch {
                searchFocusRequest &+= 1
            } else {
                withAnimation(.rxQuick) { showSearch = true }
                searchFocusRequest &+= 1
            }
        }

        func toggleFind() {
            withAnimation(.rxQuick) { showSearch.toggle() }
            if showSearch { searchFocusRequest &+= 1 }
        }

        func toggleSnippets() {
            withAnimation(.rxMove) { showSnippetDrawer.toggle() }
        }
    }

    struct TerminalRouteChrome: View {
        @ObservedObject var context: TerminalContext
        let model: TerminalPageModel
        @AppSetting(AppSettings.terminalFontSize) private var fontSize

        var body: some View {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .focusedSceneValue(\.terminalCommands, commands)
        }

        private var commands: TerminalCommandActions {
            TerminalCommandActions(
                find: { model.triggerFind() },
                splitRight: { TerminalPage.split(context, .horizontal) },
                splitDown: { TerminalPage.split(context, .vertical) },
                splitWithServer: { TerminalPage.splitWithServer(context: context) },
                adjustFontSize: { Self.setFontSize(fontSize + $0, for: context) },
                resetFontSize: { Self.setFontSize(AppSettings.terminalFontSize.defaultValue, for: context) },
                rename: { model.renaming = context.id }
            )
        }

        static func setFontSize(_ size: Int, for context: TerminalContext) {
            let next = min(30, max(4, size))
            guard next != AppSettings.terminalFontSize.value else { return }
            AppSettings.terminalFontSize.set(next)
            for pane in TerminalManager.shared.visiblePanes(for: context) {
                pane.termInterface.setTerminalFontSize(with: next)
            }
        }
    }

    struct TerminalPage: View {
        @ObservedObject var context: TerminalContext
        @Bindable var model: TerminalPageModel
        /// The sidebar that lists the terminals is hidden.
        let isSidebarHidden: Bool
        @ObservedObject var terminals = TerminalManager.shared
        @Environment(\.isPageVisible) private var isPageVisible
        @AppSetting(AppSettings.terminalTabPlacement) private var tabPlacement

        @State private var activeSnapZone: TerminalSnapZone?
        @State private var surfaceGeoSize: CGSize = .init(width: 800, height: 500)
        @FocusState private var searchFieldFocused: Bool

        private var currentSplitGroup: TerminalManager.SplitGroup? {
            terminals.splitGroup(containing: context.id)
        }

        private var visiblePanes: [TerminalContext] { visiblePanes(for: context) }

        private func visiblePanes(for focused: TerminalContext) -> [TerminalContext] {
            terminals.visiblePanes(for: focused)
        }

        /// The tab the router shows now. `onChange` actions can run with the
        /// previous body's `context`, which would hide the tab just opened.
        private var routedContext: TerminalContext {
            if case let .terminal(id) = AppRouter.shared.route,
               let routed = terminals.sessionContexts.first(where: { $0.id == id })
            {
                return routed
            }
            return context
        }

        private var splitOrientation: TerminalManager.SplitOrientation {
            currentSplitGroup?.orientation ?? .horizontal
        }

        private var showsTabStrip: Bool {
            (isSidebarHidden || tabPlacement == .aboveTerminal) && context.tabSiblings.count > 1
        }

        var body: some View {
            VStack(spacing: 0) {
                if showsTabStrip {
                    HStack(spacing: RX.Space.s2) {
                        SessionTabs(current: context, page: model)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, RX.Space.s3)
                    .padding(.bottom, RX.Space.s2)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                HStack(spacing: RX.Space.s3) {
                    VStack(spacing: RX.Space.s2) {
                        if model.showSearch {
                            TerminalFindBar(
                                context: context,
                                query: $model.searchQuery,
                                isPresented: $model.showSearch,
                                focusTrigger: $searchFieldFocused,
                                onDismissRestoreFocus: { syncActivePanes() }
                            )
                            .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                        GeometryReader { geo in
                            ZStack {
                                splitSurfaceContainer
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                if let zone = activeSnapZone {
                                    TerminalSnapPreviewOverlay(zone: zone, containerSize: geo.size)
                                        .allowsHitTesting(false)
                                }
                            }
                            .onAppear { surfaceGeoSize = geo.size }
                            .onChange(of: geo.size) { surfaceGeoSize = $0 }
                            .onDrop(
                                of: [UTType.text],
                                delegate: TerminalSnapDropDelegate(
                                    containerSize: surfaceGeoSize,
                                    draggedTabID: $model.draggedTabID,
                                    activeSnapZone: $activeSnapZone,
                                    onPerformSnap: { droppedID, zone in
                                        applySnapDrop(droppedID: droppedID, zone: zone)
                                    }
                                )
                            )
                        }
                    }

                    if model.showSnippetDrawer {
                        TerminalSnippetPanel(
                            context: context,
                            onOpenSnippetsManager: { AppRouter.shared.route = .snippets },
                            onClose: { withAnimation(.rxMove) { model.showSnippetDrawer = false } }
                        )
                        .frame(width: 260)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, RX.Space.s3)
                .padding(.bottom, RX.Space.s3)
            }
            .padding(.top, RX.Space.s1)
            .animation(.rxMove, value: showsTabStrip)
            .onAppear {
                syncActivePanes()
            }
            .onChange(of: isPageVisible) { _, _ in
                syncActivePanes()
            }
            .onChange(of: model.searchFocusRequest) { _, _ in
                if isPageVisible, model.showSearch {
                    searchFieldFocused = true
                }
            }
            // The capture is the tab before the change: SwiftUI runs the
            // previous body's action.
            .onChange(of: context.id) { [context] _ in
                syncActivePanes()
                moveSearch(from: context)
            }
            .onChange(of: terminals.splitGroups) { _ in
                syncActivePanes()
            }
            // Off screen, the terminals stop drawing; their sessions go on.
            .onDisappear {
                for pane in visiblePanes { pane.setShown(false, focus: false) }
            }
        }

        private func syncActivePanes() {
            guard isPageVisible else {
                for session in terminals.sessionContexts {
                    session.setShown(false, focus: false)
                }
                return
            }
            let focused = routedContext
            let panes = visiblePanes(for: focused)
            let visibleIDs = Set(panes.map(\.id))
            for session in terminals.sessionContexts where !visibleIDs.contains(session.id) {
                session.setShown(false, focus: false)
            }
            for pane in panes where pane.id != focused.id {
                pane.setShown(true, focus: false)
            }
            // Activate the focused pane with keyboard firstResponder.
            focused.setShown(true, focus: !model.showSearch || !searchFieldFocused)
        }

        static func openAnotherTab(for context: TerminalContext) {
            switch context.remoteType {
            case .machine:
                AppRouter.shared.openTerminal(machine: context.machine.id, another: true)
            case .command:
                if let command = context.command {
                    AppRouter.shared.openTerminal(command: command)
                }
            case .local:
                AppRouter.shared.openLocalTerminal(another: true)
            }
        }

        /// Opens another terminal to the same host in a split with `context`.
        static func split(_ context: TerminalContext, _ orientation: TerminalManager.SplitOrientation) {
            switch context.remoteType {
            case .machine:
                openAndJoin(machine: context.machine.id, anchorID: context.id, orientation: orientation)
            case .command:
                if let command = context.command {
                    join(TerminalManager.shared.createSession(withCommand: command).id, anchorID: context.id, orientation: orientation)
                }
            case .local:
                join(TerminalManager.shared.createLocalSession().id, anchorID: context.id, orientation: orientation)
            }
        }

        /// Picks a terminal from any server, open or new, and shows it in the
        /// split with this one.
        static func splitWithServer(context: TerminalContext) {
            let anchorID = context.id
            let current = context
            AppRouter.shared.present { dismiss in
                SplitWithServerSheet(current: current) { choice in
                    dismiss()
                    switch choice {
                    case let .tab(id):
                        join(id, anchorID: anchorID, orientation: nil)
                    case let .server(machineID):
                        // After this sheet has gone, so a UU Remote device's
                        // session picker opens on the window, not on this sheet.
                        Task { @MainActor in
                            openAndJoin(machine: machineID, anchorID: anchorID, orientation: nil)
                        }
                    case .local:
                        join(TerminalManager.shared.createLocalSession().id, anchorID: anchorID, orientation: nil)
                    case nil:
                        break
                    }
                }
            }
        }

        /// Opens another terminal to a saved server, asking first which session
        /// to resume on a UU Remote device, and joins it to `anchorID`'s split.
        private static func openAndJoin(
            machine machineID: RDMachine.ID,
            anchorID: TerminalContext.ID,
            orientation: TerminalManager.SplitOrientation?
        ) {
            guard let machine = RayonStore.shared.machine(machineID) else { return }
            let open = { (resuming: UInt32?) in
                TerminalManager.shared.createSession(withMachineObject: machine, force: true, resuming: resuming) { created in
                    join(created.id, anchorID: anchorID, orientation: orientation)
                }
            }
            guard machine.isUURemoteDevice else {
                open(nil)
                return
            }
            AppRouter.shared.present { dismiss in
                UURemoteSessionPickerSheet(machine: machine) { choice in
                    dismiss()
                    switch choice {
                    case .new: open(nil)
                    case let .resume(sessionID): open(sessionID)
                    case nil: break
                    }
                }
            }
        }

        /// Shows `newID` in the split with `anchorID`, in front, laid out as
        /// `orientation`, or as a tab from another server joins (nil).
        private static func join(
            _ newID: TerminalContext.ID,
            anchorID: TerminalContext.ID,
            orientation: TerminalManager.SplitOrientation?
        ) {
            let manager = TerminalManager.shared
            let layout = orientation ?? manager.layoutForJoining(anchorID)
            withAnimation(.rxMove) {
                manager.groupSessions(anchorID: anchorID, newID: newID, orientation: layout)
                AppRouter.shared.route = .terminal(newID)
            }
        }

        private func applySnapDrop(droppedID: TerminalContext.ID, zone: TerminalSnapZone) {
            withAnimation(.rxMove) {
                if let shown = terminals.applySnap(droppedID: droppedID, onto: context, zone: zone) {
                    AppRouter.shared.route = .terminal(shown)
                }
            }
        }

        @ViewBuilder private var splitSurfaceContainer: some View {
            let panes = visiblePanes
            if panes.count == 1, let single = panes.first {
                TerminalPane(context: single, split: nil, isFocused: true)
            } else if splitOrientation == .grid {
                // Rows stacked, panes side by side in each: both dividers drag.
                let rows = SplitGrid.rows(panes)
                VSplitView {
                    ForEach(rows, id: \.first?.id) { row in
                        HSplitView {
                            ForEach(row) { pane in
                                card(pane, of: panes)
                                    .padding(.leading, pane == row.first ? 0 : Self.gap)
                                    .padding(.trailing, pane == row.last ? 0 : Self.gap)
                                    .frame(minWidth: 200, maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                            }
                        }
                        .padding(.top, row.first == panes.first ? 0 : Self.gap)
                        .padding(.bottom, row.last == panes.last ? 0 : Self.gap)
                    }
                }
            } else if splitOrientation == .horizontal {
                HSplitView {
                    ForEach(panes) { pane in
                        card(pane, of: panes)
                            .padding(.leading, pane == panes.first ? 0 : Self.gap)
                            .padding(.trailing, pane == panes.last ? 0 : Self.gap)
                            .frame(minWidth: 200, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                VSplitView {
                    ForEach(panes) { pane in
                        card(pane, of: panes)
                            .padding(.top, pane == panes.first ? 0 : Self.gap)
                            .padding(.bottom, pane == panes.last ? 0 : Self.gap)
                            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                    }
                }
            }
        }

        /// Half of what is between two panes: the divider runs in its middle.
        private static let gap: CGFloat = 4

        private func card(_ pane: TerminalContext, of panes: [TerminalContext]) -> some View {
            TerminalPane(
                context: pane,
                split: .init(
                    orientation: splitOrientation,
                    spansServers: terminals.splitSpansServers(context),
                    isLast: pane == panes.last
                ),
                isFocused: pane.id == context.id
            )
        }

        /// The find bar searches the pane in focus: the pane left drops its
        /// highlights and the pane focused takes the query.
        private func moveSearch(from previous: TerminalContext) {
            let current = routedContext
            guard model.showSearch, previous.id != current.id else { return }
            previous.termInterface.endSearch()
            current.termInterface.search(model.searchQuery)
        }
    }

    struct SessionTabs: View {
        @ObservedObject var current: TerminalContext
        @Bindable var page: TerminalPageModel
        @ObservedObject var terminals = TerminalManager.shared

        private var siblings: [TerminalContext] { current.tabSiblings }

        /// Clusters adjacent tabs that belong to the same `SplitGroup` into one
        /// visual pill container so it's immediately clear which tabs are split together.
        private var clusters: [TerminalManager.TabCluster] {
            terminals.tabClusters(for: current)
        }

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            let totalCount = siblings.count
                            ForEach(clusters) { cluster in
                                if let group = cluster.group {
                                    groupedClusterView(group: group, items: cluster.items, totalCount: totalCount)
                                } else if let single = cluster.items.first {
                                    tabItemView(index: single.index, context: single.context, totalCount: totalCount, inSplitGroup: false)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                        .animation(.rxMove, value: siblings.map(\.id))
                    }
                    .onAppear { reader.scrollTo(current.id) }
                    .onChange(of: current.id) { id in withAnimation(.rxMove) { reader.scrollTo(id) } }
                    .onChange(of: siblings.count) { _ in withAnimation(.rxMove) { reader.scrollTo(current.id) } }
                }
                Button {
                    switch current.remoteType {
                    case .machine:
                        AppRouter.shared.openTerminal(machine: current.machine.id, another: true)
                    case .command:
                        if let command = current.command {
                            AppRouter.shared.openTerminal(command: command)
                        }
                    case .local:
                        AppRouter.shared.openLocalTerminal(another: true)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.rxInkSecondary)
                .help("New Terminal (⌘T)")
                .accessibilityLabel("New Terminal")
            }
        }

        @ViewBuilder
        private func groupedClusterView(
            group: TerminalManager.SplitGroup,
            items: [(index: Int, context: TerminalContext)],
            totalCount: Int
        ) -> some View {
            let isActiveGroup = items.contains { $0.context.id == current.id }
            HStack(spacing: 2) {
                // Split group badge: shows orientation icon + pane count, click to toggle H/V, context menu to ungroup
                Button {
                    if let firstID = items.first?.context.id {
                        withAnimation(.rxMove) {
                            terminals.setSplitOrientation(for: firstID, orientation: group.orientation.next)
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: group.orientation.systemImage + ".fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text("\(items.count)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                    }
                    .foregroundStyle(isActiveGroup ? Color.rxInk : Color.rxInkSecondary)
                    .padding(.horizontal, 6)
                    .frame(height: 22)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(isActiveGroup ? 0.12 : 0.08))
                    )
                }
                .buttonStyle(.plain)
                .help("Split group (\(items.count) panes) · Click to lay out as \(group.orientation.next.title)")
                .padding(.leading, 3)

                ForEach(items, id: \.context.id) { item in
                    tabItemView(index: item.index, context: item.context, totalCount: totalCount, inSplitGroup: true)
                }
            }
            .padding(2)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.rxHairline, lineWidth: 1)
            )
        }

        @ViewBuilder
        private func tabItemView(index: Int, context: TerminalContext, totalCount: Int, inSplitGroup: Bool) -> some View {
            let isVisibleInSplit = terminals.splitGroup(containing: current.id)?.memberIDs.contains(context.id) == true
            SessionTab(
                context: context,
                current: current,
                page: page,
                selected: context.id == current.id,
                visibleInSplit: isVisibleInSplit && context.id != current.id,
                inSplitGroup: inSplitGroup,
                number: totalCount > 1 ? index + 1 : nil,
                shortcut: totalCount > 1 ? Self.shortcut(index: index, count: totalCount) : nil
            )
            .id(context.id)
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
            .onDrag {
                page.draggedTabID = context.id
                return NSItemProvider(object: context.id.uuidString as NSString)
            }
            .onDrop(
                of: [UTType.text],
                delegate: TerminalTabDropDelegate(
                    targetID: context.id,
                    draggedID: $page.draggedTabID
                )
            )
        }
    }

    extension SessionTabs {
        static func shortcut(index: Int, count: Int) -> String? {
            if index < 8 { return "⌘\(index + 1)" }
            return index == count - 1 ? "⌘9" : nil
        }
    }

    private struct SessionTab: View {
        private static let closeGlyphSize: CGFloat = 9

        @ObservedObject var context: TerminalContext
        let current: TerminalContext
        let page: TerminalPageModel
        let selected: Bool
        var visibleInSplit = false
        var inSplitGroup = false
        let number: Int?
        var shortcut: String?

        private var title: String { context.tabTitle(number: number) }
        @State private var hovered = false

        var body: some View {
            HStack(spacing: 4) {
                Button {
                    AppRouter.shared.route = .terminal(context.id)
                } label: {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 12, weight: selected ? .semibold : (visibleInSplit ? .medium : .regular)))
                            .foregroundStyle(selected || visibleInSplit ? Color.rxInk : Color.rxInkSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: 160)
                        if let shortcut {
                            Text(shortcut)
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.rxInkTertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])

                Button {
                    TerminalSessionActions.close(context)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: Self.closeGlyphSize, weight: .bold))
                        .foregroundStyle(.rxInkSecondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .opacity(selected || visibleInSplit || hovered ? 1 : 0)
                .animation(.rxQuick, value: hovered)
                .animation(.rxQuick, value: selected)
                .accessibilityLabel("Close \(title)")
            }
            .frame(height: inSplitGroup ? RX.controlHeight - 4 : RX.controlHeight)
            .background {
                Capsule()
                    .fill(
                        selected
                            ? Color.primary.opacity(0.14)
                            : (visibleInSplit ? Color.primary.opacity(0.08) : (hovered ? Color.primary.opacity(0.06) : Color.clear))
                    )
                    .animation(.rxQuick, value: selected)
                    .animation(.rxQuick, value: hovered)
            }
            .onHover { hovered = $0 }
            .contextMenu { TerminalMenu(context: context, front: current, page: page) }
        }
    }

    extension TerminalSessionActions {
        /// Nothing to ask: its session can be taken back for a while.
        @MainActor
        static func close(_ context: TerminalContext) {
            withAnimation(.rxMove) { TerminalManager.shared.closeWithUndo(context.id) }
        }
    }

#endif
