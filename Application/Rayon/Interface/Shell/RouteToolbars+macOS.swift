//
//  RouteToolbars+macOS.swift
//  Rayon
//
//  What each page puts in the toolbar, behind the window and into its menu
//  commands.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct ShellLeadingToolbar: View {
        let route: Route
        let deckStore: ShellDeckStore
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var transfers = FileTransferManager.shared

        var body: some View {
            switch route {
            case .servers:
                ServersLeadingToolbar()
            case .snippets:
                SnippetsLeadingToolbar(model: deckStore.snippets)
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    TerminalLeadingToolbar(context: context, model: deckStore.terminal)
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    FileTransferLeadingToolbar(context: context, browser: deckStore.fileBrowser(for: context))
                }
            default:
                Color.clear.frame(width: 1, height: 1)
            }
        }
    }

    struct PrincipalToolbarObserver: View {
        let deckStore: ShellDeckStore

        var body: some View {
            ShellPrincipalToolbar(route: deckStore.activeToolbarRoute)
        }
    }

    private struct ShellPrincipalToolbar: View {
        let route: Route
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var transfers = FileTransferManager.shared
        @ObservedObject private var editors = EditorCenter.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @ObservedObject private var desktops = RemoteDesktopManager.shared

        private var toolSwitch: ServerToolSwitch? {
            switch route {
            case let .terminal(id):
                guard let context = terminals.sessionContexts.first(where: { $0.id == id }),
                      context.remoteType == .machine
                else { return nil }
                return ServerToolSwitch(machine: context.machine.id, current: .terminal)
            case let .transfer(id):
                return transfers.transfers.first { $0.id == id }.map { ServerToolSwitch(machine: $0.machine.id, current: .files) }
            case let .editor(id):
                return editors.workspaces.first { $0.id == id }.map { ServerToolSwitch(machine: $0.context.machine.id, current: .editor) }
            case let .monitor(id):
                return monitors.sessions.first { $0.id == id }.map { ServerToolSwitch(machine: $0.machine.id, current: .monitor) }
            case let .desktop(id):
                return desktops.sessions.first { $0.id == id }.map { ServerToolSwitch(machine: $0.machine.id, current: .desktop) }
            default:
                return nil
            }
        }

        var body: some View {
            if let toolSwitch {
                ServerToolSwitcher(machine: toolSwitch.machine, current: toolSwitch.current)
            } else {
                Color.clear.frame(width: 1, height: 1)
            }
        }
    }

    struct ShellTrailingToolbar: View {
        let route: Route
        let deckStore: ShellDeckStore
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var transfers = FileTransferManager.shared
        @ObservedObject private var editors = EditorCenter.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @ObservedObject private var desktops = RemoteDesktopManager.shared

        var body: some View {
            switch route {
            case .home, .dashboard:
                Color.clear.frame(width: 1, height: 1)
            case .servers:
                ServersTrailingToolbar(model: deckStore.servers)
            case .identities:
                IdentitiesTrailingToolbar(model: deckStore.identities)
            case .snippets:
                SnippetsTrailingToolbar(model: deckStore.snippets)
            case .portForward:
                PortForwardTrailingToolbar(model: deckStore.portForward)
            case .desktops:
                RemoteDesktopsTrailingToolbar(model: deckStore.desktops)
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    TerminalTrailingToolbar(context: context)
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    FileTransferTrailingToolbar(context: context, browser: deckStore.fileBrowser(for: context))
                }
            case let .editor(id):
                if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                    EditorTrailingToolbar(workspace: workspace, model: deckStore.editorModel(for: id))
                }
            case let .monitor(id):
                if let session = monitors.sessions.first(where: { $0.id == id }) {
                    MonitorTrailingToolbar(session: session)
                }
            case let .desktop(id):
                if let session = desktops.sessions.first(where: { $0.id == id }) {
                    RemoteDesktopTrailingToolbar(session: session)
                }
            }
        }
    }

    struct ActiveRouteBackdropHost: View {
        @ObservedObject private var router = AppRouter.shared
        @AppSetting(AppSettings.animatesHome) private var animatesHome

        var body: some View {
            ZStack {
                if animatesHome, router.route == .home {
                    HomeBackdrop()
                        .ignoresSafeArea()
                        .compositingGroup()
                        .transition(.opacity)
                }
            }
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.18), value: router.route == .home)
        }
    }

    struct ActiveRouteChrome: View {
        let deckStore: ShellDeckStore
        @ObservedObject private var router = AppRouter.shared
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var transfers = FileTransferManager.shared
        @ObservedObject private var editors = EditorCenter.shared

        var body: some View {
            switch router.route {
            case .servers:
                ServersRouteChrome(model: deckStore.servers)
            case .identities:
                IdentitiesRouteChrome(model: deckStore.identities)
            case .portForward:
                PortForwardRouteChrome(model: deckStore.portForward)
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    TerminalRouteChrome(context: context, model: deckStore.terminal)
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    FileTransferRouteChrome(context: context, browser: deckStore.fileBrowser(for: context))
                }
            case let .editor(id):
                if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                    EditorRouteChrome(workspace: workspace, model: deckStore.editorModel(for: id))
                }
            default:
                Color.clear
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        }
    }

#endif
