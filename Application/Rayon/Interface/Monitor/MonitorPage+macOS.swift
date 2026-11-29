//
//  MonitorPage+macOS.swift
//  Rayon
//
//  A server's monitor (a session in the sidebar): the Terminal · Files · Monitor
//  switcher, Show in Menu Bar, Close; the page header, then the card grid.
//

#if os(macOS)
    import MachineStatusView
    import RayonModule
    import SwiftUI

    struct MonitorPage: View {
        @ObservedObject var session: MonitorSession
        @EnvironmentObject var store: RayonStore
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            PageScaffold {
            } trailing: {
                ToolbarAction("Show in Menu Bar", systemImage: "menubar.rectangle") {
                    AppRouter.shared.showInMenuBar(machine: session.machine.id)
                }
                ToolbarAction("Close Monitor", systemImage: "xmark") {
                    MonitorCenter.shared.end(session.id)
                }
            } header: {
                VStack(alignment: .leading, spacing: RX.Space.s5) {
                    PageTitle(redaction == .all ? "Server" : "\(session.machine.name)")
                    MonitorFacts(session: session, redactAddress: redaction != .none)
                }
            } content: {
                let hasLiveData = session.phase == .connected && session.status.hasData
                Group {
                    if hasLiveData {
                        MonitorDashboard(session: session)
                            .transition(.opacity)
                    } else {
                        MonitorPlaceholder(session: session) {
                            session.reconnect()
                        }
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.22), value: hasLiveData)
            }
            .serverToolSwitcher(machine: session.machine.id, current: .monitor)
        }
    }

#endif
