//
//  CommandPalette+macOS.swift
//  Rayon
//
//  ⇧⌘P: what is open, the servers, the commands and the snippets, all in
//  one field.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct CommandPalette: View {
        let close: () -> Void
        private var store: RayonStore { .shared }
        @ObservedObject private var router = AppRouter.shared
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @AppSetting(AppSettings.shortcuts) private var shortcuts
        @FocusedValue(\.terminalCommands) private var terminal
        @FocusedValue(\.editorCommands) private var editor
        @FocusedValue(\.fileBrowserCommands) private var files
        @FocusedValue(\.deleteSelection) private var deleteSelection
        @State private var query = ""

        var body: some View {
            LauncherPanel(prompt: "Search commands, terminals, servers and snippets", width: 580, query: $query, items: items, close: close) { item in
                let command = item.flatMap { AppCommand(rawValue: $0.id) }
                HStack(spacing: RX.Space.s4) {
                    LauncherHint(keys: "↩", title: "Run")
                        .opacity(item == nil ? 0.5 : 1)
                    Button {
                        guard let command else { return }
                        close()
                        AppRouter.shared.openShortcut(of: command)
                    } label: {
                        LauncherHint(keys: "⌥↩", title: "Change Shortcut")
                    }
                    .keyboardShortcut(.return, modifiers: .option)
                    .disabled(command == nil)
                }
            }
        }

        private var typed: String { query.trimmingCharacters(in: .whitespaces) }

        private var items: [LauncherItem] {
            // With nothing typed, the way back to what was in use and what
            // there is to do; the rest has its own pages.
            typed.isEmpty
                ? Array(open.prefix(4)) + commands + updates
                : open + servers + commands + updates + snippets
        }

        private func matches(_ texts: String...) -> Bool {
            typed.isEmpty || texts.contains { $0.localizedCaseInsensitiveContains(typed) }
        }

        private var open: [LauncherItem] {
            router.openHosts.flatMap { host in
                host.routes.filter { $0 != router.route }.compactMap { route in
                    guard let (title, tool) = route.session, matches(title, host.owner.title) else { return nil }
                    return LauncherItem(
                        id: "\(route)", group: "Open Now", title: title,
                        detail: host.owner.title, isDetailRedacted: host.owner.isHidden(by: redaction),
                        systemImage: tool.systemImage
                    ) {
                        router.route = route
                    }
                }
            }
        }

        private var servers: [LauncherItem] {
            store.machines
                .filter { $0.isQualifiedForSearch(text: typed) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { LauncherItem(terminalOn: $0, in: "Servers", redaction: redaction) }
        }

        private var commands: [LauncherItem] {
            let target = CommandTarget(terminal: terminal, editor: editor, files: files, deleteSelection: deleteSelection)
            return AppCommand.allCases.filter { $0 != .commandPalette }.compactMap { command in
                guard matches(command.title), let action = command.action(on: target) else { return nil }
                return LauncherItem(
                    id: command.rawValue, group: "Commands", title: command.title,
                    detail: command.hasKeys ? shortcuts[command]?.text ?? "" : "", systemImage: command.systemImage,
                    run: action
                )
            }
        }

        private var updates: [LauncherItem] {
            let title = String(localized: "Check for Updates…")
            guard UpdateManager.shared.canCheckForUpdates, matches(title) else { return [] }
            return [LauncherItem(id: "updates", group: "Commands", title: title, systemImage: "arrow.down.circle") {
                Task { await UpdateManager.shared.check() }
            }]
        }

        private var snippets: [LauncherItem] {
            store.snippets(matching: typed).map { snippet in
                let front = router.terminalInFront.flatMap { $0.closed ? nil : $0 }
                return LauncherItem(
                    id: snippet.id.uuidString, group: "Snippets", title: snippet.name,
                    detail: front == nil ? String(localized: "Run on servers…") : String(localized: "Run in this terminal"),
                    systemImage: "chevron.left.forwardslash.chevron.right"
                ) {
                    if let front {
                        front.insertBuffer(snippet.code.hasSuffix("\n") ? snippet.code : snippet.code + "\n")
                    } else {
                        SnippetActions.run(snippet.id)
                    }
                }
            }
        }
    }

    private extension AppCommand {
        var systemImage: String {
            switch self {
            case .commandPalette: "command"
            case .newSession: "plus"
            case .newWindow: "macwindow.badge.plus"
            case .newServer: "server.rack"
            case .showHome: "house"
            case .showServers: "server.rack"
            case .showIdentities: "person.badge.key"
            case .showSnippets: "chevron.left.forwardslash.chevron.right"
            case .showPortForward: "arrow.left.arrow.right"
            case .deleteSelection: "trash"
            case .toggleSidebar: "sidebar.left"
            case .settings: "gearshape"
            case .newTerminal: "terminal"
            case .newLocalTerminal: "laptopcomputer"
            case .openTerminals: "square.grid.2x2"
            case .closeTab, .closeFile: "xmark"
            case .renameTerminal: "pencil"
            case .muteTerminal: "bell.slash"
            case .reconnectTerminal, .reconnectDesktop: "bolt"
            case .previousTab, .goBack: "chevron.left"
            case .nextTab, .goForward: "chevron.right"
            case .findInTerminal: "magnifyingglass"
            case .smallerText: "textformat.size.smaller"
            case .largerText: "textformat.size.larger"
            case .actualSize: "textformat.size"
            case .splitRight: "rectangle.split.2x1"
            case .splitDown: "rectangle.split.1x2"
            case .splitWithServer: "rectangle.split.2x2"
            case .openFile: "doc"
            case .saveFile: "square.and.arrow.down"
            case .enclosingFolder: "arrow.up"
            case .goToFolder: "folder"
            case .reload, .refreshScreen: "arrow.clockwise"
            case .sendCtrlAltDelete: "keyboard"
            case .pasteToRemote: "doc.on.clipboard"
            case .copyRemoteClipboard: "doc.on.doc"
            case .toggleViewOnly: "eye"
            case .disconnectDesktop: "bolt.slash"
            }
        }
    }
#endif
