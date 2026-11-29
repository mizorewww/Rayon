//
//  SettingsView.swift
//  Rayon
//
//  Settings: Rayon's pages and the terminal's categories in one list, the
//  chosen one as a form, and search across both. On the Mac it is the
//  Settings window: a sidebar and the page, on the window's material; on the
//  iPhone and iPad a list that pushes each page.
//

import RayonDesign
import RayonModule
import RayonTerminal
import SwiftUI

struct SettingsView: View {
    #if os(macOS)
        private var navigation: ConfigNavigation { AppRouter.shared.settingsNavigation }
        /// What is pushed over the page: Libraries, then a library.
        @State private var pushed = NavigationPath()
    #endif
    @State private var search = ""
    #if os(iOS)
        /// A page opened from search.
        @State private var shown: SettingsPage?
    #endif

    var body: some View {
        content
            .terminalSettingsChrome()
            .environment(\.registersSettingUndo, true)
            .background(SettingsEnvironmentHooks())
            .onAppear {
                #if DEBUG
                    if let text = ProcessInfo.processInfo.environment["RAYON_PREVIEW_SEARCH"] {
                        search = text
                    }
                    #if os(iOS)
                        if let id = ProcessInfo.processInfo.environment["RAYON_PREVIEW_SETTINGS"], shown == nil {
                            shown = SettingsPage(id: id)
                        }
                    #else
                        if ProcessInfo.processInfo.environment["RAYON_PREVIEW_LIBRARIES"] != nil, pushed.isEmpty {
                            navigation.go(SettingsPage.about.id)
                            // After the page change, which empties the stack.
                            Task {
                                pushed.append(LibrariesPage())
                                if let library = LibrariesView.previewLibrary { pushed.append(library) }
                            }
                        }
                    #endif
                #endif
            }
    }

    #if os(macOS)
        private var selected: SettingsPage {
            SettingsPage(id: navigation.selection) ?? .general
        }

        private var content: some View {
            NavigationSplitView {
                List(selection: Binding(get: { search.isEmpty ? selected.sidebarPage.id : nil }, set: { id in
                    guard let id else { return }
                    search = ""
                    navigation.go(id)
                })) {
                    ForEach(SettingsPage.sections) { section in
                        Section(section.title) { rows(section) }
                    }
                }
                .listStyle(.sidebar)
                .transaction { $0.disablesAnimations = true }
                .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 280)
            } detail: {
                NavigationStack(path: $pushed) {
                    Group {
                        if search.isEmpty {
                            // A new page starts at its top; its rows are all new anyway.
                            SettingsPageView(page: selected) { navigation.go($0.id) }
                                .id(selected)
                        } else {
                            SettingsSearchResults(query: search) { id in
                                search = ""
                                navigation.go(id)
                            }
                        }
                    }
                    // Outside the page's identity, so its terminal outlives page switches.
                    .terminalPreview(isShown: search.isEmpty && selected.previews)
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                    .navigationTitle(search.isEmpty ? selected.title : String(localized: "Search"))
                    // On the page itself: what is pushed over it has the
                    // stack's own Back in their place.
                    .toolbar {
                        ToolbarItemGroup(placement: .navigation) {
                            Button { navigation.step(-1) } label: { Label("Back", systemImage: "chevron.left") }
                                .disabled(!navigation.canGoBack)
                                .help("Show the previous page")
                            Button { navigation.step(1) } label: { Label("Forward", systemImage: "chevron.right") }
                                .disabled(!navigation.canGoForward)
                                .help("Show the next page")
                        }
                    }
                    .navigationDestination(for: LibrariesPage.self) { _ in LibrariesView() }
                }
                .background(RXWindowBackground().ignoresSafeArea())
            }
            // In the sidebar while on Settings pages; hidden when Libraries (which
            // has its own dedicated library filter field) or a license is pushed.
            .modifier(SidebarSettingsSearch(isPresented: pushed.isEmpty, text: $search))
            .onChange(of: navigation.selection) { pushed = NavigationPath() }
            .onChange(of: search) { if !search.isEmpty { pushed = NavigationPath() } }
        }

        private func rows(_ section: SettingsSection) -> some View {
            let canPopSelected = search.isEmpty && (!pushed.isEmpty || selected != selected.sidebarPage)
            let activeSidebarID = selected.sidebarPage.id
            return ForEach(section.pages, id: \.self) { page in
                SettingsSidebarRow(
                    title: page.title,
                    icon: page.icon,
                    popsToRoot: canPopSelected && page.id == activeSidebarID
                ) {
                    search = ""
                    navigation.go(page.id)
                    pushed = NavigationPath()
                }
                .equatable()
                .tag(page.id)
            }
        }
    #else
        private var content: some View {
            Group {
                if search.isEmpty {
                    List {
                        ForEach(SettingsPage.sections) { section in
                            Section(section.title) {
                                ForEach(section.pages, id: \.self) { page in
                                    NavigationLink(value: page) {
                                        Label(page.title, systemImage: page.icon)
                                    }
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(RXBackdrop().ignoresSafeArea())
                } else {
                    SettingsSearchResults(query: search) { id in
                        search = ""
                        shown = SettingsPage(id: id)
                    }
                }
            }
            .navigationDestination(for: SettingsPage.self) { destination($0) }
            .navigationDestination(for: TerminalSettingsSubpage.self) { destination(.terminalSubpage($0)) }
            .navigationDestination(for: LibrariesPage.self) { _ in LibrariesView() }
            .navigationDestination(item: $shown) { destination($0) }
            .searchable(text: $search, prompt: "Search settings")
            .navigationTitle("Settings")
            .toolbar { undoButtons }
        }

        private var undoButtons: some ToolbarContent {
            ToolbarItemGroup(placement: .primaryAction) { TerminalSettingsUndoButtons() }
        }

        private func destination(_ page: SettingsPage) -> some View {
            SettingsPageView(page: page) { _ in }
                .terminalPreview(isShown: page.previews)
                .navigationTitle(page.title)
                // A large title has no scroll view to collapse into above the preview.
                .navigationBarTitleDisplayMode(page.previews ? .inline : .automatic)
                .toolbar { undoButtons }
                // A pushed page, which may not inherit it from the list.
                .environment(\.registersSettingUndo, true)
        }
    #endif
}

/// Isolates `@Environment(\.undoManager)` and `@Environment(\.openWindow)` in a
/// zero-size leaf view so `NSWindow` attaching its `NSUndoManager` on Frame 2
/// never invalidates `SettingsView.body` or re-renders sidebar icons on open.
private struct SettingsEnvironmentHooks: View {
    @Environment(\.undoManager) private var undoManager
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                TerminalSettings.shared.useUndoManager(undoManager)
                #if os(macOS)
                    AppRouter.shared.openWindow = openWindow
                #endif
            }
            .onChange(of: undoManager) { _, manager in
                TerminalSettings.shared.useUndoManager(manager)
            }
    }
}

#if os(macOS)
    /// Keeps top-level sidebar rows as unadorned `Label`s on AppKit's native
    /// `NSTableCellView` path, attaching a pop-to-root tap handler only on the
    /// active category row while a subpage or `Libraries` destination is shown.
    private struct SettingsSidebarRow: View, Equatable {
        let title: String
        let icon: String
        let popsToRoot: Bool
        let onPopToRoot: () -> Void

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.title == rhs.title && lhs.icon == rhs.icon && lhs.popsToRoot == rhs.popsToRoot
        }

        var body: some View {
            if popsToRoot {
                Label(title, systemImage: icon)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded(onPopToRoot))
            } else {
                Label(title, systemImage: icon)
            }
        }
    }

    private struct SidebarSettingsSearch: ViewModifier {
        let isPresented: Bool
        @Binding var text: String

        func body(content: Content) -> some View {
            if isPresented {
                content.searchable(text: $text, placement: .sidebar, prompt: "Search")
            } else {
                content
            }
        }
    }
