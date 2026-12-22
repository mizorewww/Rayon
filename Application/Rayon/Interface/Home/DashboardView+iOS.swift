//
//  DashboardView+iOS.swift
//  Rayon
//
//  Every saved server as a tile; a tap offers its actions. A tab of its own
//  on iPhone, the row under Home in the iPad sidebar.
//

#if os(iOS)
    import MachineStatusView
    import RayonModule
    import SwiftUI

    struct DashboardView: View {
        private var store: RayonStore { .shared }
        @ObservedObject var monitors = MonitorCenter.shared
        @State private var openNewServer = false

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: RX.Space.s3) {
                    SectionTitle("Servers", count: store.machines.count) {
                        if !store.machines.isEmpty {
                            Button {
                                ServerActions.batchStartup()
                            } label: {
                                Label("Batch Startup", systemImage: "wind")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    if store.machines.isEmpty {
                        ContentUnavailableView {
                            Label("No servers yet", systemImage: "server.rack")
                        } actions: {
                            Button("New Server") { openNewServer = true }
                                .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .rxCard()
                    } else {
                        let sessionsByMachine = Dictionary(
                            monitors.sessions.map { ($0.machine.id, $0) },
                            uniquingKeysWith: { first, _ in first }
                        )
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: RX.Space.s3)], spacing: RX.Space.s3) {
                            ForEach(Array(store.machines.enumerated()), id: \.element.id) { index, machine in
                                ServerTile(
                                    machine: machine,
                                    monitorSession: sessionsByMachine[machine.id]
                                )
                                .rxRise(index)
                            }
                        }
                        .animation(.rxMove, value: store.machines.map(\.id))
                    }
                }
                .padding(RX.Space.s4)
            }
            .scrollContentBackground(.hidden)
            .rxStaggerScope()
            .background(RXBackdrop().ignoresSafeArea())
            .navigationTitle("Dashboard")
            .toolbar {
                ToolbarItem {
                    Button {
                        openNewServer = true
                    } label: {
                        Label("New Server", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $openNewServer) {
                ServerEditor()
            }
        }
    }

    /// A server at a glance: name, address, state, CPU and memory while monitored.
    struct ServerTile: View {
        let machine: RDMachine
        let monitorSession: MonitorSession?
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            Menu {
                ServerContextMenu(machine: machine.id)
            } label: {
                VStack(alignment: .leading, spacing: RX.Space.s3) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            RedactableText(machine.name, redacted: redaction == .all)
                                .font(.headline)
                                .foregroundStyle(.rxInk)
                                .lineLimit(1)
                            if machine.isUURemoteDevice {
                                UUTileObserver(deviceID: machine.uuDeviceID) { status, _ in
                                    Text(status)
                                        .font(.rxBody)
                                        .foregroundStyle(.rxInkSecondary)
                                        .lineLimit(1)
                                }
                            } else {
                                RedactableText(machine.remoteAddress, redacted: redaction != .none)
                                    .font(.rxCode)
                                    .foregroundStyle(.rxInkSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                    if let monitorSession {
                        LiveTileBars(session: monitorSession)
                    } else {
                        HStack {
                            CapsLabel("Last used")
                            Spacer()
                            Text(RXFormat.relative(machine.lastConnection))
                                .font(.footnote)
                                .foregroundStyle(.rxInkSecondary)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .rxCard()
            }
            .buttonStyle(.plain)
        }
    }

    private struct LiveTileBars: View {
        @ObservedObject var session: MonitorSession
        var body: some View {
            let cpu = Double(session.status.processor.summary.sumUsed)
            let memory = session.status.memoryUsedPercent
            VStack(spacing: RX.Space.s2) {
                bar("CPU", cpu, .rxAccent)
                bar("Memory", memory, .rxSeries2)
            }
        }

        func bar(_ title: LocalizedStringResource, _ percent: Double, _ color: Color) -> some View {
            HStack(spacing: RX.Space.s2) {
                CapsLabel(title).frame(width: 56, alignment: .leading)
                UsageBar(fraction: percent / 100, color: color)
                Text("\(RXFormat.percent(percent))%")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.22), value: RXFormat.percent(percent))
                    .frame(width: 36, alignment: .trailing)
            }
        }
    }

#endif
