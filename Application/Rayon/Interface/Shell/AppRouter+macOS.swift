//
//  AppRouter+macOS.swift
//  Rayon
//
//  The main window's navigation state and the actions that open sessions.
//

#if os(macOS)
    import Combine
    import MachineStatusView
    import RayonModule
    import RayonTerminal
    import SwiftUI

    enum Route: Hashable {
        case home
        case servers
        case identities
        case snippets
        case portForward
        case terminal(UUID)
        case monitor(UUID)
        case transfer(UUID)
        /// A server's editor, by the id of the SFTP session it works over.
        case editor(UUID)
        /// A server's remote desktop, by the RemoteDesktopSession id.
        case desktop(UUID)
    }

    /// The router and everything it publishes are main-thread state, like the
    /// interface it drives.
    @MainActor
    final class AppRouter: ObservableObject {
        static let shared = AppRouter()

        @Published var route: Route = .home {
            didSet {
                if !route.isSession { lastPlace = route }
                if route != oldValue { behindLauncher = nil }
            }
        }
        /// The last page that is not a session; closing the last session
        /// returns here.
        private(set) var lastPlace: Route = .home
        /// What is open, as the sidebar lists it: this Mac first, then the
        /// others, each in its place while anything is open on it.
        @Published private(set) var openHosts: [OpenHost] = []
        /// Every open session, from the top of the sidebar to its bottom.
        var openRoutes: [Route] { openHosts.flatMap(\.routes) }
        /// The sheets over the main windows and Settings, at most one per
        /// window, asked for from anywhere: a menu, a context menu, a command.
        @Published private(set) var sheets: [WindowSheet] = []
        /// The panel over a main window that starts a session.
        /// Its window is nil while it waits for one to open.
        @Published private(set) var launcher: (kind: Launcher, window: Int?)?
        /// The page it was opened on.
        private(set) var launcherPage: Route?
        /// What on the page had the keyboard before the panel's field.
        private weak var behindLauncher: NSView?
        /// The page Settings shows, kept from one launch to the next.
        /// Settings follows this itself, so a change of page does not go
        /// through every view that watches the router.
        let settingsNavigation = ConfigNavigation(
            UserDefaults.standard.string(forKey: AppRouter.settingsSelectionKey) ?? SettingsCategory.general
        ) {
            UserDefaults.standard.set($0, forKey: AppRouter.settingsSelectionKey)
        }
        var settingsSelection: String {
            get { settingsNavigation.selection }
            set { settingsNavigation.go(newValue) }
        }

        private static let settingsSelectionKey = "SettingsSelection"
        /// Opens a scene: SwiftUI hands it only to views and commands, so
        /// the main window, Settings and Settings… pass it on.
        var openWindow: OpenWindowAction?

        private var cancellables = Set<AnyCancellable>()

        private init() {
            Publishers.CombineLatest4(
                TerminalManager.shared.$sessionContexts,
                FileTransferManager.shared.$transfers,
                MonitorCenter.shared.$sessions,
                RemoteDesktopManager.shared.$sessions
            )
            .combineLatest(EditorCenter.shared.$workspaces)
            .sink { [weak self] sessions, editors in
                let (terminals, transfers, monitors, desktops) = sessions
                self?.list(
                    terminals.map { ($0.owner, .terminal($0.id)) }
                        + transfers.map { (.server($0.machine.id), .transfer($0.id)) }
                        + editors.map { (.server($0.context.machine.id), .editor($0.id)) }
                        + monitors.map { (.server($0.machine.id), .monitor($0.id)) }
                        + desktops.map { (.server($0.machine.id), .desktop($0.id)) }
                )
            }
            .store(in: &cancellables)
        }

        private func list(_ sessions: [(owner: SessionOwner, route: Route)]) {
            let open = Dictionary(grouping: sessions, by: \.owner)
            var owners = openHosts.map(\.owner).filter { open[$0] != nil }
            for session in sessions where !owners.contains(session.owner) { owners.append(session.owner) }
            owners = owners.filter { $0 == .local } + owners.filter { $0 != .local }
            let hosts = owners.map { OpenHost(owner: $0, routes: open[$0, default: []].map(\.route)) }
            guard hosts != openHosts else { return }
            // The session in front has closed.
            let next = route.isSession && !sessions.contains { $0.route == route } ? neighbour(of: route) ?? lastPlace : route
            openHosts = hosts
            if next != route { route = next }
        }

        /// What comes to the front when `route` closes: the next pane of its
        /// split, else the next session of its host, else the next one in the
        /// sidebar.
        private func neighbour(of route: Route) -> Route? {
            var split: [Route] = []
            if case let .terminal(id) = route {
                split = TerminalManager.shared.splitGroup(containing: id)?.memberIDs.map(Route.terminal) ?? []
            }
            let host = openHosts.first { $0.routes.contains(route) }?.routes ?? []
            guard let rows = [split, host, openRoutes].first(where: { $0.count > 1 }),
                  let index = rows.firstIndex(of: route) else { return nil }
            return index + 1 < rows.count ? rows[index + 1] : rows[index - 1]
        }

        private var opensAutomatically: Bool {
            AppSettings.showsSessionOnConnect.value
        }

        // MARK: - Session actions

        /// - Parameter another: open one more terminal even when one is open,
        ///   without asking.
        func openTerminal(machine: RDMachine.ID, another: Bool = false) {
            // A UU Remote device may have sessions to resume: asked first, for
            // another tab (⌘T, +) too.
            guard let object = RayonStore.shared.machine(machine), object.isUURemoteDevice else {
                openTerminal(machine: machine, resuming: nil, another: another)
                return
            }
            let pick = {
                AppRouter.shared.present { dismiss in
                    UURemoteSessionPickerSheet(machine: object) { choice in
                        dismiss()
                        switch choice {
                        case .new: self.openTerminal(machine: machine, resuming: nil, another: true)
                        case let .resume(id): self.openTerminal(machine: machine, resuming: id, another: true)
                        case nil: break
                        }
                    }
                }
            }
            if !another, TerminalManager.shared.sessionContexts.contains(where: { $0.machine.id == machine }) {
                Indicator.confirm(
                    message: "\(object.nameInSentences) already has a terminal open",
                    confirmTitle: "Open Another",
                    skippable: true
                ) { confirmed in
                    if confirmed { MainActor.assumeIsolated { pick() } }
                }
            } else {
                pick()
            }
        }

        private func openTerminal(machine: RDMachine.ID, resuming uuSession: UInt32?, another: Bool) {
            TerminalManager.shared.createSession(withMachineID: machine, force: another, resuming: uuSession) { [weak self] context in
                guard let self, self.opensAutomatically else { return }
                self.route = .terminal(context.id)
            }
        }

        func openTerminal(command: SSHCommandReader) {
            let context = TerminalManager.shared.createSession(withCommand: command)
            if opensAutomatically { route = .terminal(context.id) }
        }

        func openLocalTerminal(another: Bool = false) {
            if !another, let existing = TerminalManager.shared.sessionContexts.first(where: { $0.remoteType == .local && !$0.closed }) {
                route = .terminal(existing.id)
                return
            }
            let context = TerminalManager.shared.createLocalSession()
            if opensAutomatically { route = .terminal(context.id) }
        }

        func openMonitor(machine: RDMachine.ID) {
            do {
                let session = try MonitorCenter.shared.begin(for: machine)
                route = .monitor(session.id)
            } catch {
                Indicator.error(error.localizedDescription)
            }
        }

        /// Opens the server's remote desktop (VNC or UU Remote), reusing a live
        /// session. The session page reports "no remote desktop configured" on
        /// a server that has none, so callers do not have to check first.
        /// - Parameter viewOnly: watch the screen without sending input.
        func openDesktop(machine: RDMachine.ID, viewOnly: Bool = false) {
            guard let session = RemoteDesktopManager.shared.begin(for: machine) else { return }
            if viewOnly { session.viewOnly = true }
            route = .desktop(session.id)
        }

        func openFileTransfer(machine: RDMachine.ID) {
            let manager = FileTransferManager.shared
            if let existing = manager.transfers.first(where: { $0.machine.id == machine }) {
                route = .transfer(existing.id)
                return
            }
            manager.begin(for: machine)
            // Like Monitor, Files opens its page right away and connects in place.
            if let started = manager.transfers.last(where: { $0.machine.id == machine }) {
                route = .transfer(started.id)
            }
        }

        /// Shows the server's editor, connecting over SFTP if Files isn't open yet.
        @MainActor
        func openEditor(machine: RDMachine.ID) {
            let manager = FileTransferManager.shared
            if !manager.transfers.contains(where: { $0.machine.id == machine }) {
                manager.begin(for: machine)
            }
            if let context = manager.transfers.first(where: { $0.machine.id == machine }) {
                openEditor(context: context)
            }
        }

        /// Shows the editor of an SFTP session, with the file at `path` in front.
        @MainActor
        func openEditor(context: FileTransferContext, path: String? = nil) {
            let workspace = EditorCenter.shared.workspace(for: context)
            if let path { workspace.open(path: path) }
            route = .editor(context.id)
        }

        @MainActor
        func showInMenuBar(machine: RDMachine.ID) {
            MenubarTool.shared.createRuncat(for: machine)
        }

        /// Pick one or more servers, then open a terminal for each.
        @MainActor
        func openTerminals() {
            ServerPicker.present(title: "Open Terminals", confirmTitle: "Open") { machines in
                for machine in machines {
                    TerminalManager.shared.createSession(withMachineID: machine) { _ in }
                }
                if let first = TerminalManager.shared.sessionContexts.last(where: { machines.contains($0.machine.id) }),
                   self.opensAutomatically
                {
                    self.route = .terminal(first.id)
                }
            }
        }

        // MARK: - Sessions by server

        /// The remote desktop whose page is showing, if one is.
        var desktopInFront: RemoteDesktopSession? {
            guard case let .desktop(id) = route else { return nil }
            return RemoteDesktopManager.shared.session(withID: id)
        }

        /// The terminal whose page is showing, if one is.
        var terminalInFront: TerminalContext? {
            guard case let .terminal(id) = route else { return nil }
            return TerminalManager.shared.sessionContexts.first { $0.id == id }
        }

        func machine(for id: RDMachine.ID) -> RDMachine? {
            ActiveSessionDirectory.machine(for: id)
        }

        /// The host a session is open on.
        func owner(of route: Route) -> SessionOwner? {
            openHosts.first { $0.routes.contains(route) }?.owner
        }

        /// Closes every session of a server or Quick Connect command.
        @MainActor
        func closeAll(_ owner: SessionOwner) {
            for route in openHosts.first(where: { $0.owner == owner })?.routes ?? [] {
                switch route {
                case let .terminal(id):
                    if let context = TerminalManager.shared.sessionContexts.first(where: { $0.id == id }) {
                        TerminalManager.shared.closeSession(withContextID: context.id)
                    }
                case let .transfer(id):
                    FileTransferManager.shared.end(for: id)
                case let .editor(id):
                    EditorCenter.shared.end(id)
                case let .monitor(id):
                    MonitorCenter.shared.end(id)
                case let .desktop(id):
                    RemoteDesktopManager.shared.end(id)
                default:
                    break
                }
            }
        }

        /// ⌘T: another terminal to the server in front (from any of its pages),
        /// or to the same Quick Connect command; elsewhere, the picker.
        @MainActor
        func newTerminal() {
            guard !MainWindow.isShowingSheetOrModal else { return }
            if let owner = owner(of: route) {
                newTerminal(on: owner)
            } else {
                show(.newSession)
            }
        }

        /// One more terminal on a host something is open on.
        func newTerminal(on owner: SessionOwner) {
            switch owner {
            case let .server(id):
                openTerminal(machine: id, another: true)
            case .command:
                if let command = TerminalManager.shared.sessionContexts.first(where: { $0.owner == owner })?.command { openTerminal(command: command) }
            case .local:
                openLocalTerminal(another: true)
            }
        }

        /// The session `offset` places along from the one in front, wrapping
        /// around; from a page that is none, the first or the last.
        func showTab(_ offset: Int) {
            let open = openRoutes
            guard !open.isEmpty else { return }
            let current = open.firstIndex(of: route) ?? (offset > 0 ? -1 : open.count)
            route = open[(current + offset + open.count) % open.count]
        }

        /// ⌘W: closes the session page in front, as a browser closes its tab.
        @MainActor
        func closeTabInFront() {
            guard !MainWindow.isShowingSheetOrModal else { return }
            close(route)
        }

        /// Closes an open session, asking first when something would be lost.
        func close(_ route: Route) {
            switch route {
            case let .terminal(id):
                if let terminal = TerminalManager.shared.sessionContexts.first(where: { $0.id == id }) {
                    TerminalSessionActions.close(terminal)
                }
            case let .transfer(id):
                if let context = FileTransferManager.shared.transfers.first(where: { $0.id == id }) {
                    FileTransferSessionActions.close(context)
                }
            case let .editor(id):
                if let workspace = EditorCenter.shared.workspaces.first(where: { $0.id == id }) {
                    EditorSessionActions.close(workspace)
                }
            case let .monitor(id):
                MonitorCenter.shared.end(id)
            case let .desktop(id):
                RemoteDesktopManager.shared.end(id)
            default:
                break
            }
        }

        /// Shows `content` as a sheet on the main window in front; `dismiss`
        /// closes it. While that window shows a sheet, the request is
        /// refused: replacing the sheet would throw away what is typed in it.
        func present<Content: View>(@ViewBuilder _ content: @escaping (_ dismiss: @escaping () -> Void) -> Content) {
            let main = NSApp.mainWindow.flatMap { MainWindow.ordinaryWindows.contains($0) ? $0 : nil }
            let window = (main ?? MainWindow.ordinaryWindows.first(where: \.isVisible))?.windowNumber
            sheets.removeAll { sheet in
                sheet.window.map { NSApp.window(withWindowNumber: $0) == nil } ?? false
            }
            // One asked for before any window was on screen, and not yet
            // claimed by it, goes to the window in front now, unless that
            // window already shows one.
            if window != nil, !sheets.contains(where: { $0.window == window }),
               let index = sheets.firstIndex(where: { $0.window == nil }) {
                sheets[index].window = window
            }
            if let shown = sheets.first(where: { $0.window == window }) {
                if let number = shown.window { NSApp.window(withWindowNumber: number)?.makeKeyAndOrderFront(nil) }
                NSSound.beep()
                return
            }
            sheets.append(WindowSheet(window: window) { AnyView(content($0)) })
        }

        /// Shows a launcher over the main window in front; asked for again,
        /// it goes away.
        func show(_ kind: Launcher) {
            guard !MainWindow.isShowingSheetOrModal else { return }
            launcherPage = route
            let windows = MainWindow.ordinaryWindows
            let main = NSApp.mainWindow.flatMap { windows.contains($0) ? $0 : nil }
            guard let window = main ?? windows.first(where: \.isVisible) ?? windows.first(where: \.isMiniaturized) else {
                openWindow?(id: RayonApp.mainWindow)
                launcher = (kind, nil)
                return
            }
            if let launcher, launcher == (kind, window.windowNumber) { return closeLauncher() }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            if launcher == nil {
                // A field is typed into through the window's editor.
                let editor = (window.firstResponder as? NSText).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil }
                behindLauncher = editor ?? window.firstResponder as? NSView
                // One that connects now would take it back from the field.
                terminalInFront?.setShown(true, focus: false)
            }
            launcher = (kind, window.windowNumber)
        }

        /// Its field had the keyboard, which goes back to the page.
        func closeLauncher() {
            launcher = nil
            if let terminalInFront {
                terminalInFront.setShown(true, focus: true)
            } else if let behindLauncher {
                behindLauncher.window?.makeFirstResponder(behindLauncher)
            }
        }

        /// Something else in the window has the keyboard now.
        func leaveLauncher() {
            if launcher != nil { launcher = nil }
        }

        /// The sheet `window` shows, if any.
        func sheet(in window: NSWindow?) -> WindowSheet? {
            guard let window else { return nil }
            return sheets.first { $0.window == window.windowNumber }
        }

        /// Gives a sheet asked for with no window open to `window`, the
        /// first on screen to ask that shows none yet, so no other window
        /// shows it as well and none replaces its own.
        func claimSheet(for window: NSWindow?) {
            // A window has its number once it is on screen.
            guard let window, window.isVisible, window.windowNumber > 0,
                  !sheets.contains(where: { $0.window == window.windowNumber }),
                  let index = sheets.firstIndex(where: { $0.window == nil }) else { return }
            sheets[index].window = window.windowNumber
        }

        func dismissSheet(_ id: WindowSheet.ID) {
            sheets.removeAll { $0.id == id }
        }

        /// Shows the Settings window, at `category` if one is given, else
        /// at the page it showed last. Reuses the kept-warm `NSWindow` once
        /// created so reopening Settings takes < 0.2 ms with zero view rebuild.
        func openSettings(_ category: String? = nil) {
            if let category { settingsSelection = category }
            if let window = NSApp.windows.first(where: SettingsWindow.contains) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
                AppDelegate.shared?.updateActivationPolicy()
            } else {
                openWindow?(id: SettingsWindow.id)
            }
        }
    }

    struct WindowSheet: Identifiable {
        let id = UUID()
        /// The number of the window it shows in; nil, with no window open,
        /// shows it in the first one that opens.
        var window: Int?
        let content: (_ dismiss: @escaping () -> Void) -> AnyView
    }

    /// The host a group of session pages is open on: a server, a Quick Connect
    /// command by its `tabGroupKey` (it has no saved server to group under),
    /// or this Mac.
    enum SessionOwner: Hashable {
        case server(RDMachine.ID)
        case command(String)
        case local
    }

    /// A host with what is open on it: its terminals, then its files, editor,
    /// monitor and desktop.
    struct OpenHost: Identifiable, Equatable {
        let owner: SessionOwner
        let routes: [Route]

        var id: SessionOwner { owner }
    }

    extension TerminalContext {
        var owner: SessionOwner {
            switch remoteType {
            case .machine: .server(machine.id)
            case .command: .command(tabGroupKey)
            case .local: .local
            }
        }
    }

    extension Route {
        var isSession: Bool {
            switch self {
            case .terminal, .monitor, .transfer, .editor, .desktop: return true
            default: return false
            }
        }
    }

    enum SettingsCategory {
        static let general = "general"
        static let about = "about"
    }

#endif
