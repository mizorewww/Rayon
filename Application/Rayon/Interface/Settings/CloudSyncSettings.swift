//
//  CloudSyncSettings.swift
//  Rayon
//
//  Settings › Sync & Backup › iCloud. The Backup group beside it is each
//  platform's own (DataSettings).
//

import RayonModule
import SwiftUI

/// iCloud sync: on or off, and which kinds of records go.
struct CloudSyncSettings: View {
    @ObservedObject private var sync = CloudSyncModel.shared
    @State private var confirmingDelete = false
    @State private var deleting = false

    var body: some View {
        Toggle(isOn: $sync.preferences.isOn) {
            Text("Sync with iCloud")
            Text(sync.preferences.isOn ? "\(sync.statusText)" : "Keep your data the same on every device signed in to your iCloud account. Passwords and keys travel end-to-end encrypted.")
        }
        if sync.preferences.isOn, sync.status == .accountChanged {
            LabeledContent {
                Button("Sync with This Account") { sync.resumeWithCurrentAccount() }
            } label: {
                Text("iCloud account")
                Text("Merge this device's servers, identities and settings with the account signed in now, and send them to it. Or turn sync off to keep them here only.")
            }
        } else if sync.preferences.isOn, sync.status != .unavailable {
            LabeledContent {
                Button("Sync Now") { sync.syncNow() }
                    .disabled(!sync.canSyncNow)
            } label: {
                Text("Sync now")
                Text("Fetch and send changes without waiting.")
            }
        }
        if sync.preferences.isOn {
            Toggle(isOn: $sync.preferences.servers) {
                Text("Servers")
                Text("With their folders.")
            }
            Toggle(isOn: $sync.preferences.identities) {
                Text("Identities")
                Text("Including passwords and private keys.")
            }
            Toggle("Snippets", isOn: $sync.preferences.snippets)
            #if os(macOS)
                // Port forwarding is a Mac feature; iPhone and iPad carry
                // the Mac's forwards along untouched.
                Toggle("Port forwards", isOn: $sync.preferences.portForwards)
            #endif
            Toggle(isOn: $sync.preferences.terminalSettings) {
                Text("Terminal settings")
                Text("Theme, colors, fonts and shortcuts. Font size and padding stay on each device.")
            }
            Toggle(isOn: $sync.preferences.appSettings) {
                Text("Settings")
                Text("Appearance, sessions, recent servers, timeouts, monitor and terminal behavior. Font size, touch mode and the menu bar stay on each device.")
            }
        }
        if CloudSync.isAvailable {
            LabeledContent {
                Button("Delete…") { confirmingDelete = true }
                    .disabled(deleting)
            } label: {
                Text("Data in iCloud")
                Text("Remove it and stop syncing on this device.")
            }
            .alert("Delete what Rayon keeps in iCloud?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive) {
                    deleting = true
                    Task {
                        if let problem = await sync.deleteCloudData() {
                            Indicator.error(String(localized: "Could not delete the data in iCloud: \(problem)"))
                        }
                        deleting = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your data stays on this device. A device that still syncs will store its own again, so turn sync off there too.")
            }
        }
    }
}
