//
//  UUTileObserver.swift
//  Rayon
//
//  What a UU Remote device's tile says in place of an address, which would
//  be its device id: whether the account sees it online.
//

#if os(macOS)
    import RayonModule
    import SwiftUI

    struct UUTileObserver<Content: View>: View {
        let deviceID: String
        /// Given the status line, and whether the device cannot be reached.
        @ViewBuilder let content: (String, Bool) -> Content
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            let device = account.devices.first { $0.deviceID == deviceID }
            let status: String = if let device {
                device.isOnline ? String(localized: "UU Remote · Online") : String(localized: "UU Remote · Offline")
            } else {
                String(localized: "UU Remote")
            }
            let offline = !account.isLoggedIn || device?.isOnline == false
            content(status, offline)
        }
    }
#endif
