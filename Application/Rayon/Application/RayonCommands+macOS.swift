//
//  RayonCommands+macOS.swift
//  Rayon
//
//  The Mac's app and window commands: Settings, new servers and terminals,
//  Close Tab, the sidebar's places and the remote desktop in front.
//

#if os(macOS)
    import AppKit
    import Combine
    import RayonModule
    import SwiftUI

    struct MacAppCommands: Commands {
        @ObservedObject private var router = AppRouter.shared
        @ObservedObject private var desktops = RemoteDesktopManager.shared
        @Environment(\.openWindow) private var openWindow

        var body: some Commands {
            if UpdateManager.shared.canCheckForUpdates {
                CommandGroup(after: .appInfo) {
                    Button("Check for Updates…") { Task { await checkForUpdates() } }
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    // Before any main window has handed the router its own.
                    AppRouter.shared.openWindow = openWindow
                    AppRouter.shared.openSettings()
                }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Session…", action: run { AppRouter.shared.show(.newSession) })
                    .keyboardShortcut("n", modifiers: .command)
                Button("New Window") { openWindow(id: RayonApp.mainWindow) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Button("New Server…", action: run { ServerActions.create() })
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New Terminal") { AppRouter.shared.newTerminal() }
                    .keyboardShortcut("t", modifiers: .command)
                Button("New Local Terminal") { AppRouter.shared.openLocalTerminal(another: true) }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Button("Open Terminals…", action: run { AppRouter.shared.openTerminals() })
                    .keyboardShortcut("t", modifiers: [.command, .shift])
            }
            if router.route.isSession {
                CommandGroup(replacing: .saveItem) {
                    Button("Close Tab") {
                        // ⌘W in Settings closes Settings, not the main window's tab.
                        if let window = NSApp.keyWindow, !MainWindow.ordinaryWindows.contains(window) {
                            window.performClose(nil)
                        } else {
                            AppRouter.shared.closeTabInFront()
                        }
                    }
                        .keyboardShortcut("w", modifiers: .command)
                }
            }
            if let desktop = router.desktopInFront {
                CommandMenu("Desktop") {
                    DesktopCommands(session: desktop)
                }
            }
            CommandGroup(after: .sidebar) {
                place("Home", .home, key: "1")
                place("Dashboard", .dashboard, key: "2")
                place("Servers", .servers, key: "3")
                place("Identities", .identities, key: "4")
                place("Snippets", .snippets, key: "5")
                place("Port Forward", .portForward, key: "6")
                place("Remote Desktop", .desktops, key: "7")
                Divider()
            }
        }

        @MainActor private func checkForUpdates() async {
            let manager = UpdateManager.shared
            do {
                guard let package = try await manager.availableUpdate() else {
                    Indicator.alert("Rayon is up to date", message: "Version \(manager.currentVersion) is the latest release.")
                    return
                }
                Indicator.confirm(
                    message: "Rayon \(package.version) is available",
                    informative: "You are running version \(manager.currentVersion).",
                    confirmTitle: "Download"
                ) { download in
                    if download { NSWorkspace.shared.open(package.downloadURL) }
                }
            } catch {
                Logger.app.errorFile("update check failed: \(error)")
                Indicator.alert("Unable to check for updates", message: "\(error.localizedDescription)")
            }
        }

        private func place(_ title: LocalizedStringResource, _ route: Route, key: KeyEquivalent) -> some View {
            Button(title) { AppRouter.shared.route = route }
                // ⌘1…⌘9 go to what is open, if anything is.
                .keyboardShortcut(router.openHosts.isEmpty ? KeyboardShortcut(key, modifiers: .command) : nil)
        }
    }

    /// Going from one open session to another, in the sidebar's order.
    struct SessionCommands: View {
        @ObservedObject private var router = AppRouter.shared

        var body: some View {
            let open = router.openRoutes
            Button("Previous Tab", action: run { show(-1, in: open) })
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(open.allSatisfy { $0 == router.route })
            Button("Next Tab", action: run { show(1, in: open) })
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(open.allSatisfy { $0 == router.route })
            if let last = open.last {
                Divider()
                // ⌘1…⌘8 pick that session, ⌘9 the last.
                ForEach(0 ..< min(open.count, 8), id: \.self) { index in
                    Button("Tab \(index + 1)", action: run { router.route = open[index] })
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
                Button("Last Tab", action: run { router.route = last })
                    .keyboardShortcut("9", modifiers: .command)
            }
        }

        /// The session `offset` places along from the one in front, wrapping
        /// around; from a page that is none, the first or the last.
        private func show(_ offset: Int, in open: [Route]) {
            guard !open.isEmpty else { return }
            let current = open.firstIndex(of: router.route) ?? (offset > 0 ? -1 : open.count)
            router.route = open[(current + offset + open.count) % open.count]
        }
    }

    private struct DesktopCommands: View {
        @ObservedObject var session: RemoteDesktopSession

        var body: some View {
            let connected = session.phase == .connected
            Button("Send Ctrl+Alt+Delete") { session.sendKeys(RemoteDesktopSpecialKeys.ctrlAltDelete) }
                .disabled(!connected || session.viewOnly)
            Button("Paste Clipboard to Remote") {
                session.syncLocalClipboardIfChanged()
                if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
                    session.pushClipboard(text)
                }
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .disabled(!connected)
            Button("Copy Remote Clipboard") {
                session.syncLocalClipboardIfChanged()
                let text = session.remoteClipboard.isEmpty
                    ? (NSPasteboard.general.string(forType: .string) ?? "")
                    : session.remoteClipboard
                if !text.isEmpty { Pasteboard.copy(text) }
            }
            .disabled(!connected && session.remoteClipboard.isEmpty)
            Divider()
            Toggle("View Only", isOn: $session.viewOnly)
            Button("Refresh Screen") { session.refresh() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!connected)
            Divider()
            if session.phase.isTerminal || session.phase == .idle {
                Button("Reconnect") { session.connect() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            } else {
                Button("Disconnect") { session.disconnect() }
            }
        }
    }
#endif
