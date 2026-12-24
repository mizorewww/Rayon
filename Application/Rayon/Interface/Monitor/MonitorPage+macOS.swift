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

    struct MonitorTrailingToolbar: View {
        let session: MonitorSession

        var body: some View {
            HStack(spacing: 4) {
                ToolbarAction("Show in Menu Bar", systemImage: "menubar.rectangle") {
                    AppRouter.shared.showInMenuBar(machine: session.machine.id)
                }
                ToolbarAction("Close Monitor", systemImage: "xmark") {
                    MonitorCenter.shared.end(session.id)
                }
            }
        }
    }

    struct MonitorPage: View {
        let session: MonitorSession
        @StateObject private var presented: MonitorSession
        @Environment(\.isPageVisible) private var isPageVisible
        @Environment(\.isWindowVisible) private var isWindowVisible
        @AppSetting(AppSettings.serverRedaction) private var redaction

        init(session: MonitorSession) {
            self.session = session
            _presented = StateObject(wrappedValue: MonitorSession.mirror(of: session))
        }

        var body: some View {
            PageCanvas {
                VStack(alignment: .leading, spacing: RX.Space.s5) {
                    PageTitle(redaction == .all ? "Server" : "\(presented.machine.name)")
                    MonitorFacts(session: presented, redactAddress: redaction != .none)
                }
            } content: {
                MonitorStage(presented: presented, retry: { session.reconnect() })
            }
            .background {
                if isPageVisible, isWindowVisible {
                    MonitorPresentationSync(source: session, target: presented)
                }
            }
        }
    }

    private struct MonitorStage: View {
        @ObservedObject var presented: MonitorSession
        let retry: () -> Void

        var body: some View {
            let hasLiveData = presented.phase == .connected && presented.status.hasData
            Group {
                if hasLiveData {
                    MonitorDashboard(session: presented)
                        .transition(.opacity)
                } else {
                    MonitorPlaceholder(session: presented, retry: retry)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.22), value: hasLiveData)
        }
    }

    private struct MonitorPresentationSync: View {
        @ObservedObject var source: MonitorSession
        let target: MonitorSession

        var body: some View {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .onAppear {
                    target.syncPresentation(from: source)
                }
                .onChange(of: source.phase) { _, _ in
                    target.syncPresentation(from: source)
                }
                .onChange(of: source.snapshot) { _, _ in
                    target.syncPresentation(from: source)
                }
        }
    }

#endif
