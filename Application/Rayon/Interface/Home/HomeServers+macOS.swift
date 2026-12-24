//
//  HomeServers+macOS.swift
//  Rayon
//
//  This Mac and the saved servers on Home, those used last first.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct HomeServers: View {
        let width: CGFloat

        private var store: RayonStore { .shared }
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @Environment(\.isPageVisible) private var isPageVisible
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()

        private struct Snapshot {
            let machines: [RDMachine]
            let identityUsernames: [RDIdentity.ID: String]
        }

        var body: some View {
            let snapshot = snapshotBox.snapshot(isVisible: isPageVisible) {
                Snapshot(machines: store.machinesByRecentUse, identityUsernames: store.identityUsernames)
            }
            VStack(alignment: .leading, spacing: RX.Space.s2) {
                SectionTitle("This Mac and Servers")
                cards(snapshot)
                if snapshot.machines.isEmpty { advice }
            }
        }

        private func cards(_ snapshot: Snapshot) -> some View {
            let connected = terminals.connectedMachines
            let monitored = monitors.sessionsByMachine
            return LazyVGrid(
                columns: DeterministicGrid.columns(for: width, minimum: ServerCard.minimumWidth, spacing: RX.Space.s3),
                spacing: RX.Space.s3
            ) {
                LocalHostCard()
                ForEach(snapshot.machines) { machine in
                    HomeServerCard(card: ServerCard(
                        machine: machine,
                        identity: ServerIdentityDisplay(machine, usernames: snapshot.identityUsernames),
                        redaction: redaction,
                        isConnected: connected.contains(machine.id),
                        monitorSession: monitored[machine.id]
                    ))
                }
                if !snapshot.machines.isEmpty { NewServerCard() }
            }
        }

        private var advice: some View {
            ContentUnavailableView {
                Label("Save a server to reach it in one click", systemImage: "server.rack")
            } description: {
                Text("Saved servers keep their address, port and identity, and open a terminal, files or a monitor.")
            } actions: {
                Button("New Server") { ServerActions.create() }
                    .buttonStyle(.borderedProminent)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, RX.Space.s6)
            .frame(maxWidth: .infinity)
            .rxCardChrome(radius: RX.Radius.lg)
        }
    }

    /// A click opens a terminal.
    private struct HomeServerCard: View {
        let card: ServerCard
        @State private var isHovered = false

        var body: some View {
            card
                .equatable()
                .cardSurface(isHovered: isHovered)
                .onHover { isHovered = $0 }
                .onTapGesture {
                    let device = UURemoteAccount.shared.devices.first { $0.deviceID == card.machine.uuDeviceID }
                    if card.machine.isUURemoteDevice, device?.isOnline == false { return }
                    ServerTool.terminal.show(card.machine.id)
                }
                .contextMenu { ServerContextMenu(machine: card.machine.id) }
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isButton)
        }
    }

    /// The dashed card that ends the grid.
    private struct NewServerCard: View {
        @State private var isHovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
            Button { ServerActions.create() } label: {
                Label("New Server", systemImage: "plus")
                    .font(.rxBody)
                    .foregroundStyle(isHovered ? Color.rxInk : Color.rxInkSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: ServerCard.height)
                    .background(shape.fill(isHovered ? Color.rxRowHover : .clear))
                    .overlay(shape.strokeBorder(Color.rxControlBorder, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .animation(.rxQuick, value: isHovered)
        }
    }

    private extension RayonStore {
        /// Every server; first those under Recent, which Settings limits or
        /// turns off, the latest before the others.
        var machinesByRecentUse: [RDMachine] {
            let recent = recentRecord.compactMap { record in
                if case let .machine(id) = record { machine(id) } else { nil }
            }
            let ids = Set(recent.map(\.id))
            return recent + machines.filter { !ids.contains($0.id) }
        }
    }
#endif
