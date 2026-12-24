//
//  ServerCard+macOS.swift
//  Rayon
//
//  A server as a card, the same on Home and in the Servers grid. What a click
//  does is up to the page.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    /// Name, address, whether a terminal is open, when it was last used (or its
    /// CPU and memory while it is monitored), and its tools. What the pages
    /// observe comes in as values, and `==` leaves out the fields a card does
    /// not show, so an edit to one server redraws its card alone.
    struct ServerCard: View, Equatable {
        static let minimumWidth: CGFloat = 290
        static let height: CGFloat = 96

        let machine: RDMachine
        let identity: ServerIdentityDisplay
        let redaction: RDMachine.RedactedLevel
        let isConnected: Bool
        let monitorSession: MonitorSession?
        /// The tool drawn in the accent color.
        var primary = ServerTool.terminal
        /// The folder it is in, where cards of several folders are together.
        var folder: RDFolder?
        var openFolder: (RDFolder.ID) -> Void = { _ in }

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.isConnected == rhs.isConnected
                && lhs.redaction == rhs.redaction
                && lhs.identity == rhs.identity
                && lhs.monitorSession === rhs.monitorSession
                && lhs.primary == rhs.primary
                && lhs.folder == rhs.folder
                && lhs.machine.id == rhs.machine.id
                && lhs.machine.name == rhs.machine.name
                && lhs.machine.comment == rhs.machine.comment
                && lhs.machine.remoteAddress == rhs.machine.remoteAddress
                && lhs.machine.remotePort == rhs.machine.remotePort
                && lhs.machine.lastConnection == rhs.machine.lastConnection
                && lhs.machine.remoteDesktopProtocol == rhs.machine.remoteDesktopProtocol
                && lhs.machine.vncPort == rhs.machine.vncPort
                && lhs.machine.vncOverSSH == rhs.machine.vncOverSSH
                && lhs.machine.transport == rhs.machine.transport
                && lhs.machine.uuDeviceID == rhs.machine.uuDeviceID
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: RX.Space.s2) {
                    RedactableText(machine.name, redacted: redaction == .all)
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    if isConnected {
                        StatusDot(.success, size: .small)
                            .help("A terminal is open")
                    }
                }
                .help(redaction == .none ? machine.comment : "")
                if machine.isUURemoteDevice {
                    UUDeviceStatus(machine: machine, hidesName: redaction == .all)
                        .font(.rxHelp)
                } else {
                    RedactableText(address, redacted: redaction != .none)
                        .font(.rxCode)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                HStack(spacing: RX.Space.s2) {
                    MonitorSessionReader(session: monitorSession) { state in
                        if let cpu = state.cpu, let memory = state.memory {
                            UsageFigures(cpu: cpu, memory: memory)
                        } else {
                            footnote
                        }
                    }
                    // The two bars are higher than the buttons, which they
                    // would lift above those of the cards beside.
                    .frame(maxWidth: .infinity, maxHeight: 24, alignment: .leading)
                    HStack(spacing: 0) {
                        ServerToolButtons(machine: machine, primary: primary)
                        Menu {
                            ServerContextMenu(machine: machine.id, includesTools: false)
                        } label: {
                            Label("More", systemImage: "ellipsis")
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .moreMenu()
                    }
                    .fixedSize()
                    // The icons end where the text above does, not their hit areas.
                    .padding(.trailing, -4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, RX.Space.s3)
            .padding(.bottom, RX.Space.s2)
            .frame(height: Self.height)
        }

        /// As ssh writes it, the user name only when one is set; among the
        /// desktops where its desktop is.
        private var address: String {
            if primary == .desktop { return machine.remoteDesktopTarget(uuDeviceOnline: nil) }
            return identity.username.map { "\($0)@\(machine.displayAddress)" } ?? machine.displayAddress
        }

        @ViewBuilder private var footnote: some View {
            if let folder {
                Button { openFolder(folder.id) } label: {
                    Label(folder.name, systemImage: folder.isLinked ? "link" : "folder")
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("Open folder \"\(folder.name)\"")
            } else if identity.isMissing {
                Text("Identity missing")
                    .font(.rxHelp)
                    .foregroundStyle(.rxWarning)
                    .lineLimit(1)
                    .help("The identity it signs in with was deleted. Choose another under Edit.")
            } else {
                RXRelativeText(machine.lastConnection)
                    .font(.rxHelp)
                    .foregroundStyle(.rxInkTertiary)
                    .lineLimit(1)
                    .help("Last used")
            }
        }
    }

    /// CPU and memory of a monitored server, one under the other.
    private struct UsageFigures: View {
        let cpu: Double
        let memory: Double

        var body: some View {
            Grid(horizontalSpacing: 6, verticalSpacing: 2) {
                row("CPU", cpu, .rxAccent)
                row("Memory", memory, .rxSeries2)
            }
            .frame(maxWidth: 160)
        }

        private func row(_ title: LocalizedStringResource, _ percent: Double, _ color: Color) -> some View {
            GridRow {
                Text(title)
                    .gridColumnAlignment(.leading)
                UsageBar(fraction: percent / 100, color: color, height: 4)
                    .frame(minWidth: 16)
                Text("\(RXFormat.percent(percent))%")
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.22), value: RXFormat.percent(percent))
                    .gridColumnAlignment(.trailing)
            }
            .font(.caption2)
            .foregroundStyle(.rxInkSecondary)
            .lineLimit(1)
        }
    }

    /// Who a server signs in as.
    struct ServerIdentityDisplay: Equatable {
        /// Its own user name, else its identity's; nil when Rayon tries the
        /// identities that sign in automatically.
        let username: String?
        /// The identity it names was deleted.
        let isMissing: Bool
        private let isAutomatic: Bool

        init(_ machine: RDMachine, usernames: [RDIdentity.ID: String]) {
            let identity = machine.associatedIdentity.map { usernames[$0] ?? "" }
            isAutomatic = identity == nil
            isMissing = identity?.isEmpty == true
            username = machine.sshUsernameOverride ?? identity.flatMap { $0.isEmpty ? nil : $0 }
        }

        /// The words of the list's Identity column.
        var title: String {
            if isMissing { return String(localized: "Missing") }
            if isAutomatic {
                return username.map { String(localized: "\($0) · Automatic") } ?? String(localized: "Automatic")
            }
            return username ?? ""
        }
    }

    extension View {
        /// The surface of a card that can be pointed at, selected or dropped on.
        func cardSurface(isHovered: Bool = false, isSelected: Bool = false, isDropTarget: Bool = false) -> some View {
            let shape = RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
            return background(shape.fill(isDropTarget ? Color.rxAccentFill : isSelected ? Color.rxRowSelected : isHovered ? Color.rxRowHover : .clear))
                .rxCardChrome(radius: RX.Radius.lg)
                .overlay(shape.strokeBorder(Color.rxAccent, lineWidth: isDropTarget ? 1.5 : 0).allowsHitTesting(false))
                .contentShape(shape)
                .animation(.rxQuick, value: isHovered)
        }
    }
#endif
