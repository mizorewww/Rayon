//
//  SettingsView.swift
//  Rayon
//
//  Settings: Rayon's pages and the terminal's categories in one list, the
//  chosen one as a form, and search across both. On the Mac it is the
//  Settings window: a sidebar and the page, on the window's material; on the
//  iPhone and iPad a list that pushes each page.
//

#if os(macOS)
    import AppKit
#endif
import RayonDesign
import RayonModule
import RayonTerminal
import SwiftUI

struct SettingsView: View {
    #if os(macOS)
        private var navigation: ConfigNavigation { AppRouter.shared.settingsNavigation }
        /// What is pushed over the page: Libraries, then a library.
        @State private var pushed = NavigationPath()
        @State private var librarySearch = ""
        @State private var sidebarVisibility = NavigationSplitViewVisibility.all
        @FocusState private var isListFocused: Bool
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

        /// Whether the page has a preview or a search field above its rows.
        private var hasHeader: Bool {
            search.isEmpty && (selected.previews || selected == .shortcuts)
        }

        private var searchBinding: Binding<String> {
            guard !pushed.isEmpty else { return $search }
            return Binding(get: { librarySearch }, set: { text in
                guard text != librarySearch else { return }
                librarySearch = text
                // From a license back to the list, where the matches are.
                if pushed.count > 1 { pushed.removeLast(pushed.count - 1) }
            })
        }

        private var content: some View {
            NavigationSplitView(columnVisibility: $sidebarVisibility) {
                VStack(spacing: 0) {
                    SettingsSearchField(
                        text: searchBinding,
                        prompt: pushed.isEmpty ? "Search" : "Search libraries"
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    ScrollViewReader { reader in
                        List(selection: Binding(get: { search.isEmpty ? selected.sidebarPage.id : nil }, set: { id in
                            guard let id else { return }
                            search = ""
                            navigation.go(id)
                            // The focus may be here already, after a popover.
                            if NSApp.currentEvent?.type != .keyDown { isListFocused = false }
                        })) {
                            ForEach(SettingsPage.sections) { section in
                                Section { rows(section) }
                            }
                        }
                        .listStyle(.sidebar)
                        .focused($isListFocused)
                        // A click would leave the focus here, and the selection
                        // in the accent color. Reached with the keyboard, the
                        // list keeps it, for the arrow keys.
                        .onChange(of: isListFocused) { _, isFocused in
                            if isFocused, NSApp.currentEvent?.type != .keyDown { isListFocused = false }
                        }
                        .background(
                            SidebarOutlineReclickObserver {
                                guard search.isEmpty, !pushed.isEmpty || selected != selected.sidebarPage else { return }
                                navigation.go(selected.sidebarPage.id)
                                pushed = NavigationPath()
                            }
                        )
                        // In a low window the page may be further down.
                        .onChange(of: selected.sidebarPage, initial: true) { _, page in reader.scrollTo(page) }
                    }
                }
                .transaction { $0.disablesAnimations = true }
                .navigationSplitViewColumnWidth(min: 200, ideal: 245, max: 280)
            } detail: {
                GeometryReader { proxy in
                    NavigationStack(path: $pushed) {
                        Group {
                            if !search.isEmpty {
                                SettingsSearchResults(query: search) { id in
                                    if id == SettingsPage.shortcuts.id, ShortcutsPage.answers(search) { navigation.pageSearch = search }
                                    search = ""
                                    navigation.go(id)
                                }
                            } else if selected == .shortcuts {
                                ShortcutsPage(search: Bindable(navigation).pageSearch)
                            } else {
                                // A new page starts at its top; its rows are all new anyway.
                                SettingsPageView(page: selected) { navigation.go($0.id) }
                                    .id(selected)
                            }
                        }
                        // Outside the page's identity, so its terminal outlives page switches.
                        .terminalPreview(isShown: search.isEmpty && selected.previews)
                        // Over anything but a list the toolbar would always
                        // have its background; rows end below the header there.
                        .toolbarBackgroundVisibility(hasHeader ? .hidden : .automatic, for: .windowToolbar)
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
                        .navigationDestination(for: LibrariesPage.self) { _ in
                            LibrariesView(search: $librarySearch)
                        }
                    }
                    .background(RXWindowBackground().ignoresSafeArea())
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .focusedSceneValue(\.sidebarIsHidden, sidebarVisibility == .detailOnly)
            .onChange(of: navigation.selection) {
                pushed = NavigationPath()
                librarySearch = ""
                if selected != .shortcuts { navigation.pageSearch = "" }
            }
            // Asked to list something on a page, from a menu or the palette.
            .onChange(of: navigation.pageSearch) {
                if !navigation.pageSearch.isEmpty { search = "" }
            }
            .onChange(of: pushed.isEmpty) { _, isEmpty in
                if isEmpty { librarySearch = "" }
            }
            .onChange(of: search) {
                if !search.isEmpty, !pushed.isEmpty { pushed = NavigationPath() }
            }
        }

        private func rows(_ section: SettingsSection) -> some View {
            ForEach(section.pages, id: \.self) { page in
                SettingsSidebarRow(title: page.title, icon: page.icon, tint: page.tint)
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
                                        Label { Text(page.title) } icon: { SettingsPageIcon(name: page.icon) }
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

/// A page's symbol, the same in every language: Text's turns into a word of
/// two characters in Chinese.
private struct SettingsPageIcon: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .environment(\.locale, Locale(identifier: "en"))
    }
}

#if os(macOS)
    /// Unconditional `Label` row so AppKit's native `NSTableCellView` never
    /// switches view branches or re-renders sidebar symbols across subpages.
    private struct SettingsSidebarRow: View, Equatable {
        let title: String
        let icon: String
        let tint: Color

        var body: some View {
            Label {
                Text(title)
            } icon: {
                SettingsPageIcon(name: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: RX.Radius.sm, style: .continuous))
            }
        }
    }

    /// Synchronous Frame-0 search field, in the sidebar and on Shortcuts:
    /// keeps `NavigationSplitView` structurally constant when pushing
    /// `Libraries`, and avoids AppKit's Frame-1
    /// `.searchable(placement: .sidebar)` insertion shift on open.
    struct SettingsSearchField: View {
        @Binding var text: String
        let prompt: LocalizedStringResource

        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(String(localized: prompt), text: $text, prompt: Text(prompt))
                    .textFieldStyle(.plain)
                    .font(.body)
                    .onExitCommand { text = "" }
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .contentShape(.rect.inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 0.75)
            )
        }
    }

