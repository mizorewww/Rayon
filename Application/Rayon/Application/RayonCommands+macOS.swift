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
        @FocusedValue(\.sidebarIsHidden) private var sidebarIsHidden
        @AppSetting(AppSettings.shortcuts) private var shortcuts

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
                    .shortcut(.settings)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Session…", action: run { AppRouter.shared.show(.newSession) })
                    .shortcut(.newSession)
                Button("New Server…", action: run { ServerActions.create() })
                    .shortcut(.newServer)
                Button("New Terminal") { AppRouter.shared.newTerminal() }
                    .shortcut(.newTerminal)
                Button("New Local Terminal") { AppRouter.shared.openLocalTerminal(another: true) }
                    .shortcut(.newLocalTerminal)
                Button("Open Terminals…", action: run { AppRouter.shared.openTerminals() })
                    .shortcut(.openTerminals)
                Button("New Window") { openWindow(id: RayonApp.mainWindow) }
                    .shortcut(.newWindow)
            }
            if router.route.isSession {
                if shortcuts[.closeTab] == AppCommand.closeTab.defaultShortcut {
                    CommandGroup(replacing: .saveItem) { closeTab }
                } else {
                    // The system's Close has ⌘W to itself again.
                    CommandGroup(before: .saveItem) { closeTab }
                }
            }
            if let desktop = router.desktopInFront {
                CommandMenu("Desktop") {
                    DesktopCommands(session: desktop)
                }
            }
            CommandGroup(replacing: .sidebar) {
                Button(sidebarIsHidden == true ? "Show Sidebar" : "Hide Sidebar") {
                    NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
                }
                .shortcut(.toggleSidebar)
                .disabled(sidebarIsHidden == nil)
                Divider()
                place("Home", .home, .showHome)
                place("Dashboard", .dashboard)
                place("Servers", .servers, .showServers)
                place("Identities", .identities, .showIdentities)
                place("Snippets", .snippets, .showSnippets)
                place("Port Forward", .portForward, .showPortForward)
                place("Remote Desktop", .desktops)
                Divider()
            }
        }

        private var closeTab: some View {
            Button("Close Tab") {
                // ⌘W in Settings closes Settings, not the main window's tab.
                if let window = NSApp.keyWindow, !MainWindow.ordinaryWindows.contains(window) {
                    window.performClose(nil)
                } else {
                    AppRouter.shared.closeTabInFront()
                }
            }
            .shortcut(.closeTab)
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

        private func place(_ title: LocalizedStringResource, _ route: Route, _ command: AppCommand? = nil) -> some View {
            Button(title) { AppRouter.shared.route = route }
                // ⌘1…⌘9 go to what is open, if anything is.
                .shortcut(router.openHosts.isEmpty ? command : nil)
        }
    }

    /// Going from one open session to another, in the sidebar's order.
    struct SessionCommands: View {
        @ObservedObject private var router = AppRouter.shared

        var body: some View {
            let open = router.openRoutes
            Button("Previous Tab", action: run { router.showTab(-1) })
                .shortcut(.previousTab)
                .disabled(open.allSatisfy { $0 == router.route })
            Button("Next Tab", action: run { router.showTab(1) })
                .shortcut(.nextTab)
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
    }

    private struct DesktopCommands: View {
        @ObservedObject var session: RemoteDesktopSession

        var body: some View {
            let connected = session.phase == .connected
            Button("Send Ctrl+Alt+Delete") { session.sendKeys(RemoteDesktopSpecialKeys.ctrlAltDelete) }
                .shortcut(.sendCtrlAltDelete)
                .disabled(!connected || session.viewOnly)
            Button("Paste Clipboard to Remote") {
                session.syncLocalClipboardIfChanged()
                if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
                    session.pushClipboard(text)
                }
            }
            .shortcut(.pasteToRemote)
            .disabled(!connected)
            Button("Copy Remote Clipboard") {
                session.syncLocalClipboardIfChanged()
                let text = session.remoteClipboard.isEmpty
                    ? (NSPasteboard.general.string(forType: .string) ?? "")
                    : session.remoteClipboard
                if !text.isEmpty { Pasteboard.copy(text) }
            }
            .shortcut(.copyRemoteClipboard)
            .disabled(!connected && session.remoteClipboard.isEmpty)
            Divider()
            Toggle("View Only", isOn: $session.viewOnly)
                .shortcut(.toggleViewOnly)
            Button("Refresh Screen") { session.refresh() }
                .shortcut(.refreshScreen)
                .disabled(!connected)
            Divider()
            if session.phase.isTerminal || session.phase == .idle {
                Button("Reconnect") { session.connect() }
                    .shortcut(.reconnectDesktop)
            } else {
                Button("Disconnect") { session.disconnect() }
                    .shortcut(.disconnectDesktop)
            }
        }
    }
#endif
