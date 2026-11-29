//
//  SnippetsView.swift
//  Rayon
//
//  Snippet cards with their SF Symbol, group, comment and command, a
//  group filter, and Run… (the server picker, then the batch run).
//

import RayonModule
import SwiftUI

struct SnippetsView: View {
    private var store: RayonStore { .shared }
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

    var body: some View {
        content
            .rxStaggerScope()
            .onChange(of: groupNames) { _, names in
                if let groupFilter, !names.contains(groupFilter) { self.groupFilter = nil }
            }
    }

    @ViewBuilder private var cards: some View {
        if store.snippets.isEmpty {
            ContentUnavailableView {
                Label("No snippets yet", systemImage: "chevron.left.forwardslash.chevron.right")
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

    #if os(macOS)
        private var content: some View {
            PageScaffold(
                search: $searchText,
                searchPrompt: "Search snippets",
                primary: ToolbarAction("New Snippet", systemImage: "plus", primary: true) { SnippetActions.edit(nil) }
            ) {
                if !groupNames.isEmpty { groupPicker }
            } trailing: {
            } header: {
                PageTitle("Snippets")
            } content: {
                cards
            }
        }
    #else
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
            CodeBlock(snippet.code.trimmingCharacters(in: .whitespacesAndNewlines), lineLimit: 4)
        }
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
