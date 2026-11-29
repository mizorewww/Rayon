//
//  TerminalTabs+iOS.swift
//  Rayon
//
//  The tabs of a server's terminals, as on the Mac: tabs split together sit
//  in one pill with a badge that switches the split between side by side
//  and stacked; a tab is dragged to reorder, or onto the terminal to split.
//

#if os(iOS)
    import RayonDesign
    import RayonModule
    import SwiftUI
    import UniformTypeIdentifiers

    struct TerminalTabStrip: View {
        @ObservedObject var current: TerminalContext
        @Binding var draggedTabID: TerminalContext.ID?
        /// Splits are offered only where panes can show side by side.
        let canSplit: Bool
        let select: (TerminalContext.ID) -> Void
        let newTab: () -> Void
        @ObservedObject var terminals = TerminalManager.shared

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            let totalCount = current.tabSiblings.count
                            ForEach(terminals.tabClusters(for: current)) { cluster in
                                if let group = cluster.group {
                                    groupedCluster(group: group, items: cluster.items, totalCount: totalCount)
                                } else if let single = cluster.items.first {
                                    tabItem(index: single.index, context: single.context, totalCount: totalCount, inSplitGroup: false)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                        .animation(.rxMove, value: current.tabSiblings.map(\.id))
                    }
                    .onAppear { reader.scrollTo(current.id) }
                    .onChange(of: current.id) { id in withAnimation(.rxMove) { reader.scrollTo(id) } }
                }
                if current.remoteType != .local {
                    Button(action: newTab) {
                        Image(systemName: "plus")
                            .font(.callout)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.rxInkSecondary)
                    .accessibilityLabel("New Terminal Tab")
                }
            }
        }

        @ViewBuilder
        private func groupedCluster(
            group: TerminalManager.SplitGroup,
            items: [(index: Int, context: TerminalContext)],
            totalCount: Int
        ) -> some View {
            let isActiveGroup = items.contains { $0.context.id == current.id }
            HStack(spacing: 2) {
                Button {
                    if let firstID = items.first?.context.id {
                        withAnimation(.rxMove) {
                            terminals.setSplitOrientation(for: firstID, orientation: group.orientation.next)
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: group.orientation.systemImage + ".fill")
                            .font(.caption2.weight(.semibold))
                        Text("\(items.count)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                    }
                    .foregroundStyle(isActiveGroup ? Color.rxAccent : Color.rxInkSecondary)
                    .padding(.horizontal, 7)
                    .frame(height: 26)
                    .background(
                        Capsule()
                            .fill(isActiveGroup ? Color.rxAccent.opacity(0.18) : Color.primary.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Split group (\(items.count) panes) · Tap to lay out as \(group.orientation.next.title)")
                .padding(.leading, 3)

                ForEach(items, id: \.context.id) { item in
                    tabItem(index: item.index, context: item.context, totalCount: totalCount, inSplitGroup: true)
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
        private func tabItem(index: Int, context: TerminalContext, totalCount: Int, inSplitGroup: Bool) -> some View {
            let isVisibleInSplit = canSplit && terminals.splitGroup(containing: current.id)?.memberIDs.contains(context.id) == true
            let isCurrent = context.id == current.id
            TerminalTab(
                context: context,
                selected: isCurrent,
                visibleInSplit: isVisibleInSplit && !isCurrent,
                inSplitGroup: inSplitGroup,
                number: totalCount > 1 ? index + 1 : nil,
                select: { select(context.id) },
                onSplitRight: !canSplit || isCurrent ? nil : {
                    withAnimation(.rxMove) {
                        terminals.groupSessions(anchorID: current.id, newID: context.id, orientation: .horizontal)
                    }
                },
                onSplitDown: !canSplit || isCurrent ? nil : {
                    withAnimation(.rxMove) {
                        terminals.groupSessions(anchorID: current.id, newID: context.id, orientation: .vertical)
                    }
                },
                onUngroup: inSplitGroup ? {
                    withAnimation(.rxMove) {
                        terminals.ungroupSession(context.id)
                    }
                } : nil
            )
            .id(context.id)
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
            .onDrag {
                draggedTabID = context.id
                return NSItemProvider(object: context.id.uuidString as NSString)
            }
            .onDrop(
                of: [UTType.text],
                delegate: TerminalTabDropDelegate(targetID: context.id, draggedID: $draggedTabID)
            )
        }
    }

    private struct TerminalTab: View {
        @ObservedObject var context: TerminalContext
        let selected: Bool
        var visibleInSplit = false
        var inSplitGroup = false
        let number: Int?
        let select: () -> Void
        var onSplitRight: (() -> Void)?
        var onSplitDown: (() -> Void)?
        var onUngroup: (() -> Void)?

        private var title: String {
            if !context.navigationSubtitle.isEmpty { return context.navigationSubtitle }
            if let number { return String(localized: "Terminal \(number)") }
            return context.remoteType == .machine ? String(localized: "Terminal") : context.displayName
        }

        var body: some View {
            let showsClose = selected || visibleInSplit
            HStack(spacing: 4) {
                Button(action: select) {
                    HStack(spacing: 6) {
                        if inSplitGroup {
                            Circle()
                                .fill(selected ? Color.rxAccent : (visibleInSplit ? Color.rxAccent.opacity(0.45) : Color.rxInkTertiary))
                                .frame(width: 6, height: 6)
                        }
                        if context.closed {
                            Image(systemName: "bolt.slash")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.rxWarning)
                        }
                        Text(title)
                            .font(.footnote.weight(selected ? .semibold : (visibleInSplit ? .medium : .regular)))
                            .foregroundStyle(showsClose ? Color.rxInk : Color.rxInkSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: 160)
                    }
                    .padding(.leading, 12)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])

                // Constant-width close slot so selecting tabs never shifts sibling tab widths.
                Button {
                    TerminalSessionActions.close(context)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.rxInkSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(showsClose ? 1 : 0)
                .allowsHitTesting(showsClose)
                .accessibilityHidden(!showsClose)
                .accessibilityLabel("Close \(title)")
            }
            .padding(.trailing, 6)
            .frame(height: inSplitGroup ? 28 : 32)
            .background {
                Capsule()
                    .fill(
                        selected
                            ? (inSplitGroup ? Color.rxAccent.opacity(0.22) : Color.primary.opacity(0.14))
                            : (visibleInSplit ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .animation(.rxQuick, value: selected)
            }
            .contentShape(.contextMenuPreview, Capsule())
            .contextMenu {
                if let onSplitRight {
                    Button(action: onSplitRight) {
                        Label("Split Right with Current Tab", systemImage: "rectangle.split.2x1")
                    }
                }
                if let onSplitDown {
                    Button(action: onSplitDown) {
                        Label("Split Down with Current Tab", systemImage: "rectangle.split.1x2")
                    }
                }
                if let onUngroup {
                    Button(action: onUngroup) {
                        Label("Remove from Split Group", systemImage: "rectangle.on.rectangle.slash")
                    }
                }
                if context.closed {
                    Button { context.reconnect() } label: {
                        Label("Reconnect", systemImage: "arrow.clockwise")
                    }
                }
                Button(role: .destructive) { TerminalSessionActions.close(context) } label: {
                    Label("Close Session", systemImage: "xmark")
                }
            }
        }
    }

#endif
