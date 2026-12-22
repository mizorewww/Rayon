//
//  ServerActions+macOS.swift
//  Rayon
//
//  Opening a server's editor and its tools on the Mac, the figures its open
//  monitor shows, and the tool switcher of its session pages.
//

#if os(macOS)
    import AppKit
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

    extension TerminalManager {
        /// The saved servers a terminal is open on.
        var connectedMachines: Set<RDMachine.ID> {
            Set(sessionContexts.lazy.filter { $0.remoteType == .machine && !$0.closed }.map(\.machine.id))
        }
    }

    extension MonitorCenter {
        var sessionsByMachine: [RDMachine.ID: MonitorSession] {
            Dictionary(sessions.map { ($0.machine.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    extension RemoteDesktopManager {
        /// The open session that Desktop would show: same server, same protocol.
        func session(for machine: RDMachine) -> RemoteDesktopSession? {
            sessions.first { $0.machine.id == machine.id && $0.protocolType == machine.remoteDesktopProtocol }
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
                ServerToolSegmentedControl(
                    tools: tools,
                    current: current,
                    helpProvider: { String(localized: $0.help(for: summary)) },
                    onSelect: { $0.show(machine) }
                )
                .fixedSize()
                .help("Switch between this server's terminal, files, editor and monitor")
            }
        }
    }

    /// Uses `NSSegmentedControl` with `.fit` distribution so short labels (`Files`,
    /// `Editor`) take their natural width instead of `.fillEqually`'s 385 pt span.
    private struct ServerToolSegmentedControl: NSViewRepresentable {
        let tools: [ServerTool]
        let current: ServerTool
        let helpProvider: (ServerTool) -> String
        let onSelect: (ServerTool) -> Void

        final class Coordinator: NSObject {
            var tools: [ServerTool] = []
            var onSelect: ((ServerTool) -> Void)?

            @MainActor
            @objc func selectionChanged(_ sender: NSSegmentedControl) {
                let index = sender.selectedSegment
                guard tools.indices.contains(index) else { return }
                onSelect?(tools[index])
            }
        }

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeNSView(context: Context) -> NSSegmentedControl {
            let control = NSSegmentedControl()
            control.trackingMode = .selectOne
            control.segmentStyle = .automatic
            control.segmentDistribution = .fit
            control.font = .systemFont(ofSize: 12, weight: .medium)
            control.target = context.coordinator
            control.action = #selector(Coordinator.selectionChanged(_:))
            control.setContentHuggingPriority(.required, for: .horizontal)
            control.setContentCompressionResistancePriority(.required, for: .horizontal)
            apply(to: control, coordinator: context.coordinator)
            return control
        }

        func updateNSView(_ nsView: NSSegmentedControl, context: Context) {
            apply(to: nsView, coordinator: context.coordinator)
        }

        func sizeThatFits(_: ProposedViewSize, nsView: NSSegmentedControl, context _: Context) -> CGSize? {
            nsView.fittingSize
        }

        private func apply(to control: NSSegmentedControl, coordinator: Coordinator) {
            coordinator.tools = tools
            coordinator.onSelect = onSelect
            if control.segmentCount != tools.count {
                control.segmentCount = tools.count
            }
            for (index, tool) in tools.enumerated() {
                control.setLabel(String(localized: tool.title), forSegment: index)
                control.setWidth(0, forSegment: index)
                control.setToolTip(helpProvider(tool), forSegment: index)
            }
            if let selectedIndex = tools.firstIndex(of: current) {
                control.selectedSegment = selectedIndex
            }
        }
    }

    /// The server and tool a session page shows, for the switcher in its toolbar.
    struct ServerToolSwitch: Equatable {
        let machine: RDMachine.ID
        let current: ServerTool
    }

#endif
