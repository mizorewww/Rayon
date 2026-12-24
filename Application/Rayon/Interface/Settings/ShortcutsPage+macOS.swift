//
//  ShortcutsPage+macOS.swift
//  Rayon
//
//  Settings › Shortcuts: the menu bar's commands and the terminal's own
//  shortcuts, found by name or by keys. A click on the keys records others.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import RayonTerminal
    import SwiftUI

    struct ShortcutsPage: View {
        @Binding var search: String
        @AppSetting(AppSettings.shortcuts, title: "Shortcut Change") private var shortcuts
        /// The command whose recorder is listening.
        @State private var recording: AppCommand?
        @State private var confirmsReset = false
        @FocusState private var isSearching: Bool
        @State private var searchMonitor: Any?
        @Environment(\.undoManager) private var undoManager

        /// The commands `query` finds; every one for an empty query.
        static func commands(for query: ShortcutQuery) -> [AppCommand] {
            let shortcuts = AppSettings.shortcuts.value
            return AppCommand.allCases.filter { query.matches($0.title, keys: shortcuts[$0]) }
        }

        /// Whether the page shows anything for `text`.
        static func answers(_ text: String) -> Bool {
            let query = ShortcutQuery(text)
            return !commands(for: query).isEmpty || TerminalSettings.shared.hasShortcuts(for: query)
        }

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: RX.Space.s3) {
                    SettingsSearchField(text: $search, prompt: "Search by name or key, such as ⌘D")
                        .focused($isSearching)
                    Button("Reset All…") { confirmsReset = true }
                        .disabled(shortcuts.isEmpty && !TerminalSettings.shared.hasOwnShortcuts)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, RX.Space.s2)
                Divider()
                if Self.answers(search) {
                    form
                } else {
                    ContentUnavailableView.search(text: search)
                        .frame(maxHeight: .infinity)
                }
            }
            .onChange(of: isSearching) { listen(isSearching) }
            .onDisappear { listen(false) }
            .confirmationDialog("Restore the default shortcuts?", isPresented: $confirmsReset) {
                Button("Restore Defaults", role: .destructive) {
                    shortcuts = CommandShortcuts()
                    TerminalSettings.shared.resetShortcuts()
                    undoManager?.setActionName(String(localized: "Restore Default Shortcuts"))
                }
            } message: {
                Text("Every command and the terminal go back to the shortcuts they came with, and so does Use Option as Alt.")
            }
        }

        /// Keys pressed in the search field are looked for rather than run:
        /// pressing ⌘D is how one types it.
        private func listen(_ isOn: Bool) {
            if let searchMonitor { NSEvent.removeMonitor(searchMonitor) }
            searchMonitor = isOn ? NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.window.map(SettingsWindow.contains) == true, let keys = KeyCombination(event), Self.canSearch(for: keys)
                else { return event }
                search = keys.text
                return nil
            } : nil
        }

        /// Not for the keys that edit the search, close the window or quit.
        private static func canSearch(for keys: KeyCombination) -> Bool {
            let editing: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .upArrow, .downArrow, .delete, .deleteForward, .home, .end]
            let pressed = keys.keyboardShortcut
            return pressed.modifiers.contains(.command) && !editing.contains(pressed.key)
                && keys != "super+w" && FixedShortcut.titles(using: keys, on: .places).isEmpty
        }

        private var form: some View {
            let query = ShortcutQuery(search)
            let found = Set(Self.commands(for: query))
            return Form {
                ForEach(AppCommand.Group.allCases) { group in
                    let commands = group.commands.filter(found.contains)
                    if !commands.isEmpty {
                        Section {
                            ForEach(commands) { row($0) }
                        } header: {
                            Text(group.title)
                        } footer: {
                            if group == .app { Text("While sessions are open, ⌘1 to ⌘9 go to them, in the order of the sidebar.") }
                        }
                    }
                }
                TerminalShortcutSections(query: query) { keys, isDefault in
                    shortcuts.commands(using: keys, on: .terminal, includingDefaults: !isDefault).map(\.title)
                        + (isDefault ? [] : FixedShortcut.titles(using: keys, on: .terminal))
                }
            }
            .settingsForm()
        }

        private func row(_ command: AppCommand) -> some View {
            ShortcutRow(
                shortcuts[command],
                usedBy: usedBy(command),
                isRecording: Binding(get: { recording == command }, set: { isOn in
                    if isOn { recording = command } else if recording == command { recording = nil }
                }),
                set: { shortcuts[command] = $0 },
                reset: shortcuts.isChanged(command) ? { shortcuts.reset(command) } : nil
            ) {
                Text(command.title)
            }
        }

        /// What else has the command's keys. The ones Rayon comes with are
        /// meant as they are, even where Ghostty has them too.
        private func usedBy(_ command: AppCommand) -> [String] {
            guard let keys = shortcuts[command] else { return [] }
            let isChanged = shortcuts.isChanged(command)
            var titles = shortcuts.commands(sharingKeysWith: command).map(\.title)
            if isChanged { titles += FixedShortcut.titles(using: keys, on: command.pages) }
            if command.pages.contains(.terminal) {
                titles += TerminalSettings.shared.shortcuts(using: keys, includingDefaults: isChanged)
            }
            return titles
        }
    }

    /// Commands found by the search over all of Settings; a click opens the
    /// page to change them.
    struct CommandSearchSection: View {
        let commands: [AppCommand]
        let show: () -> Void
        @AppSetting(AppSettings.shortcuts) private var shortcuts

        var body: some View {
            Section(SettingsPage.shortcuts.title) {
                ForEach(commands.prefix(8)) { command in
                    Button(action: show) {
                        LabeledContent(command.title) {
                            Text(shortcuts[command]?.text ?? "")
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    extension AppRouter {
        /// Opens Settings › Shortcuts at `command`, to change its keys.
        func openShortcut(of command: AppCommand) {
            settingsNavigation.pageSearch = command.title
            openSettings(SettingsPage.shortcuts.id)
        }
    }

    extension AppCommand.Group {
        var title: String {
            switch self {
            case .app: String(localized: "App")
            case .terminals: String(localized: "Terminals")
            case .panes: String(localized: "Panes")
            case .files: String(localized: "Files & Editor")
            case .remoteDesktop: String(localized: "Remote Desktop")
            }
        }
    }

    /// The menu items whose keys stay as they are, for a command recorded on
    /// them to say so.
    private struct FixedShortcut {
        let keys: KeyCombination
        let title: String
        var pages = AppCommand.Pages.every

        static func titles(using keys: KeyCombination, on pages: AppCommand.Pages) -> [String] {
            all.filter { $0.keys == keys && !$0.pages.isDisjoint(with: pages) }.map(\.title)
        }

        private static let all = [
            FixedShortcut(keys: "super+q", title: String(localized: "Quit Rayon")),
            FixedShortcut(keys: "super+h", title: String(localized: "Hide Rayon")),
            FixedShortcut(keys: "super+alt+h", title: String(localized: "Hide Others")),
            FixedShortcut(keys: "super+m", title: String(localized: "Minimize")),
            FixedShortcut(keys: "super+ctrl+f", title: String(localized: "Enter Full Screen")),
            FixedShortcut(keys: "super+z", title: String(localized: "Undo")),
            FixedShortcut(keys: "super+shift+z", title: String(localized: "Redo")),
            FixedShortcut(keys: "super+x", title: String(localized: "Cut")),
            FixedShortcut(keys: "super+c", title: String(localized: "Copy")),
            FixedShortcut(keys: "super+v", title: String(localized: "Paste")),
            FixedShortcut(keys: "super+a", title: String(localized: "Select All")),
            FixedShortcut(keys: "super+alt+n", title: String(localized: "Next Display"), pages: .desktop),
            FixedShortcut(keys: "super+9", title: String(localized: "Last Tab"), pages: .every.subtracting(.places)),
        ] + (1 ... 8).compactMap { index in
            KeyCombination(rawValue: "super+\(index)").map {
                FixedShortcut(keys: $0, title: String(localized: "Tab \(index)"), pages: .every.subtracting(.places))
            }
        }
    }
#endif
