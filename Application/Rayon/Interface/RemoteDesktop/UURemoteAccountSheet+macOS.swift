//
//  UURemoteAccountSheet+macOS.swift
//  Rayon
//
//  The UU Remote account panel as a native modal sheet on macOS.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct UURemoteAccountSheet: View {
        /// Route "Connect" into the app's session navigation; nil just opens the
        /// session inside `RemoteDesktopManager`.
        var onConnectDesktop: ((RDMachine.ID) -> Void)?
        var onOpenTerminal: ((RDMachine.ID) -> Void)?
        var close: (() -> Void)?
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            ScrollView {
                UURemoteAccountView(onConnectDesktop: onConnectDesktop, onOpenTerminal: onOpenTerminal)
                    .padding(.vertical, RX.Space.s1)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let close { close() } else { dismiss() }
                    }
                }
            }
            .modalSheet("UU Remote", width: 540, height: 460)
        }
    }

#endif
