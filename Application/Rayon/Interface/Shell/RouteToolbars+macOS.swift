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
        @ObservedObject private var editors = EditorCenter.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @ObservedObject private var desktops = RemoteDesktopManager.shared

        var body: some View {
            if route.isSession {
                HStack(spacing: RX.Space.s3) {
                    session
                }
                // As wide as there is room for, so a program that keeps
                // changing its title does not move the toolbar.
                .frame(width: deckStore.titleWidth, alignment: .leading)
                .padding(.leading, RX.Space.s1)
            } else {
                library
            }
        }

        @ViewBuilder private var library: some View {
            switch route {
            case .servers:
                ServersLeadingToolbar()
            case .snippets:
                SnippetsLeadingToolbar(model: deckStore.snippets)
            default:
                Color.clear.frame(width: 1, height: 1)
            }
        }

        @ViewBuilder private var session: some View {
            switch route {
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    TerminalTitle(context: context)
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    FileTransferLeadingToolbar(context: context, browser: deckStore.fileBrowser(for: context))
                    FilesTitle(context: context)
                }
            case let .editor(id):
                if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                    EditorTitle(workspace: workspace)
                }
            case let .monitor(id):
                if let machine = monitors.session(withID: id)?.machine {
                    SessionTitle(title: String(localized: ServerTool.monitor.title), machine: machine)
                }
            case let .desktop(id):
                if let machine = desktops.session(withID: id)?.machine {
                    SessionTitle(title: String(localized: ServerTool.desktop.title), machine: machine)
                }
            default:
                EmptyView()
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
                    TerminalTrailingToolbar(context: context, model: deckStore.terminal, showsLoad: deckStore.detailWidth > 760)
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