    /// Detects clicking the already-selected row in the sidebar `NSOutlineView`
    /// so clicking `Text` while on `Text › Features` or `About` while on
    /// `About › Libraries` pops back to that category's root page without
    /// interfering with normal selection or keyboard navigation.
    private struct SidebarOutlineReclickObserver: NSViewRepresentable {
        let onReselect: @MainActor () -> Void

        final class ProbeView: NSView {
            var onReselect: @MainActor () -> Void
            private var monitor: Any?

            init(onReselect: @escaping @MainActor () -> Void) {
                self.onReselect = onReselect
                super.init(frame: .zero)
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) { nil }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                updateMonitor()
            }

            private func updateMonitor() {
                if let monitor {
                    NSEvent.removeMonitor(monitor)
                    self.monitor = nil
                }
                guard window != nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                    guard let self,
                          let window = self.window,
                          event.window === window,
                          let outlineView = self.findSidebarOutlineView()
                    else { return event }
                    let point = outlineView.convert(event.locationInWindow, from: nil)
                    guard outlineView.bounds.contains(point) else { return event }
                    let clickedRow = outlineView.row(at: point)
                    if clickedRow >= 0, clickedRow == outlineView.selectedRow {
                        DispatchQueue.main.async { [weak self] in
                            self?.onReselect()
                        }
                    }
                    return event
                }
            }

            private func findSidebarOutlineView() -> NSOutlineView? {
                var root: NSView = self
                while let parent = root.superview, !(parent is NSSplitView) {
                    root = parent
                }
                return Self.firstOutlineView(in: root)
            }

            private static func firstOutlineView(in view: NSView) -> NSOutlineView? {
                if let outline = view as? NSOutlineView { return outline }
                for subview in view.subviews {
                    if let found = firstOutlineView(in: subview) { return found }
                }
                return nil
            }
        }

        func makeNSView(context _: Context) -> ProbeView {
            ProbeView(onReselect: onReselect)
        }

        func updateNSView(_ view: ProbeView, context _: Context) {
            view.onReselect = onReselect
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
            // Rayon's Copy on Select is the first of the terminal's rows about copying.
            TerminalSettingsPage(category, open: open, rows: ["copy": AnyView(TerminalClipboardSettings())]) {
                ForEach(page.groups.filter { $0 != .terminalClipboard }) { SettingsGroupSection(group: $0) }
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
        /// The app's commands, which only the Mac has a page for.
        let commands: [AppCommand]

        @MainActor init(_ query: String) {
            self.query = query
            groups = SettingsGroup.allCases.filter { $0.isAvailable && $0.matches(query) }
            terminal = TerminalSettingsSearch(query)
            #if os(macOS)
                commands = ShortcutsPage.commands(for: ShortcutQuery(query))
            #else
                commands = []
            #endif
        }

        var isEmpty: Bool {
            groups.isEmpty && terminal.isEmpty && commands.isEmpty
        }

        /// Copy on Select, when it goes among the terminal's settings found
        /// under the same heading, as on their page.
        var copyRows: [String: AnyView] {
            guard groups.contains(.terminalClipboard), terminal.contains(group: "copy") else { return [:] }
            return ["copy": AnyView(TerminalClipboardSettings())]
        }

        /// The pages with a result, Rayon's own first.
        var pages: [SettingsPage] {
            let all = groups.map(\.page) + (commands.isEmpty ? [] : [.shortcuts]) + terminal.matchingCategories.compactMap { SettingsPage(id: $0.id) }
            return all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
    }

    var body: some View {
        // A ZStack, not a Group: with nothing found yet a Group has no
        // view to run the task on, so the search never ran.
        ZStack {
            if let found {
                if found.isEmpty {
                    // Over a page like the others, so that the title keeps
                    // to it.
                    Form {}
                        .settingsForm()
                        .overlay { ContentUnavailableView.search(text: found.query) }
                } else {
                    Form {
                        Section {
                            RXFlowLayout {
                                ForEach(found.pages, id: \.id) { page in
                                    Button { show(page.id) } label: {
                                        Label { Text("Show \(page.title)") } icon: { SettingsPageIcon(name: page.icon) }
                                    }
                                }
                            }
                            .rxFormButtons()
                        }
                        let copyRows = found.copyRows
                        ForEach(found.groups.filter { $0 != .terminalClipboard || copyRows.isEmpty }) { group in
                            SettingsGroupSection(group: group, prefix: group.page.title)
                        }
                        #if os(macOS)
                            if !found.commands.isEmpty {
                                CommandSearchSection(commands: found.commands) { show(SettingsPage.shortcuts.id) }
                            }
                        #endif
                        TerminalSettingsSearchSections(found.terminal, rows: copyRows, show: show)
                    }
                    .settingsForm()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
            // The form draws it, but not before the first search is done.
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
