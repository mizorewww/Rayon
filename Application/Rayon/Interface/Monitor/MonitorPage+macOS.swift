//
//  MonitorPage+macOS.swift
//  Rayon
//
//  A server's monitor (a session in the sidebar): Show in Menu Bar and Close
//  in the toolbar; the page header, then the card grid.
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
                MonitorFacts(session: presented, redaction: redaction)
            } content: {
                MonitorStage(presented: presented, retry: { session.reconnect() })
            }
            // Above what scrolls: it says that none of it is of now.
            .checkingCard(of: presented)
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
            Group {
                if presented.hasFigures {
                    MonitorDashboard(session: presented)
                        .transition(.opacity)
                } else {
                    MonitorPlaceholder(session: presented, retry: retry)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.22), value: presented.hasFigures)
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
