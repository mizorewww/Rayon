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

    struct TerminalLeadingToolbar: View {
        @ObservedObject var context: TerminalContext
        let model: TerminalPageModel

        var body: some View {
            HStack(spacing: 4) {
                ToolbarActionGroup(items: [
                    ToolbarGroupItem("New Terminal Tab", systemImage: "plus") {
                        TerminalPage.openAnotherTab(for: context)
                    },
                    ToolbarGroupItem("Split Right (⌘D)", systemImage: "rectangle.split.2x1") {
                        TerminalPage.splitWithNewOrExisting(context: context, orientation: .horizontal)
                    },
                    ToolbarGroupItem("Split Down (⌘⇧D)", systemImage: "rectangle.split.1x2") {
                        TerminalPage.splitWithNewOrExisting(context: context, orientation: .vertical)
                    },
                    ToolbarGroupItem("Split with Server… (⌥⌘D)", systemImage: "square.grid.2x2") {
                        TerminalPage.splitWithServer(context: context)
                    },
                ])
                ToolbarActionGroup(items: [
                    ToolbarGroupItem("Find in Terminal (⌘F)", systemImage: "magnifyingglass") {
                        model.toggleFind()
                    },
                    ToolbarGroupItem("Snippets", systemImage: "chevron.left.forwardslash.chevron.right") {
                        model.toggleSnippets()
                    },
                ])
            }
        }
    }

    struct TerminalTrailingToolbar: View {
        @ObservedObject var context: TerminalContext
        @AppSetting(AppSettings.terminalFontSize) private var fontSize

        var body: some View {
            HStack(spacing: 4) {
                ToolbarActionGroup(items: [
                    ToolbarGroupItem("Smaller Text (⌘−)", systemImage: "textformat.size.smaller", isEnabled: fontSize > 4) {
                        TerminalRouteChrome.adjustFontSize(-1, for: context, fontSize: $fontSize)
                    },
                    ToolbarGroupItem("Larger Text (⌘+)", systemImage: "textformat.size.larger", isEnabled: fontSize < 30) {
                        TerminalRouteChrome.adjustFontSize(1, for: context, fontSize: $fontSize)
                    },
                ])
                if context.closed {
                    ToolbarAction("Reconnect", systemImage: "arrow.clockwise", primary: true) {
                        context.reconnect()
                    }
                }
                ToolbarAction("Close Tab", systemImage: "xmark") {
                    TerminalSessionActions.close(context)
                }
            }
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
            let tabs = context.tabSiblings
            let current = tabs.firstIndex { $0.id == context.id } ?? 0
            return TerminalCommandActions(
                find: { model.triggerFind() },
                splitRight: { TerminalPage.splitWithNewOrExisting(context: context, orientation: .horizontal) },
                splitDown: { TerminalPage.splitWithNewOrExisting(context: context, orientation: .vertical) },
                splitWithServer: { TerminalPage.splitWithServer(context: context) },
                tabCount: tabs.count,
                selectTab: { index in
                    if tabs.indices.contains(index) { AppRouter.shared.route = .terminal(tabs[index].id) }
                },
                cycleTab: { delta in
                    guard tabs.count > 1 else { return }
                    AppRouter.shared.route = .terminal(tabs[(current + delta + tabs.count) % tabs.count].id)
                },
                adjustFontSize: { Self.adjustFontSize($0, for: context, fontSize: $fontSize) }
            )
        }

        static func adjustFontSize(_ delta: Int, for context: TerminalContext, fontSize: Binding<Int>) {
            let next = min(30, max(4, fontSize.wrappedValue + delta))
            guard next != fontSize.wrappedValue else { return }
            fontSize.wrappedValue = next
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
        @Environment(\.colorScheme) private var colorScheme
        @AppSetting(AppSettings.terminalFontSize) private var fontSize
        @AppSetting(AppSettings.terminalTabPlacement) private var tabPlacement
        @AppSetting(AppSettings.inactivePaneOpacity) private var inactivePaneOpacity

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
                        SessionTabs(current: context, draggedTabID: $model.draggedTabID)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, RX.Space.s3)
                    .padding(.bottom, RX.Space.s2)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                HStack(spacing: RX.Space.s3) {
                    VStack(spacing: 0) {
                        if context.closed, visiblePanes.count == 1 {
                            TerminalDisconnectedBanner(target: context)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                        if model.showSearch {
                            TerminalFindBar(
                                context: context,
                                query: $model.searchQuery,
                                isPresented: $model.showSearch,
                                focusTrigger: $searchFieldFocused,
                                onDismissRestoreFocus: { syncActivePanes() }
                            )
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
                    .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                            .strokeBorder(Color.rxHairline, lineWidth: 1)
                    )
                    .animation(.rxMove, value: context.closed && visiblePanes.count == 1)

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
                TerminalStatusBar(context: context)
                    .padding(.horizontal, RX.Space.s3)
            }
            .padding(.top, RX.Space.s2)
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

        static func splitWithNewOrExisting(context: TerminalContext, orientation: TerminalManager.SplitOrientation) {
            let terminals = TerminalManager.shared
            let currentMemberIDs = Set(terminals.splitGroup(containing: context.id)?.memberIDs ?? [context.id])
            // If there is already another ungrouped tab for this server/local shell, group with it first.
            if let ungroupedSibling = context.tabSiblings.first(where: {
                !currentMemberIDs.contains($0.id) && terminals.splitGroup(containing: $0.id) == nil
            }) {
                withAnimation(.rxMove) {
                    terminals.groupSessions(anchorID: context.id, newID: ungroupedSibling.id, orientation: orientation)
                    AppRouter.shared.route = .terminal(ungroupedSibling.id)
                }
                return
            }

            // Otherwise create a new tab and immediately join it into the current split group.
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
                paneSurface(for: single, showHeader: false, totalPanes: 1, index: 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if splitOrientation == .grid {
                // Rows stacked, panes side by side in each: both dividers drag.
                let rows = SplitGrid.rows(Array(panes.enumerated()))
                VSplitView {
                    ForEach(rows, id: \.first?.element.id) { row in
                        HSplitView {
                            ForEach(row, id: \.element.id) { idx, pane in
                                paneSurface(for: pane, showHeader: true, totalPanes: panes.count, index: idx)
                                    .frame(minWidth: 200, maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                            }
                        }
                    }
                }
            } else if splitOrientation == .horizontal {
                HSplitView {
                    ForEach(Array(panes.enumerated()), id: \.element.id) { idx, pane in
                        paneSurface(for: pane, showHeader: true, totalPanes: panes.count, index: idx)
                            .frame(minWidth: 200, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                VSplitView {
                    ForEach(Array(panes.enumerated()), id: \.element.id) { idx, pane in
                        paneSurface(for: pane, showHeader: true, totalPanes: panes.count, index: idx)
                            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                    }
                }
            }
        }

        @ViewBuilder private func paneSurface(for pane: TerminalContext, showHeader: Bool, totalPanes: Int, index: Int) -> some View {
            let isFocused = pane.id == context.id
            let spansServers = showHeader && terminals.splitSpansServers(context)
            VStack(spacing: 0) {
                if showHeader {
                    HStack(spacing: RX.Space.s2) {
                        Circle()
                            .fill(isFocused ? Color.rxAccent : Color.rxInkTertiary.opacity(0.4))
                            .frame(width: 7, height: 7)
                        Text(verbatim: "\(index + 1)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isFocused ? Color.rxAccent : Color.rxInkSecondary)
                        Text(Self.paneTitle(pane, namingServer: spansServers))
                            .font(.caption.weight(isFocused ? .semibold : .medium))
                            .foregroundStyle(isFocused ? Color.rxInk : Color.rxInkSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if pane.closed {
                            Button("Reconnect") { pane.reconnect() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        if index == totalPanes - 1 {
                            Button {
                                withAnimation(.rxMove) {
                                    terminals.setSplitOrientation(for: pane.id, orientation: splitOrientation.next)
                                }
                            } label: {
                                Image(systemName: splitOrientation.next.systemImage)
                                    .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.rxInkSecondary)
                            .help("Lay out as \(splitOrientation.next.title)")
                        }
                        Button {
                            withAnimation(.rxMove) {
                                terminals.ungroupSession(pane.id)
                                if isFocused, let remaining = visiblePanes.first(where: { $0.id != pane.id }) {
                                    AppRouter.shared.route = .terminal(remaining.id)
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.rxInkSecondary)
                        .help("Detach from split group (keep tab open)")
                        Button {
                            TerminalSessionActions.close(pane)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.rxInkSecondary)
                        .help("Close this terminal pane")
                    }
                    .padding(.horizontal, RX.Space.s3)
                    .frame(height: 26)
                    .background(isFocused ? Color.rxAccent.opacity(0.10) : Color.rxSurface)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        AppRouter.shared.route = .terminal(pane.id)
                    }
                    Hairline()
                }
                if pane.closed, showHeader {
                    TerminalDisconnectedBanner(target: pane)
                }
                // onAppear inside the id: it must run again for each tab shown here.
                pane.termInterface
                    .onAppear {
                        pane.termInterface.setTerminalFontSize(with: fontSize, preferConfigured: true)
                        pane.setShown(isPageVisible, focus: isPageVisible && isFocused)
                    }
                    .onChange(of: isFocused) { focused in
                        pane.setShown(isPageVisible, focus: isPageVisible && focused)
                    }
                    .id(pane.id)
                    // Toward the terminal's own background, as Ghostty dims
                    // its splits: the window behind may be light.
                    .overlay {
                        if showHeader, !isFocused {
                            TerminalSettings.shared.backgroundColor(dark: colorScheme == .dark)
                                .opacity(1 - inactivePaneOpacity)
                                .allowsHitTesting(false)
                        }
                    }
                    .simultaneousGesture(TapGesture().onEnded {
                        if AppRouter.shared.route != .terminal(pane.id) {
                            AppRouter.shared.route = .terminal(pane.id)
                        }
                    })
            }
            .overlay(
                Rectangle()
                    .strokeBorder(showHeader && isFocused ? Color.rxAccent.opacity(0.45) : Color.clear, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }

        /// What a pane's header calls it: its title, with the server first
        /// when the split shows more than one server.
        private static func paneTitle(_ pane: TerminalContext, namingServer: Bool) -> String {
            let title = pane.navigationSubtitle
            guard namingServer else { return title.isEmpty ? pane.displayName : title }
            return title.isEmpty || title == pane.displayName ? pane.displayName : "\(pane.displayName) · \(title)"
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
        @Binding var draggedTabID: TerminalContext.ID?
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
                    .foregroundStyle(isActiveGroup ? Color.rxAccent : Color.rxInkSecondary)
                    .padding(.horizontal, 6)
                    .frame(height: 22)
                    .background(
                        Capsule()
                            .fill(isActiveGroup ? Color.rxAccent.opacity(0.18) : Color.primary.opacity(0.08))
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
                    .fill(isActiveGroup ? Color.rxAccent.opacity(0.09) : Color.primary.opacity(0.04))
            )
            .overlay(
                Capsule()
                    .strokeBorder(isActiveGroup ? Color.rxAccent.opacity(0.55) : Color.rxHairline, lineWidth: 1)
            )
        }

        @ViewBuilder
        private func tabItemView(index: Int, context: TerminalContext, totalCount: Int, inSplitGroup: Bool) -> some View {
            let isVisibleInSplit = terminals.splitGroup(containing: current.id)?.memberIDs.contains(context.id) == true
            SessionTab(
                context: context,
                current: current,
                selected: context.id == current.id,
                visibleInSplit: isVisibleInSplit && context.id != current.id,
                inSplitGroup: inSplitGroup,
                number: totalCount > 1 ? index + 1 : nil,
                shortcut: totalCount > 1 ? Self.shortcut(index: index, count: totalCount) : nil
            )
            .id(context.id)
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
            .onDrag {
                draggedTabID = context.id
                return NSItemProvider(object: context.id.uuidString as NSString)
            }
            .onDrop(
                of: [UTType.text],
                delegate: TerminalTabDropDelegate(
                    targetID: context.id,
                    draggedID: $draggedTabID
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
                        if inSplitGroup {
                            Circle()
                                .fill(selected ? Color.rxAccent : (visibleInSplit ? Color.rxAccent.opacity(0.45) : Color.rxInkTertiary))
                                .frame(width: 6, height: 6)
                        }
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
                            ? (inSplitGroup ? Color.rxAccent.opacity(0.22) : Color.primary.opacity(0.14))
                            : (visibleInSplit ? Color.primary.opacity(0.08) : (hovered ? Color.primary.opacity(0.06) : Color.clear))
                    )
                    .animation(.rxQuick, value: selected)
                    .animation(.rxQuick, value: hovered)
            }
            .onHover { hovered = $0 }
            .contextMenu { TerminalTabMenu(context: context, current: current) }
        }
    }

    /// What can be done with a terminal from the sidebar or the tab strip,
    /// while `current` is the terminal in front.
    struct TerminalTabMenu: View {
        let context: TerminalContext
        let current: TerminalContext?

        var body: some View {
            Section {
                if let current, current.id != context.id {
                    Button("Split Right with Current Tab") { split(with: current, .horizontal) }
                    Button("Split Down with Current Tab") { split(with: current, .vertical) }
                }
                if TerminalManager.shared.splitGroup(containing: context.id) != nil {
                    Button("Remove from Split Group") {
                        withAnimation(.rxMove) { TerminalManager.shared.ungroupSession(context.id) }
                    }
                }
            }
            Section {
                if context.closed { Button("Reconnect") { context.reconnect() } }
                Button("Close Session") { TerminalSessionActions.close(context) }
            }
        }

        private func split(with current: TerminalContext, _ orientation: TerminalManager.SplitOrientation) {
            withAnimation(.rxMove) {
                TerminalManager.shared.groupSessions(anchorID: current.id, newID: context.id, orientation: orientation)
            }
        }
    }

    extension TerminalSessionActions {
        /// Closes the tab; the server's last tab is replaced by a new
        /// terminal to it.
        @MainActor
        static func closeTab(_ context: TerminalContext) {
            let manager = TerminalManager.shared
            let keepsSession = context.machine.isUURemoteDevice
            let replace = context.tabSiblings.count == 1 && !keepsSession
            let perform = { @MainActor in
                guard manager.sessionContexts.contains(where: { $0.id == context.id }) else { return }
                if replace, let fresh = openReplacement(for: context) {
                    AppRouter.shared.route = .terminal(fresh.id)
                } else {
                    showNeighbour(of: context)
                }
                manager.closeSession(withContextID: context.id)
            }
            confirmClose(
                context,
                informative: replace
                    ? "Its session on \(context.displayName) ends, and a new terminal to the same server opens in its place."
                    : nil,
                then: perform
            )
        }

        @MainActor
        private static func openReplacement(for context: TerminalContext) -> TerminalContext? {
            let manager = TerminalManager.shared
            switch context.remoteType {
            case .machine:
                guard let machine = RayonStore.shared.machine(context.machine.id) else { return nil }
                var created: TerminalContext?
                manager.createSession(withMachineObject: machine, force: true) { created = $0 }
                return created
            case .command:
                return context.command.map { manager.createSession(withCommand: $0) }
            case .local:
                return manager.createLocalSession()
            }
        }

        @MainActor
        static func close(_ context: TerminalContext) {
            let manager = TerminalManager.shared
            confirmClose(context) {
                showNeighbour(of: context)
                manager.closeSession(withContextID: context.id)
            }
        }

        @MainActor
        private static func showNeighbour(of context: TerminalContext) {
            guard AppRouter.shared.route == .terminal(context.id) else { return }
            let panes = TerminalManager.shared.visiblePanes(for: context)
            if let index = panes.firstIndex(where: { $0.id == context.id }), panes.count > 1 {
                let neighbour = index + 1 < panes.count ? panes[index + 1] : panes[index - 1]
                AppRouter.shared.route = .terminal(neighbour.id)
                return
            }
            let siblings = context.tabSiblings
            guard let index = siblings.firstIndex(where: { $0.id == context.id }), siblings.count > 1 else {
                if context.remoteType == .machine,
                   let desktop = RemoteDesktopManager.shared.sessions.first(where: { $0.machine.id == context.machine.id })
                {
                    AppRouter.shared.route = .desktop(desktop.id)
                }
                return
            }
            let neighbour = index + 1 < siblings.count ? siblings[index + 1] : siblings[index - 1]
            AppRouter.shared.route = .terminal(neighbour.id)
        }
    }

#endif
