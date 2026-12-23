//
//  AppCommand+Action.swift
//  Rayon
//
//  What each of the Mac's commands does now, for the menu bar and for the
//  command palette.
//

#if os(macOS)
    import AppKit
    import RayonModule
    import SwiftUI

    /// What the page in front offers, for the commands that act on it.
    struct CommandTarget {
        var terminal: TerminalCommandActions?
        var editor: EditorCommandActions?
        var files: FileBrowserCommandActions?
        var deleteSelection: (() -> Void)?
    }

    extension AppCommand {
        /// The page of the Library it shows, if that is what it does.
        private var place: Route? {
            switch self {
            case .showHome: .home
            case .showServers: .servers
            case .showIdentities: .identities
            case .showSnippets: .snippets
            case .showPortForward: .portForward
            default: nil
            }
        }

        /// Whether its keys are its own now: ⌘1…⌘9 go to what is open, if
        /// anything is.
        @MainActor var hasKeys: Bool {
            guard place != nil, !AppRouter.shared.openHosts.isEmpty, let keys = AppSettings.shortcuts.value[self] else { return true }
            return !(1 ... 9).contains { keys.rawValue == "super+\($0)" }
        }

        /// Nil while there is nothing for the command to act on.
        @MainActor func action(on target: CommandTarget = .init()) -> (() -> Void)? {
            let router = AppRouter.shared
            let terminal = router.terminalInFront
            let desktop = router.desktopInFront
            let hasOtherTabs = router.openRoutes.contains { $0 != router.route }

            func when(_ isPossible: Bool, _ action: @escaping () -> Void) -> (() -> Void)? { isPossible ? action : nil }

            return switch self {
            case .commandPalette: { router.show(.commands) }
            case .newSession: { router.show(.newSession) }
            case .newWindow: when(router.openWindow != nil) { router.openWindow?(id: RayonApp.mainWindow) }
            case .closeWindow: { NSApp.keyWindow?.performClose(nil) }
            case .newServer: { ServerActions.create() }
            case .showHome, .showServers, .showIdentities, .showSnippets, .showPortForward: place.map { place in { router.route = place } }
            case .deleteSelection: target.deleteSelection
            case .toggleSidebar: { NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil) }
            case .settings: { router.openSettings() }
            case .newTerminal: { router.newTerminal() }
            case .newLocalTerminal: { router.openLocalTerminal(another: true) }
            case .openTerminals: { router.openTerminals() }
            case .closeTab: when(router.route.isSession) { router.closeTabInFront() }
            case .renameTerminal: target.terminal?.rename
            case .muteTerminal: when(terminal != nil) { terminal?.isMuted.toggle() }
            case .reconnectTerminal: when(terminal?.closed == true) { terminal?.reconnect() }
            case .previousTab: when(hasOtherTabs) { router.showTab(-1) }
            case .nextTab: when(hasOtherTabs) { router.showTab(1) }
            case .findInTerminal: target.terminal?.find
            case .smallerText: target.terminal?.adjustFontSize.map { adjust in { adjust(-1) } }
            case .largerText: target.terminal?.adjustFontSize.map { adjust in { adjust(1) } }
            case .actualSize: target.terminal?.resetFontSize
            case .splitRight: target.terminal?.splitRight
            case .splitDown: target.terminal?.splitDown
            case .splitWithServer: target.terminal?.splitWithServer
            case .openFile: target.editor?.openFile
            case .saveFile: target.editor?.save
            case .closeFile: target.editor?.closeFile
            case .goBack: target.files?.back
            case .goForward: target.files?.forward
            case .enclosingFolder: target.files?.enclosingFolder
            case .goToFolder: target.files?.goToFolder
            case .reload: target.files?.reload
            case .sendCtrlAltDelete: when(desktop?.acceptsInput == true) { desktop?.sendKeys(RemoteDesktopSpecialKeys.ctrlAltDelete) }
            case .pasteToRemote: when(desktop?.phase == .connected) { desktop?.pasteClipboard() }
            case .copyRemoteClipboard:
                when(desktop?.phase == .connected || desktop?.remoteClipboard.isEmpty == false) { desktop?.copyRemoteClipboard() }
            case .toggleViewOnly: when(desktop != nil) { desktop?.viewOnly.toggle() }
            case .refreshScreen: when(desktop?.phase == .connected) { desktop?.refresh() }
            case .reconnectDesktop: when(desktop?.isOver == true) { desktop?.connect() }
            case .disconnectDesktop: when(desktop?.isOver == false) { desktop?.disconnect() }
            }
        }
    }

    /// A menu item that does what its command does now, except behind a
    /// sheet. It follows nothing itself: whoever shows it does.
    struct CommandItem: View {
        private let title: LocalizedStringKey
        private let command: AppCommand?
        private let action: (() -> Void)?

        init(_ title: LocalizedStringKey, _ command: AppCommand) {
            self.title = title
            self.command = command.hasKeys ? command : nil
            action = command.action()
        }

        var body: some View {
            Button(title, action: run(action))
                .shortcut(command)
                .disabled(action == nil)
        }
    }

    extension RemoteDesktopSession {
        /// Or not begun yet.
        var isOver: Bool { phase.isTerminal || phase == .idle }

        fileprivate func pasteClipboard() {
            syncLocalClipboardIfChanged()
            if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty { pushClipboard(text) }
        }

        fileprivate func copyRemoteClipboard() {
            syncLocalClipboardIfChanged()
            let text = remoteClipboard.isEmpty ? NSPasteboard.general.string(forType: .string) ?? "" : remoteClipboard
            if !text.isEmpty { Pasteboard.copy(text) }
        }
    }
#endif
