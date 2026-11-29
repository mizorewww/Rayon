//
//  ServerActions+macOS.swift
//  Rayon
//
//  Opening a server's editor and its tools on the Mac, the figures its open
//  monitor shows, and the tool switcher of its session pages.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    extension ServerActions {
        static func edit(_ machine: RDMachine.ID) {
            AppRouter.shared.present { _ in ServerEditor(machine: machine) }
        }

        /// New Server, filled in from `template` or placed in `folder`.
        static func create(from template: RDMachine? = nil, inFolder folder: String = "") {
            AppRouter.shared.present { _ in ServerEditor(template: template, initialFolder: folder) }
        }

        /// Opens a terminal for each server in order.
        static func openTerminals(_ machines: [RDMachine.ID]) {
            for machine in machines {
                AppRouter.shared.openTerminal(machine: machine)
            }
        }
    }

    extension ServerTool {
        /// Shows this tool for the server, reusing a session that is already open.
        @MainActor
        func show(_ machine: RDMachine.ID) {
            let router = AppRouter.shared
            switch self {
            case .terminal:
                if let existing = TerminalManager.shared.sessionContexts.first(where: { $0.remoteType == .machine && $0.machine.id == machine }) {
                    router.route = .terminal(existing.id)
                } else {
                    router.openTerminal(machine: machine)
                }
            case .files: router.openFileTransfer(machine: machine)
            case .editor: router.openEditor(machine: machine)
            case .monitor: router.openMonitor(machine: machine)
            case .desktop: router.openDesktop(machine: machine)
            }
        }
    }

    /// Live figures of a server while its monitor is open.
    struct ServerLiveState {
        let cpu: Double?
        let memory: Double?

        @MainActor
        static func of(_ session: MonitorSession?) -> ServerLiveState {
            if let session, session.phase == .connected, session.status.hasData {
                return ServerLiveState(
                    cpu: Double(session.status.processor.summary.sumUsed),
                    memory: session.status.memoryUsedPercent
                )
            }
            return ServerLiveState(cpu: nil, memory: nil)
        }
    }

    /// Subscribes only to the active `MonitorSession` of a single row or tile
    /// while the page is visible so non-monitored servers and hidden pages never
    /// redraw on background monitor rounds.
    struct MonitorSessionReader<Content: View>: View {
        let session: MonitorSession?
        @ViewBuilder let content: (ServerLiveState) -> Content
        @Environment(\.isPageVisible) private var isPageVisible

        var body: some View {
            if let session, isPageVisible {
                ActiveReader(session: session, content: content)
            } else {
                content(ServerLiveState.of(session))
            }
        }

        private struct ActiveReader: View {
            @ObservedObject var session: MonitorSession
            @ViewBuilder let content: (ServerLiveState) -> Content
            var body: some View { content(ServerLiveState.of(session)) }
        }
    }

    /// Terminal · Files · Editor · Monitor (· Desktop when the server has a remote
    /// desktop) for one server, centred in a session page's toolbar, so moving
    /// between its views is one click from any of them.
    struct ServerToolSwitcher: View {
        let machine: RDMachine.ID
        let current: ServerTool

        @ViewBuilder var body: some View {
            if let summary = ActiveSessionDirectory.machineSummary(for: machine) {
                let tools = ServerTool.available(for: summary)
                Picker("View", selection: Binding(get: { current }, set: { $0.show(machine) })) {
                    ForEach(tools) { tool in
                        Text(tool.title)
                            .help(tool.help(for: summary))
                            .tag(tool)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Switch between this server's terminal, files, editor and monitor")
            }
        }
    }

    /// The server and tool a session page shows, for the switcher in its toolbar.
    struct ServerToolSwitch: Equatable {
        let machine: RDMachine.ID
        let current: ServerTool
    }

    private struct ServerToolSwitchKey: EnvironmentKey {
        static let defaultValue: ServerToolSwitch? = nil
    }

    extension EnvironmentValues {
        var serverToolSwitch: ServerToolSwitch? {
            get { self[ServerToolSwitchKey.self] }
            set { self[ServerToolSwitchKey.self] = newValue }
        }
    }

    extension View {
        /// Places the `ServerToolSwitcher` in the centre of the window toolbar. The
        /// page's toolbar (`pageToolbar`) lays it out with the rest, so this goes
        /// outside it.
        func serverToolSwitcher(machine: RDMachine.ID?, current: ServerTool) -> some View {
            environment(\.serverToolSwitch, machine.map { ServerToolSwitch(machine: $0, current: current) })
        }
    }

#endif
