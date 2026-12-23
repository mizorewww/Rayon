//
//  MonitorView+iOS.swift
//  Rayon
//
//  Created by Lakr Aream on 2022/3/3.
//

#if os(iOS)
    import MachineStatus
    import MachineStatusView
    import RayonModule
    import SwiftUI

    /// A server's monitor: facts, then the cards (one column on iPhone).
    struct MonitorView: View {
        @ObservedObject var session: MonitorSession
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @Environment(\.dismiss) private var dismiss
        @Environment(\.inServerWorkspace) private var inServerWorkspace

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: RX.Space.s4) {
                    facts
                    Group {
                        if session.hasFigures {
                            MonitorDashboard(session: session)
                                .transition(.opacity)
                        } else {
                            MonitorPlaceholder(session: session) {
                                session.reconnect()
                            }
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.22), value: session.hasFigures)
                }
                .padding(RX.Space.s4)
            }
            .scrollContentBackground(.hidden)
            // Above what scrolls: it says that none of it is of now.
            .checkingCard(of: session)
            .background(RXBackdrop().ignoresSafeArea())
            .navigationTitle(redaction == .all ? String(localized: "Monitor") : session.machine.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup {
                    Button {
                        TerminalManager.shared.begin(for: session.machine.id)
                    } label: {
                        Label("Open Terminal", systemImage: "terminal")
                    }
                    Menu {
                        Button {
                            FileTransferManager.shared.begin(for: session.machine.id)
                        } label: {
                            Label("Open File Transfer", systemImage: "arrow.up.arrow.down")
                        }
                        if session.machine.hasRemoteDesktop {
                            Button {
                                ServerActions.openDesktop(session.machine.id)
                            } label: {
                                Label("Open Remote Desktop", systemImage: "display")
                            }
                        }
                        if session.phase != .connected {
                            Button {
                                session.reconnect()
                            } label: {
                                Label("Reconnect", systemImage: "arrow.clockwise")
                            }
                        }
                        Button(role: .destructive) {
                            MonitorCenter.shared.end(session.id)
                            // On a server's page, the page stays for its other tools.
                            if !inServerWorkspace { dismiss() }
                        } label: {
                            Label("Close Monitor", systemImage: "xmark")
                        }
                        .destructiveIcon()
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
        }

        var facts: some View {
            let system = session.status.system
            return LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], spacing: RX.Space.s3) {
                fact("Hostname", system.hostname.isEmpty ? "—" : system.hostname, redacted: redaction == .all && !system.hostname.isEmpty)
                fact("System", system.releaseName.isEmpty ? "—" : system.releaseName)
                fact("Uptime", RXFormat.duration(system.uptimeSec))
                fact("Address", session.machine.remoteAddress, redacted: redaction != .none)
            }
        }

        func fact(_ label: LocalizedStringResource, _ value: String, redacted: Bool = false) -> some View {
            VStack(alignment: .leading, spacing: RX.Space.s1) {
                CapsLabel(label)
                RedactableText(value, redacted: redacted)
                    .font(.rxMetricMD)
                    .foregroundStyle(.rxInk)
                    .lineLimit(1)
            }
        }
    }

#endif
