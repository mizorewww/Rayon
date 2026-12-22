//
//  SnippetsView.swift
//  Rayon
//
//  Snippet cards with their SF Symbol, group, comment and command, a
//  group filter, and Run… (the server picker, then the batch run).
//

import RayonModule
import SwiftUI

#if os(macOS)
    @MainActor
    @Observable
    final class SnippetsPageModel {
        var searchText = ""
        var groupFilter: String?
    }

    struct SnippetsLeadingToolbar: View {
        @Bindable var model: SnippetsPageModel
        private var store: RayonStore { .shared }

        private var groupNames: [String] {
            Set(store.snippets.map(\.group)).filter { !$0.isEmpty }.sorted()
        }

        var body: some View {
            Group {
                if !groupNames.isEmpty {
                    Picker("Group", selection: $model.groupFilter) {
                        Text("All Groups").tag(String?.none)
                        Divider()
                        ForEach(groupNames, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .fixedSize()
                    .help("Filter by group")
                    .toolbarOverflowMenu(String(localized: "Group")) {
                        [NSMenuItem("All Groups", isSelected: model.groupFilter == nil) { model.groupFilter = nil }, .separator()]
                            + groupNames.map { name in
                                NSMenuItem(verbatim: name, isSelected: model.groupFilter == name) { model.groupFilter = name }
                            }
                    }
                }
            }
            .onChange(of: groupNames) { _, names in
                if let filter = model.groupFilter, !names.contains(filter) {
                    model.groupFilter = nil
                }
            }
        }
    }

    struct SnippetsTrailingToolbar: View {
        @Bindable var model: SnippetsPageModel

        var body: some View {
            HStack(spacing: 6) {
                ToolbarSearchField(text: $model.searchText, prompt: "Search snippets")
                ToolbarAction("New Snippet", systemImage: "plus", primary: true) { SnippetActions.edit(nil) }
            }
        }
    }
#endif

struct SnippetsView: View {
    private var store: RayonStore { .shared }
    #if os(macOS)
        @Bindable var model: SnippetsPageModel
        @Environment(\.isPageVisible) private var isPageVisible
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()

        private struct Snapshot {
            let isEmpty: Bool
            let filtered: [RDSnippet]
        }
    #else
        @State private var searchText = ""
        @State private var groupFilter: String?

        private var groupNames: [String] {
            Set(store.snippets.map(\.group)).filter { !$0.isEmpty }.sorted()
        }

        private var filtered: [RDSnippet] {
            store.snippets
                .filter { groupFilter == nil || $0.group == groupFilter }
                .filter { searchText.isEmpty || $0.isQualifiedForSearch(text: searchText) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    #endif

    var body: some View {
        content
            .rxStaggerScope()
        #if !os(macOS)
            .onChange(of: groupNames) { _, names in
                if let groupFilter, !names.contains(groupFilter) { self.groupFilter = nil }
            }
        #endif
    }

    #if os(macOS)
        private var content: some View {
            GeometryReader { proxy in
                if proxy.size.width > 0 {
                    let contentWidth = max(0, proxy.size.width - RX.Space.s6 * 2)
                    let snapshot = snapshotBox.snapshot(isVisible: isPageVisible) {
                        let all = store.snippets
                        let filtered = all
                            .filter { model.groupFilter == nil || $0.group == model.groupFilter }
                            .filter { model.searchText.isEmpty || $0.isQualifiedForSearch(text: model.searchText) }
                            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                        return Snapshot(isEmpty: all.isEmpty, filtered: filtered)
                    }

                    PageCanvas(scrolls: !snapshot.filtered.isEmpty) {
                        PageTitle("Snippets")
                    } content: {
                        if snapshot.isEmpty {
                            ContentUnavailableView {
                                Label("No snippets yet", systemImage: "chevron.left.forwardslash.chevron.right")
                            } description: {
                                Text("Commands to keep, and to run on your servers.")
                            } actions: {
                                Button("New Snippet") { SnippetActions.edit(nil) }
                                    .buttonStyle(.borderedProminent)
                            }
                            .rxEmptyPage()
                        } else if snapshot.filtered.isEmpty {
                            ContentUnavailableView.search(text: model.searchText)
                                .rxEmptyPage()
                        } else {
                            LazyVGrid(
                                columns: DeterministicGrid.columns(for: contentWidth, minimum: 280, spacing: RX.Space.s4),
                                alignment: .leading,
                                spacing: RX.Space.s4
                            ) {
                                ForEach(snapshot.filtered) { snippet in
                                    SnippetTile(snippet: snippet)
                                }
                            }
                        }
                    }
                }
            }
        }
    #else
        @ViewBuilder private var cards: some View {
            if store.snippets.isEmpty {
                ContentUnavailableView {
                    Label("No snippets yet", systemImage: "chevron.left.forwardslash.chevron.right")
                } description: {
                    Text("Commands to keep, and to run on your servers.")
                } actions: {
                    Button("New Snippet") { SnippetActions.edit(nil) }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                .rxCard()
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity)
                    .rxCard()
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 280), spacing: RX.Space.s4, alignment: .top)],
                    alignment: .leading,
                    spacing: RX.Space.s4
                ) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, snippet in
                        SnippetTile(snippet: snippet)
                            .rxRise(index)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                }
                .animation(.rxMove, value: filtered.map(\.id))
            }
        }

        private var groupPicker: some View {
            Picker("Group", selection: $groupFilter) {
                Text("All Groups").tag(String?.none)
                Divider()
                ForEach(groupNames, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .help("Filter by group")
        }

        private var content: some View {
            ScrollView {
                cards.padding(RX.Space.s4)
            }
            .scrollContentBackground(.hidden)
            .background(RXBackdrop().ignoresSafeArea())
            .searchable(text: $searchText, prompt: "Search snippets")
            .navigationTitle("Snippets")
            .toolbar {
                ToolbarItemGroup {
                    if !groupNames.isEmpty {
                        Menu {
                            groupPicker
                        } label: {
                            Label("Filter by Group", systemImage: groupFilter == nil
                                ? "line.3.horizontal.decrease.circle"
                                : "line.3.horizontal.decrease.circle.fill")
                        }
                    }
                    Button("New Snippet", systemImage: "plus") { SnippetActions.edit(nil) }
                }
            }
        }
    #endif
}

/// A snippet's card: its symbol, name, group and comment, the start of its
/// command, Run… and its menu. A double click (a tap on iPhone and iPad)
/// edits it.
private struct SnippetTile: View {
    let snippet: RDSnippet
    @State private var hovered = false

    private var detail: String {
        [snippet.group, snippet.comment].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RX.Space.s3) {
            HStack(alignment: .top, spacing: RX.Space.s3) {
                SymbolTile(snippet.displaySymbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snippet.name.isEmpty ? "Untitled" : "\(snippet.name)")
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    if !detail.isEmpty {
                        HelpText(verbatim: detail)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: RX.Space.s2)
                HStack(alignment: .center, spacing: RX.Space.s2) {
                    #if os(macOS)
                        Button("Run…") { SnippetActions.run(snippet.id) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    #endif
                    Menu {
                        SnippetMenuItems(snippet: snippet)
                    } label: {
                        Label("Actions", systemImage: "ellipsis")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 24, minHeight: 24)
                    }
                    #if os(macOS)
                    .moreMenu()
                    #endif
                }
            }
            // With or without a line below the name, the commands of a row
            // of cards start at one height.
            .frame(minHeight: 34, alignment: .top)
            CodeBlock(snippet.code.trimmingCharacters(in: .whitespacesAndNewlines), lineLimit: 4)
        }
        // As high as the highest card of its row.
        .frame(maxHeight: .infinity, alignment: .top)
        .rxCard()
        .rxCardHover(hovered)
        .contentShape(RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous))
        .onHover { hovered = $0 }
        #if os(macOS)
            .onTapGesture(count: 2) { SnippetActions.edit(snippet.id) }
        #else
            .onTapGesture { SnippetActions.edit(snippet.id) }
        #endif
            .contextMenu { SnippetMenuItems(snippet: snippet) }
    }
}
