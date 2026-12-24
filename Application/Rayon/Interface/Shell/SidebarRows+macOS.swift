//
//  SidebarRows+macOS.swift
//  Rayon
//
//  The sidebar's hosts and the sessions open on them. A row says something
//  at its end only when its session wants to be looked at.
//

#if os(macOS)
    import Combine
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import RayonTerminal
    import SwiftUI
    import UniformTypeIdentifiers

    // MARK: - Hosts

    /// The host a group of rows is open on, with + to open more on it.
    struct OpenHostHeader: View {
        let host: OpenHost
        let isCollapsed: Bool
        @ObservedObject private var terminals = TerminalManager.shared
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var trouble: LocalizedStringResource?
        @State private var isHovered = false

        private var contexts: [TerminalContext] {
            terminals.sessionContexts.filter { $0.owner == host.owner }
        }

        private var files: [FileTransferContext] {
            FileTransferManager.shared.transfers.filter { host.routes.contains(.transfer($0.id)) }
        }

        private var monitors: [MonitorSession] {
            MonitorCenter.shared.sessions.filter { host.routes.contains(.monitor($0.id)) }
        }

        private var title: String { host.owner.title }
        private var shownTitle: String { host.owner.isHidden(by: redaction) ? RDMachine.hiddenName : title }

        private var systemImage: String {
            switch host.owner {
            case let .server(id):
                ActiveSessionDirectory.machineSummary(for: id)?.isUURemoteDevice == true ? "display" : "server.rack"
            case .command: "terminal"
            case .local: "laptopcomputer"
            }
        }

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                Label {
                    RedactableText(title, redacted: host.owner.isHidden(by: redaction))
                        // The list's own for a header is too faint to read.
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(.rxAccent)
                }
                Spacer(minLength: 0)
                if isHovered {
                    Menu { openItems } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Open on \(shownTitle)")
                    .accessibilityLabel("Open on \(shownTitle)")
                } else if let trouble {
                    Text(trouble)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .fixedSize()
                        // Above what the rows end with.
                        .padding(.trailing, RX.Space.s3)
                } else if isCollapsed {
                    Text(host.routes.count, format: .number)
                        .monospacedDigit()
                        .padding(.trailing, RX.Space.s3)
                }
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .contextMenu { openItems }
            // Its sessions' own, which do not redraw the header.
            .onReceive(changes.receive(on: DispatchQueue.main)) { trouble = currentTrouble }
            // Of the last one closed, nothing more is heard.
            .onChange(of: host.routes) { trouble = currentTrouble }
        }

        /// Whenever a session on it may think otherwise of the connection.
        private var changes: some Publisher<Void, Never> {
            Publishers.MergeMany(
                contexts.flatMap { [$0.$phase.map { _ in () }.eraseToAnyPublisher(), $0.$silentSince.map { _ in () }.eraseToAnyPublisher()] }
                    + files.flatMap { [$0.$connected.map { _ in () }.eraseToAnyPublisher(), $0.$processConnection.map { _ in () }.eraseToAnyPublisher()] }
                    + monitors.map { $0.$phase.map { _ in () }.eraseToAnyPublisher() }
            )
        }

        /// The worst its sessions say of the connection to it.
        private var currentTrouble: LocalizedStringResource? {
            if contexts.contains(where: \.isReconnecting) || files.contains(where: \.isReconnecting) { return "Reconnecting" }
            // One that is connected shows that the server is there.
            let isThere = contexts.contains { $0.phase == .running } || files.contains(where: \.connected)
                || monitors.contains { $0.phase == .connected }
            if !isThere, contexts.contains(where: \.isDisconnected) || files.contains(where: \.isDisconnected) || monitors.contains(where: \.isDisconnected) {
                return "Disconnected"
            }
            if contexts.contains(where: { $0.silentSince != nil }) || monitors.contains(where: \.isChecking) { return "Checking…" }
            return nil
        }

        @ViewBuilder private var openItems: some View {
            Button("New Terminal", systemImage: ServerTool.terminal.systemImage) {
                AppRouter.shared.newTerminal(on: host.owner)
            }
            if case let .server(id) = host.owner {
                if let summary = ActiveSessionDirectory.machineSummary(for: id) {
                    ForEach(ServerTool.available(for: summary).filter { $0 != .terminal }) { tool in
                        Button(tool.openTitle, systemImage: tool.systemImage) { tool.show(id) }
                    }
                }
                if RayonStore.shared.machine(id) != nil {
                    Divider()
                    Button("Edit Server…", systemImage: "pencil") { ServerActions.edit(id) }
                }
            }
            if !host.routes.isEmpty {
                Divider()
                Button("Close All…", systemImage: "xmark") { closeAll() }
            }
        }

        private func closeAll() {
            let unsaved = host.routes.contains { route in
                guard case let .editor(id) = route else { return false }
                return EditorCenter.shared.workspaces.first { $0.id == id }?.hasUnsavedChanges ?? false
            }
            ActiveSessionDirectory.confirmClosing(everythingOn: shownTitle, losingChanges: unsaved) {
                AppRouter.shared.closeAll(host.owner)
            }
        }
    }

    /// Stands under this Mac while nothing is open on it.
    struct NewLocalTerminalRow: View {
        var body: some View {
            Button { AppRouter.shared.openLocalTerminal(another: true) } label: {
                Label {
                    Text("New Terminal")
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: ServerTool.terminal.systemImage)
                        .foregroundStyle(.rxAccent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .selectionDisabled()
            .help(.newLocalTerminal)
        }
    }

    // MARK: - Sessions

    /// The row of an open session. Each kind observes its own session, so a
    /// new title redraws one row and nothing else.
    struct SessionRow: View {
        let route: Route
        /// The terminal in front, which another can be split with.
        let front: TerminalContext?
        let bracket: SplitBracket.Part?
        let shortcut: String?
        let page: TerminalPageModel

        var body: some View {
            switch route {
            case let .terminal(id):
                if let context = TerminalManager.shared.sessionContexts.first(where: { $0.id == id }) {
                    TerminalRow(context: context, front: front, bracket: bracket, shortcut: shortcut, page: page)
                }
            case let .transfer(id):
                if let context = FileTransferManager.shared.transfers.first(where: { $0.id == id }) {
                    FilesRow(context: context, shortcut: shortcut)
                }
            case let .editor(id):
                EditorRow(id: id, shortcut: shortcut)
            case let .monitor(id):
                if let session = MonitorCenter.shared.session(withID: id) {
                    MonitorRow(session: session, shortcut: shortcut)
                }
            case let .desktop(id):
                if let session = RemoteDesktopManager.shared.session(withID: id) {
                    DesktopRow(session: session, shortcut: shortcut)
                }
            default:
                EmptyView()
            }
        }
    }

    private struct TerminalRow: View {
        @ObservedObject var context: TerminalContext
        /// Its name has a number while its host has another terminal.
        @ObservedObject private var terminals = TerminalManager.shared
        let front: TerminalContext?
        let bracket: SplitBracket.Part?
        let shortcut: String?
        @Bindable var page: TerminalPageModel

        /// In a split with terminals of another host, which no bracket joins.
        private var split: TerminalManager.SplitGroup? {
            bracket == nil ? TerminalManager.shared.splitGroup(containing: context.id) : nil
        }

        var body: some View {
            let title = context.tabTitle
            RowFrame(closeTitle: "Close \(title)", shortcut: shortcut) {
                TerminalSessionActions.close(context)
            } label: {
                Label {
                    if page.renaming == context.id {
                        RenameField(context: context, title: title) { page.renaming = nil }
                    } else {
                        Text(title)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(context.closed ? .secondary : .primary)
                    }
                } icon: {
                    SidebarIcon(split?.orientation.systemImage ?? ServerTool.terminal.systemImage)
                }
            } status: {
                TerminalRowStatus(context: context)
            }
            .overlay(alignment: .leading) {
                if let bracket { SplitBracket(part: bracket) }
            }
            .help(title)
            .simultaneousGesture(TapGesture(count: 2).onEnded { page.renaming = context.id })
            .contextMenu { TerminalMenu(context: context, front: front, page: page) }
            .onDrag {
                page.draggedTabID = context.id
                return NSItemProvider(dragging: context.id, as: .rayonTerminal)
            }
            .onDrop(of: [.rayonTerminal], delegate: TerminalTabDropDelegate(targetID: context.id, draggedID: $page.draggedTabID))
        }
    }

    /// Nothing while all is well.
    private struct TerminalRowStatus: View {
        @ObservedObject var context: TerminalContext

        var body: some View {
            switch context.phase {
            case .connecting:
                StatusSpinner("Connecting")
            case .reconnecting:
                StatusSpinner("Reconnecting")
            case .ended:
                DisconnectedMark(isLost: context.phase != .ended(.closed))
            case .running:
                if context.silentSince != nil {
                    StatusSpinner("Checking the connection…")
                } else if context.isMuted {
                    Text("Muted")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if let progress = context.progress {
                    ProgressStatus(progress: progress)
                } else if let event = context.unseen {
                    Image(systemName: "bell.badge.fill")
                        .foregroundStyle(.orange)
                        .help(event.title)
                        .accessibilityLabel(event.title)
                }
            }
        }
    }

    private struct StatusSpinner: View {
        let label: LocalizedStringKey

        init(_ label: LocalizedStringKey) { self.label = label }

        var body: some View {
            ProgressView()
                .controlSize(.mini)
                .help(label)
                .accessibilityLabel(label)
        }
    }

    private struct DisconnectedMark: View {
        /// Not closed by anybody: the person is to see it.
        let isLost: Bool

        var body: some View {
            Image(systemName: "bolt.slash")
                .foregroundStyle(isLost ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .help("Disconnected")
                .accessibilityLabel("Disconnected")
        }
    }

    private struct ProgressStatus: View {
        let progress: TerminalProgress

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                if let percent = progress.percent {
                    Text(Double(percent) / 100, format: .percent)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    ring(Double(percent) / 100)
                } else if progress.state == .failed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityLabel("Failed")
                } else {
                    ProgressView()
                }
            }
            .controlSize(.mini)
        }

        /// The system's own ring takes no tint on the Mac, and its state is in
        /// the color.
        private func ring(_ done: Double) -> some View {
            Circle()
                .stroke(.quaternary, lineWidth: 2)
                .overlay {
                    Circle()
                        .trim(from: 0, to: done)
                        .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 11, height: 11)
                .padding(1)
                .accessibilityHidden(true)
        }

        private var tint: Color {
            switch progress.state {
            case .running: .rxAccent
            case .paused: .orange
            case .failed: .red
            }
        }
    }

    private struct FilesRow: View {
        @ObservedObject var context: FileTransferContext
        let shortcut: String?

        var body: some View {
            ToolRow(tool: .files, title: context.folderTitle, isOver: context.isDisconnected, closeTitle: "Close Files", shortcut: shortcut) {
                FileTransferSessionActions.close(context)
            } status: {
                if context.isReconnecting {
                    StatusSpinner("Reconnecting")
                } else if context.processConnection {
                    StatusSpinner("Connecting")
                } else if context.isDisconnected {
                    DisconnectedMark(isLost: true)
                }
            }
        }
    }

    private struct MonitorRow: View {
        @ObservedObject var session: MonitorSession
        let shortcut: String?

        var body: some View {
            ToolRow(tool: .monitor, title: nil, isOver: session.isDisconnected, closeTitle: "Close Monitor", shortcut: shortcut) {
                MonitorCenter.shared.end(session.id)
            } status: {
                switch session.phase {
                case .connecting: StatusSpinner("Connecting")
                case .checking: StatusSpinner("Checking the connection…")
                // It goes on trying.
                case .failed: DisconnectedMark(isLost: true)
                case .connected, .unavailable, .closed: EmptyView()
                }
            }
        }
    }

    /// An editor closed and opened again is another one with the same id, its
    /// Files session's.
    private struct EditorRow: View {
        let id: EditorWorkspace.ID
        let shortcut: String?
        @ObservedObject private var editors = EditorCenter.shared

        var body: some View {
            if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                OpenEditorRow(workspace: workspace, shortcut: shortcut)
            }
        }
    }

    private struct OpenEditorRow: View {
        @ObservedObject var workspace: EditorWorkspace
        let shortcut: String?

        var body: some View {
            ToolRow(tool: .editor, title: workspace.current?.name, isOver: false, closeTitle: "Close Editor", shortcut: shortcut) {
                EditorSessionActions.close(workspace)
            } status: {}
        }
    }

    private struct DesktopRow: View {
        @ObservedObject var session: RemoteDesktopSession
        let shortcut: String?

        var body: some View {
            ToolRow(tool: .desktop, title: nil, isOver: session.phase.isTerminal, closeTitle: "Close Desktop", shortcut: shortcut) {
                RemoteDesktopManager.shared.end(session.id)
            } status: {
                if session.phase.isTerminal {
                    DisconnectedMark(isLost: false)
                } else if session.phase != .connected, session.phase != .idle {
                    StatusSpinner("Connecting")
                }
            }
        }
    }

    /// Files, the editor, the monitor or the desktop of a server.
    private struct ToolRow<Status: View>: View {
        let tool: ServerTool
        /// What it shows, when that says more than the tool's name.
        let title: String?
        /// Its connection has ended, as a terminal's that is over.
        let isOver: Bool
        let closeTitle: LocalizedStringResource
        let shortcut: String?
        let close: () -> Void
        @ViewBuilder let status: Status

        var body: some View {
            RowFrame(closeTitle: closeTitle, shortcut: shortcut, close: close) {
                Label {
                    Text(title ?? String(localized: tool.title))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .foregroundStyle(isOver ? .secondary : .primary)
                } icon: {
                    SidebarIcon(tool.systemImage)
                }
            } status: {
                status
            }
            .help(title ?? String(localized: tool.title))
            .contextMenu { Button(closeTitle, action: close) }
        }
    }

    /// A row's end shows its status, its close button under the pointer, or
    /// its shortcut while ⌘ is held.
    private struct RowFrame<RowLabel: View, Status: View>: View {
        let closeTitle: LocalizedStringResource
        let shortcut: String?
        let close: () -> Void
        @ViewBuilder let label: RowLabel
        @ViewBuilder let status: Status
        @State private var isHovered = false

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                label
                Spacer(minLength: 0)
                if let shortcut {
                    Text(shortcut)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                } else if isHovered {
                    Button(action: close) {
                        Label(closeTitle, systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .help(closeTitle)
                } else {
                    status
                }
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
        }
    }

    /// In the accent color, in a window behind too, where the list would draw
    /// it gray; white on the fill of a row chosen with the keyboard.
    struct SidebarIcon: View {
        let name: String
        @Environment(\.backgroundProminence) private var backgroundProminence

        init(_ name: String) { self.name = name }

        var body: some View {
            Image(systemName: name)
                .foregroundStyle(backgroundProminence == .increased ? .white : Color.rxAccent)
        }
    }

    // MARK: - Renaming

    private struct RenameField: View {
        let context: TerminalContext
        let title: String
        let done: () -> Void
        @State private var name = ""
        @State private var isCancelled = false
        @FocusState private var isFocused: Bool

        var body: some View {
            TextField("Name", text: $name, prompt: Text(title))
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onAppear {
                    name = title
                    // As its host unfolds, the row is not in the window yet.
                    Task { isFocused = true }
                }
                .onSubmit { isFocused = false }
                .onExitCommand {
                    isCancelled = true
                    isFocused = false
                }
                .onChange(of: isFocused) { _, isFocused in
                    if !isFocused { finish() }
                }
        }

        /// An empty name gives the title back to the shell.
        private func finish() {
            let name = name.trimmingCharacters(in: .whitespaces)
            if !isCancelled, name != title { context.customTitle = name.isEmpty ? nil : name }
            done()
            AppRouter.shared.terminalInFront?.setShown(true, focus: true)
        }
    }

    // MARK: - Splits

    /// Joins the rows of the terminals shown side by side.
    struct SplitBracket: View {
        enum Part { case first, middle, last }

        let part: Part

        var body: some View {
            Line(part: part)
                .stroke(.tertiary, lineWidth: 1.5)
                .frame(width: 4)
                // Out into the gaps between the rows.
                .padding(.vertical, -7)
                .offset(x: -7)
                .accessibilityHidden(true)
        }

        private struct Line: Shape {
            let part: Part

            func path(in rect: CGRect) -> Path {
                Path { path in
                    switch part {
                    case .first:
                        path.move(to: CGPoint(x: rect.maxX, y: rect.midY))
                        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.midY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: 4)
                        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                    case .middle:
                        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                    case .last:
                        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.midY), tangent2End: CGPoint(x: rect.maxX, y: rect.midY), radius: 4)
                        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                    }
                }
            }
        }
    }

    // MARK: - Menu

    /// What can be done with a terminal from the sidebar or the tab strip,
    /// while `front` is the terminal in front.
    struct TerminalMenu: View {
        @ObservedObject var context: TerminalContext
        let front: TerminalContext?
        let page: TerminalPageModel

        var body: some View {
            Section {
                Button("Rename…") { page.renaming = context.id }
                Button(context.isMuted ? "Unmute Alerts" : "Mute Alerts") { context.isMuted.toggle() }
                Button(context.unseen == nil ? "Mark as Unread" : "Mark as Read") { context.setUnread(context.unseen == nil) }
                    .disabled(context.isMuted)
            }
            Section {
                Button("Split Right") { TerminalPage.split(context, .horizontal) }
                Button("Split Down") { TerminalPage.split(context, .vertical) }
                Button("Split with Server…") { TerminalPage.splitWithServer(context: context) }
                if let front, front != context {
                    Button("Split Right with Current Terminal") { join(front, .horizontal) }
                    Button("Split Down with Current Terminal") { join(front, .vertical) }
                }
                if TerminalManager.shared.splitGroup(containing: context.id) != nil {
                    Button("Move Out of Split") {
                        withAnimation(.rxMove) { TerminalManager.shared.ungroupSession(context.id) }
                    }
                }
            }
            Section {
                if context.closed { Button("Reconnect") { context.reconnect() } }
                Button("Close") { TerminalSessionActions.close(context) }
            }
        }

        private func join(_ front: TerminalContext, _ orientation: TerminalManager.SplitOrientation) {
            withAnimation(.rxMove) {
                TerminalManager.shared.groupSessions(anchorID: front.id, newID: context.id, orientation: orientation)
            }
        }
    }

    extension TerminalContext {
        /// Its connection was lost and not made again, or could not be made.
        var isDisconnected: Bool {
            switch phase {
            case .ended(.lost), .ended(.failed): true
            default: false
            }
        }
    }

    extension FileTransferContext {
        /// Its connection was lost, or could not be made.
        var isDisconnected: Bool { !connected && !processConnection && !isProgressRunning }
    }

    extension MonitorSession {
        /// Its last try to reach the server failed; it goes on trying.
        var isDisconnected: Bool {
            if case .failed = phase { true } else { false }
        }
    }

    extension TerminalEvent {
        /// Why a terminal waits to be looked at.
        var title: LocalizedStringKey {
            switch self {
            case .bell: "Bell"
            case .commandFinished: "A command finished"
            case .commandFailed: "A command failed"
            case .message: "New message"
            case .connectionLost: "Connection lost"
            }
        }
    }

#endif
