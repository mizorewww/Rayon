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
        @ObservedObject var terminals = TerminalManager.shared
        @Environment(\.isPageVisible) private var isPageVisible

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

        /// The tab the router shows now, which `context` may be behind.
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

        var body: some View {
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
                            of: [.rayonTerminal],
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
            .padding(.top, RX.Space.s1)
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
            // The snippets' filter may have had the keyboard.
            .onChange(of: model.showSnippetDrawer) { _, isShown in
                if !isShown { syncActivePanes() }
            }
            // With two parameters, the actions run with what this body has:
            // the page can have become visible in the same change.
            .onChange(of: context) { previous, _ in
                syncActivePanes()
                moveSearch(from: previous)
            }
            .onChange(of: terminals.splitGroups) { _, _ in
                syncActivePanes()
            }
            // Off screen, the terminals stop drawing; their sessions go on.
            // Another window may show them now.
            .onDisappear {
                for pane in visiblePanes where !pane.termInterface.isOnScreen { pane.setShown(false, focus: false) }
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
            focused.setShown(true, focus: !(model.showSearch && searchFieldFocused) && AppRouter.shared.launcher == nil)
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
                                    .frame(minWidth: 90, maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                            }
                        }
                        .padding(.top, row.first == panes.first ? 0 : Self.gap)
                        .padding(.bottom, row.last == panes.last ? 0 : Self.gap)
                    }
                }
                .id(panes.map(\.id))
            } else if splitOrientation == .horizontal {
                HSplitView {
                    ForEach(panes) { pane in
                        card(pane, of: panes)
                            .padding(.leading, pane == panes.first ? 0 : Self.gap)
                            .padding(.trailing, pane == panes.last ? 0 : Self.gap)
                            .frame(minWidth: 90, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                // A split view gives a pane that joins it the least it can,
                // and one of another split its place: a new view shares the
                // room evenly.
                .id(panes.map(\.id))
            } else {
                VSplitView {
                    ForEach(panes) { pane in
                        card(pane, of: panes)
                            .padding(.top, pane == panes.first ? 0 : Self.gap)
                            .padding(.bottom, pane == panes.last ? 0 : Self.gap)
                            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                    }
                }
                .id(panes.map(\.id))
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

    extension TerminalSessionActions {
        /// Nothing to ask: its session can be taken back for a while.
        @MainActor
        static func close(_ context: TerminalContext) {
            withAnimation(.rxMove) { TerminalManager.shared.closeWithUndo(context.id) }
        }
    }

#endif
