//
//  SessionTabs+macOS.swift
//  Rayon
//
//  What is open on a host as tabs over the page, for when the sidebar that
//  lists it is hidden, or because Settings asks for them.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI
    import UniformTypeIdentifiers

    struct SessionTabStrip: View {
        let deckStore: ShellDeckStore
        @ObservedObject private var router = AppRouter.shared
        @AppSetting(AppSettings.terminalTabPlacement) private var placement

        var body: some View {
            if deckStore.sidebarVisibility == .detailOnly || placement == .aboveTerminal,
               let host = router.openHosts.first(where: { $0.routes.contains(router.route) }), host.routes.count > 1
            {
                SessionTabs(host: host, route: router.route, page: deckStore.terminal)
                    .padding(.horizontal, RX.Space.s3)
                    .padding(.vertical, RX.Space.s1)
            }
        }
    }

    private struct SessionTabs: View {
        let host: OpenHost
        /// The one in front.
        let route: Route
        @Bindable var page: TerminalPageModel
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var router = AppRouter.shared

        /// Those of a split are held together in one capsule.
        private var clusters: [TerminalManager.TabCluster] {
            terminals.sessionContexts.first { $0.owner == host.owner }.map(terminals.tabClusters) ?? []
        }

        private var tools: [(route: Route, tool: ServerTool)] {
            host.routes.compactMap { route in
                route.session.flatMap { $0.tool == .terminal ? nil : (route, $0.tool) }
            }
        }

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(clusters) { cluster in
                                if let group = cluster.group {
                                    splitTabs(group, cluster.items)
                                } else {
                                    ForEach(cluster.items) { terminalTab($0, inSplitGroup: false).id(Route.terminal($0.id)) }
                                }
                            }
                            ForEach(tools, id: \.route) { route, tool in
                                toolTab(route, tool)
                                    .id(route)
                            }
                        }
                        .padding(.vertical, 2)
                        .animation(.rxMove, value: host.routes)
                    }
                    .onChange(of: route, initial: true) { withAnimation(.rxMove) { reader.scrollTo(route) } }
                    .onChange(of: host.routes) { withAnimation(.rxMove) { reader.scrollTo(route) } }
                    // The sidebar comes back, or the window gets narrower.
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { _ in reader.scrollTo(route) }
                }
                Button { router.newTerminal(on: host.owner) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.rxInkSecondary)
                .help(.newTerminal)
                .accessibilityLabel("New Terminal")
                Spacer(minLength: 0)
            }
        }

        /// Its place among everything open, on any host: that is what ⌘1…⌘9
        /// go by.
        private func shortcut(of route: Route) -> String? {
            SidebarView.shortcut(of: route, among: router.openRoutes)
        }

        private func splitTabs(_ group: TerminalManager.SplitGroup, _ items: [TerminalContext]) -> some View {
            let isInFront = items.contains { .terminal($0.id) == route }
            return HStack(spacing: 2) {
                ForEach(items) { item in
                    HStack(spacing: 2) {
                        // The first scrolls into view together with it.
                        if item.id == items.first?.id { layoutButton(group.orientation, of: items, isInFront: isInFront) }
                        terminalTab(item, inSplitGroup: true)
                    }
                    .id(Route.terminal(item.id))
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.04), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.rxHairline, lineWidth: 1))
        }

        private func layoutButton(
            _ orientation: TerminalManager.SplitOrientation, of items: [TerminalContext], isInFront: Bool
        ) -> some View {
            Button {
                guard let first = items.first else { return }
                withAnimation(.rxMove) {
                    terminals.setSplitOrientation(for: first.id, orientation: orientation.next)
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: orientation.systemImage + ".fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(items.count, format: .number)
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                }
                .foregroundStyle(isInFront ? Color.rxInk : Color.rxInkSecondary)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(Color.primary.opacity(isInFront ? 0.12 : 0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Split group (\(items.count) panes) · Click to lay out as \(orientation.next.title)")
            .padding(.leading, 3)
        }

        /// Files says the folder it shows and the editor its file, which change.
        @ViewBuilder private func toolTab(_ route: Route, _ tool: ServerTool) -> some View {
            if case let .transfer(id) = route, let context = FileTransferManager.shared.transfers.first(where: { $0.id == id }) {
                Observing(object: context) { tab(route, tool) }
            } else if case let .editor(id) = route, let workspace = EditorCenter.shared.workspaces.first(where: { $0.id == id }) {
                Observing(object: workspace) { tab(route, tool) }
            } else {
                tab(route, tool)
            }
        }

        private func tab(_ route: Route, _ tool: ServerTool) -> some View {
            TabFrame(
                title: route.session?.title ?? String(localized: tool.title),
                systemImage: tool.systemImage,
                isSelected: route == self.route,
                shortcut: shortcut(of: route)
            ) {
                router.route = route
            } close: {
                router.close(route)
            }
            // The end of a path says which folder it is.
            .truncationMode(tool == .files ? .head : .tail)
        }

        private func terminalTab(_ context: TerminalContext, inSplitGroup: Bool) -> some View {
            let tab = Route.terminal(context.id)
            let front = router.terminalInFront
            return TerminalTab(
                context: context,
                front: front,
                page: page,
                isSelected: tab == route,
                isInFrontSplit: front.flatMap { terminals.splitGroup(containing: $0.id) }?.memberIDs.contains(context.id) == true,
                isInSplitGroup: inSplitGroup,
                shortcut: shortcut(of: tab)
            )
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
            .onDrag {
                page.draggedTabID = context.id
                return NSItemProvider(dragging: context.id, as: .rayonTerminal)
            }
            .onDrop(of: [.rayonTerminal], delegate: TerminalTabDropDelegate(targetID: context.id, draggedID: $page.draggedTabID))
        }
    }

    private struct Observing<Object: ObservableObject, Content: View>: View {
        @ObservedObject var object: Object
        @ViewBuilder let content: () -> Content

        var body: some View { content() }
    }

    /// Observes its terminal, whose title changes.
    private struct TerminalTab: View {
        @ObservedObject var context: TerminalContext
        /// Its name has a number while its host has another terminal.
        @ObservedObject private var terminals = TerminalManager.shared
        let front: TerminalContext?
        let page: TerminalPageModel
        let isSelected: Bool
        let isInFrontSplit: Bool
        let isInSplitGroup: Bool
        let shortcut: String?

        var body: some View {
            TabFrame(
                title: context.tabTitle,
                systemImage: ServerTool.terminal.systemImage,
                isSelected: isSelected,
                isShownBeside: isInFrontSplit && !isSelected,
                height: isInSplitGroup ? RX.controlHeight - 4 : RX.controlHeight,
                shortcut: shortcut
            ) {
                AppRouter.shared.route = .terminal(context.id)
            } close: {
                TerminalSessionActions.close(context)
            }
            .contextMenu { TerminalMenu(context: context, front: front, page: page) }
        }
    }

    private struct TabFrame: View {
        let title: String
        let systemImage: String
        let isSelected: Bool
        /// In a split with the one in front.
        var isShownBeside = false
        var height = RX.controlHeight
        let shortcut: String?
        let select: () -> Void
        let close: () -> Void
        @State private var isHovered = false

        private var fill: Color {
            if isSelected { .rxRowSelected } else if isShownBeside { .primary.opacity(0.08) } else if isHovered { .rxRowHover } else { .clear }
        }

        var body: some View {
            HStack(spacing: 4) {
                Button(action: select) {
                    HStack(spacing: 6) {
                        Image(systemName: systemImage)
                            .font(.system(size: 11))
                            .foregroundStyle(.rxInkSecondary)
                        Text(title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : (isShownBeside ? .medium : .regular)))
                            .foregroundStyle(isSelected || isShownBeside ? Color.rxInk : Color.rxInkSecondary)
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
                .accessibilityAddTraits(isSelected ? .isSelected : [])

                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.rxInkSecondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                // Its room is kept, so a tab does not grow under the pointer.
                .opacity(isSelected || isShownBeside || isHovered ? 1 : 0)
                .accessibilityLabel("Close \(title)")
            }
            .frame(height: height)
            .background(fill, in: Capsule())
            .animation(.rxQuick, value: fill)
            .onHover { isHovered = $0 }
        }
    }
#endif
