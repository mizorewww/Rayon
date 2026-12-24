//
//  Launcher+macOS.swift
//  Rayon
//
//  A field over the window with what matches under it: + starts a session,
//  ⇧⌘P runs a command. ↑ and ↓ choose, ↩ runs, esc goes back.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    enum Launcher {
        case newSession
        case commands
    }

    struct LauncherItem: Identifiable {
        let id: String
        let group: LocalizedStringResource
        let title: String
        var isTitleRedacted = false
        var detail = ""
        var isDetailRedacted = false
        let systemImage: String
        /// The server the item leads to, for its other tools.
        var machine: RDMachine.ID?
        let run: () -> Void
    }

    extension LauncherItem {
        @MainActor init(terminalOn machine: RDMachine, in group: LocalizedStringResource, redaction: RDMachine.RedactedLevel) {
            self.init(
                id: machine.id.uuidString, group: group,
                title: machine.name, isTitleRedacted: redaction == .all,
                detail: machine.addressLabel, isDetailRedacted: redaction != .none && !machine.isUURemoteDevice,
                systemImage: machine.isUURemoteDevice ? "display" : "server.rack",
                machine: machine.id
            ) {
                AppRouter.shared.openTerminal(machine: machine.id, another: true)
            }
        }
    }

    extension RayonStore {
        /// The servers a launcher finds: first those whose name begins with
        /// the text, then those with it in the name, then the others.
        func servers(launching text: String) -> [RDMachine] {
            let found = machines.compactMap { machine -> (rank: Int, machine: RDMachine)? in
                if let range = machine.name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) {
                    return (range.lowerBound == machine.name.startIndex ? 0 : 1, machine)
                }
                // Not what a row does not show and nobody wrote, such as the
                // SSH banner: every server has an "s" in it.
                let others = [machine.addressLabel, machine.uuDeviceAlias, machine.comment]
                return others.contains { $0.localizedStandardContains(text) } ? (2, machine) : nil
            }
            return found.sorted {
                $0.rank == $1.rank ? $0.machine.name.localizedStandardCompare($1.machine.name) == .orderedAscending : $0.rank < $1.rank
            }.map(\.machine)
        }
    }

    struct LauncherPanel<Footer: View>: View {
        let prompt: LocalizedStringKey
        let width: CGFloat
        @Binding var query: String
        let items: [LauncherItem]
        let close: () -> Void
        /// Which keys do what with the item chosen.
        @ViewBuilder let footer: (LauncherItem?) -> Footer
        @State private var selection: LauncherItem.ID?
        @FocusState private var isFocused: Bool

        private var current: LauncherItem? {
            items.first { $0.id == selection } ?? items.first
        }

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: RX.Space.s2) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(prompt, text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .autocorrectionDisabled()
                        .focused($isFocused)
                        .onKeyPress(.upArrow) { move(-1) }
                        .onKeyPress(.downArrow) { move(1) }
                        .onSubmit { if let current { run(current) } }
                        .onExitCommand(perform: close)
                }
                .padding(.horizontal, RX.Space.s4)
                .frame(height: 46)
                Hairline()
                if items.isEmpty {
                    Text("Nothing matches “\(query)”")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 90)
                } else {
                    list
                }
                Hairline()
                footer(current)
                    .buttonStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, RX.Space.s4)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
            .frame(width: width)
            .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.rxHairline)
            }
            .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
            .onAppear { isFocused = true }
            .onChange(of: query) { selection = nil }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }

        private var list: some View {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index == 0 || items[index - 1].group.key != item.group.key {
                                Text(item.group)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, RX.Space.s2)
                                    .padding(.top, index == 0 ? RX.Space.s1 : RX.Space.s3)
                                    .padding(.bottom, RX.Space.s1)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            LauncherRow(item: item, isSelected: item.id == current?.id, close: close) { run(item) }
                                .id(item.id)
                        }
                    }
                    .padding(RX.Space.s2)
                }
                // The Mac's lasting scroll bar has a track of its own color.
                .scrollIndicators(.never)
                .frame(maxHeight: 400)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: selection) { _, selection in
                    if let selection { reader.scrollTo(selection) }
                }
            }
        }

        private func move(_ offset: Int) -> KeyPress.Result {
            guard let current, let index = items.firstIndex(where: { $0.id == current.id }) else { return .handled }
            selection = items[(index + offset + items.count) % items.count].id
            return .handled
        }

        private func run(_ item: LauncherItem) {
            close()
            // Once the terminal behind has the keyboard back: what runs may
            // want it for a field of its own.
            Task { item.run() }
        }
    }

    private struct LauncherRow: View {
        let item: LauncherItem
        let isSelected: Bool
        let close: () -> Void
        let run: () -> Void
        @State private var isHovered = false

        /// The server's other tools take the place of its address.
        private var tools: [ServerTool] {
            guard isHovered || isSelected, let machine = item.machine.flatMap(RayonStore.shared.machine) else { return [] }
            return ServerTool.available(for: machine).filter { $0 != .terminal }
        }

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                Button(action: run) {
                    HStack(spacing: RX.Space.s2) {
                        Image(systemName: item.systemImage)
                            .foregroundStyle(.rxAccent)
                            .frame(width: 20)
                        RedactableText(item.title, redacted: item.isTitleRedacted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: RX.Space.s2)
                        if tools.isEmpty {
                            RedactableText(item.detail, redacted: item.isDetailRedacted)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                ForEach(tools) { tool in
                    Button {
                        close()
                        if let machine = item.machine { tool.show(machine) }
                    } label: {
                        Image(systemName: tool.systemImage)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(HoverIconButtonStyle())
                    .help(tool.title)
                    .accessibilityLabel(tool.title)
                }
            }
            .padding(.horizontal, RX.Space.s2)
            .frame(height: 32)
            .background(
                isSelected ? Color.rxRowSelected : isHovered ? .rxRowHover : .clear,
                in: RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
            )
            .onHover { isHovered = $0 }
        }
    }

    /// What a key does with the item chosen.
    struct LauncherHint: View {
        let keys: String
        let title: LocalizedStringResource

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                KeyHint(keys)
                Text(title)
            }
            .fixedSize()
        }
    }

    // MARK: - New session

    /// + and ⌘N: a terminal on this Mac, to any server or to one typed as user@host,
    /// without leaving the page in front.
    struct NewSessionPanel: View {
        let close: () -> Void
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @AppSetting(AppSettings.shortcuts) private var shortcuts
        @State private var query = ""

        var body: some View {
            LauncherPanel(prompt: "Search servers, or type user@host", width: 480, query: $query, items: items, close: close) { item in
                HStack(spacing: RX.Space.s4) {
                    LauncherHint(keys: "↩", title: ServerTool.terminal.title)
                        .opacity(item == nil ? 0.5 : 1)
                    tool(.files, keys: "⌘↩", modifiers: .command, on: item?.machine)
                    tool(.monitor, keys: "⌥↩", modifiers: .option, on: item?.machine)
                    Spacer(minLength: 0)
                    Button {
                        close()
                        ServerActions.create()
                    } label: {
                        if let keys = shortcuts[.newServer] {
                            LauncherHint(keys: keys.text, title: "New Server…")
                        } else {
                            Text("New Server…")
                        }
                    }
                }
            }
        }

        private func tool(_ tool: ServerTool, keys: String, modifiers: EventModifiers, on machine: RDMachine.ID?) -> some View {
            Button {
                guard let machine else { return }
                close()
                tool.show(machine)
            } label: {
                LauncherHint(keys: keys, title: tool.title)
            }
            .keyboardShortcut(.return, modifiers: modifiers)
            .disabled(machine == nil)
        }

        private var items: [LauncherItem] {
            let typed = query.trimmingCharacters(in: .whitespaces)
            var items: [LauncherItem] = []
            if let command = SSHCommandReader(quickConnect: typed) {
                items.append(LauncherItem(id: "connect", group: "Quick Connect", title: command.command, systemImage: "terminal") {
                    AppRouter.shared.openTerminal(command: command)
                })
            }
            let local = String(localized: "New Local Terminal")
            let thisMac = LauncherItem(id: "local", group: "This Mac", title: local, detail: shortcuts[.newLocalTerminal]?.text ?? "", systemImage: "laptopcomputer") {
                AppRouter.shared.openLocalTerminal(another: true)
            }
            if typed.isEmpty {
                items.append(thisMac)
                let machines = store.machines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                let recents = store.recentRecord.prefix(4).compactMap(item(for:))
                items += recents
                let shown = Set(recents.compactMap(\.machine))
                items += machines.filter { !shown.contains($0.id) }.map(server)
            } else {
                items += store.servers(launching: typed).map(server)
                let names = [local, String(localized: "This Mac"), ProcessInfo.processInfo.localHostName]
                if names.contains(where: { $0.localizedStandardContains(typed) }) { items.append(thisMac) }
            }
            return items
        }

        private func item(for recent: RayonStore.RecentConnection) -> LauncherItem? {
            switch recent {
            case let .machine(id):
                store.machine(id).map { LauncherItem(terminalOn: $0, in: "Recent", redaction: redaction) }
            case let .command(command):
                LauncherItem(
                    id: command.command, group: "Recent",
                    title: command.title, isTitleRedacted: redaction != .none,
                    systemImage: "terminal"
                ) {
                    AppRouter.shared.openTerminal(command: command)
                }
            }
        }

        private func server(_ machine: RDMachine) -> LauncherItem {
            LauncherItem(terminalOn: machine, in: "Servers", redaction: redaction)
        }
    }

    // MARK: - Over the window

    /// The launcher asked for in this window.
    struct LauncherOverlay: ViewModifier {
        @ObservedObject private var router = AppRouter.shared
        @StateObject private var anchor = WindowAnchor()

        private var launcher: Launcher? {
            router.launcher.flatMap { $0.window == nil || $0.window == anchor.window?.windowNumber ? $0.kind : nil }
        }

        func body(content: Content) -> some View {
            content
                .background(WindowReader(anchor: anchor))
                .overlay {
                    if let launcher {
                        ZStack(alignment: .top) {
                            // Clear, but takes the click that closes the panel.
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture(perform: router.closeLauncher)
                                .accessibilityHidden(true)
                            switch launcher {
                            case .newSession:
                                NewSessionPanel(close: router.closeLauncher)
                                    .padding(.top, RX.Space.s2)
                            case .commands:
                                CommandPalette(close: router.closeLauncher)
                                    .padding(.top, RX.Space.s2)
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .animation(.rxQuick, value: launcher)
                // Another page was asked for with a shortcut. A view can hear
                // of a page late, with a panel opened on it since.
                .onChange(of: router.route) { if launcher != nil, router.launcherPage != router.route { router.closeLauncher() } }
        }
    }

#endif