#endif

/// A page: Rayon's groups, then on a terminal page its settings. `open`
/// shows a terminal subpage on the Mac.
private struct SettingsPageView: View {
    let page: SettingsPage
    let open: (TerminalSettingsSubpage) -> Void

    var body: some View {
        switch page {
        case let .terminal(category):
            TerminalSettingsPage(category, open: open) {
                ForEach(page.groups) { SettingsGroupSection(group: $0) }
            }
        case let .terminalSubpage(subpage):
            TerminalSettingsPage(subpage.category, subpage: subpage, open: open)
        default:
            Form {
                ForEach(page.groups) { SettingsGroupSection(group: $0) }
            }
            .settingsForm()
        }
    }
}

/// Rayon's groups and the terminal's settings matching every word typed.
/// They are worked out once per query, and a moment after typing stops
/// rather than on every keystroke.
private struct SettingsSearchResults: View {
    let query: String
    let show: (String) -> Void
    @State private var found: Found?

    private struct Found {
        let query: String
        let groups: [SettingsGroup]
        let terminal: TerminalSettingsSearch

        @MainActor init(_ query: String) {
            self.query = query
            groups = SettingsGroup.allCases.filter { $0.isAvailable && $0.matches(query) }
            terminal = TerminalSettingsSearch(query)
        }
    }

    var body: some View {
        // A ZStack, not a Group: with nothing found yet a Group has no
        // view to run the task on, so the search never ran.
        ZStack {
            if let found {
                if found.groups.isEmpty, found.terminal.isEmpty {
                    ContentUnavailableView.search(text: found.query)
                } else {
                    Form {
                        let rayonPages = found.groups.map(\.page).reduce(into: [SettingsPage]()) { list, page in
                            if !list.contains(page) { list.append(page) }
                        }
                        if !rayonPages.isEmpty || !found.terminal.matchingCategories.isEmpty {
                            Section {
                                RXFlowLayout {
                                    ForEach(rayonPages, id: \.id) { page in
                                        Button("Show \(page.title)", systemImage: page.icon) { show(page.id) }
                                    }
                                    ForEach(found.terminal.matchingCategories, id: \.id) { category in
                                        Button("Show \(category.title)", systemImage: category.icon) { show(category.id) }
                                    }
                                }
                            }
                        }
                        ForEach(found.groups) { group in
                            SettingsGroupSection(group: group, prefix: group.page.title)
                        }
                        TerminalSettingsSearchSections(found.terminal, show: show)
                    }
                    .settingsForm()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
            // The Form draws it itself; "No Results" would be on black.
            .background(RXBackdrop().ignoresSafeArea())
        #endif
        .task(id: query) {
            // Debounce every non-empty query (including the 1st character) so
            // single-letter typing never stalls mounting 60+ form rows synchronously.
            if !query.isEmpty {
                try? await Task.sleep(for: .milliseconds(80))
                if Task.isCancelled { return }
            }
            found = Found(query)
        }
    }
}
