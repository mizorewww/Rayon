//
//  ServerToolButtons+macOS.swift
//  Rayon
//
//  A server's tools as a row of icons: in the list, on the cards of Home and
//  of the Servers grid.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct ServerToolButtons: View {
        private static let tools: [ServerTool] = [.terminal, .files, .monitor, .desktop]
        private static let size = CGSize(width: 28, height: 24)
        /// The width of a full row, for the column that holds it.
        static let width = size.width * CGFloat(tools.count)

        let machine: RDMachine
        /// The one in the accent color: what a double-click opens.
        var primary = ServerTool.terminal
        /// Leaves the place of a tool the server lacks empty, so the same tool
        /// is in the same place on every row of a list.
        var keepsPlaces = false

        var body: some View {
            if machine.isUURemoteDevice {
                UUDeviceReader(machine: machine) { device, isSignedIn in
                    if !isSignedIn {
                        buttons(unavailable: "Sign in to UU Remote to reach the device")
                    } else if device?.isOnline == false {
                        buttons(unavailable: "The device is offline in UU Remote")
                    } else {
                        buttons(unavailable: nil)
                    }
                }
            } else {
                buttons(unavailable: nil)
            }
        }

        /// `unavailable` says why none of them can be used now.
        private func buttons(unavailable: LocalizedStringResource?) -> some View {
            HStack(spacing: 0) {
                ForEach(Self.tools) { tool in
                    if tool != .desktop || machine.hasRemoteDesktop {
                        Button { tool.show(machine.id) } label: {
                            Label(tool.title, systemImage: tool.systemImage)
                                .labelStyle(.iconOnly)
                                .foregroundStyle(tool == primary ? Color.rxAccent : .rxInkSecondary)
                                .frame(width: Self.size.width, height: Self.size.height)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(HoverIconButtonStyle())
                        .help(unavailable ?? tool.help(for: machine))
                    } else if keepsPlaces {
                        Color.clear.frame(width: Self.size.width, height: Self.size.height)
                    }
                }
            }
            .disabled(unavailable != nil)
        }
    }

    /// An icon alone, with a gray plate under the pointer.
    struct HoverIconButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            Plate(configuration: configuration)
        }

        private struct Plate: View {
            let configuration: Configuration
            @Environment(\.isEnabled) private var isEnabled
            @State private var isHovered = false

            var body: some View {
                configuration.label
                    .background(
                        RoundedRectangle(cornerRadius: RX.Radius.sm, style: .continuous)
                            .fill(.primary.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.16 : isHovered ? 0.09 : 0))
                    )
                    .opacity(isEnabled ? 1 : 0.35)
                    .onHover { isHovered = $0 }
            }
        }
    }

    /// What the account lists for a UU Remote device, so only the rows of such
    /// devices follow the account.
    struct UUDeviceReader<Content: View>: View {
        let machine: RDMachine
        @ViewBuilder let content: (_ device: UUDeviceInfo?, _ isSignedIn: Bool) -> Content
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            content(account.devices.first { $0.deviceID == machine.uuDeviceID }, account.isLoggedIn)
        }
    }
#endif
