//
//  AppCommand+Shortcut.swift
//  Rayon
//
//  What a command is called, and its keys on a menu item or in a tooltip,
//  as Settings › Shortcuts has them.
//

import RayonModule
import RayonTerminal
import SwiftUI

extension AppCommand {
    var title: String {
        switch self {
        case .commandPalette: String(localized: "Command Palette")
        case .newSession: String(localized: "New Session")
        case .newWindow: String(localized: "New Window")
        case .closeWindow: String(localized: "Close Window")
        case .newServer: String(localized: "New Server")
        case .showHome: String(localized: "Show Home")
        case .showServers: String(localized: "Show Servers")
        case .showIdentities: String(localized: "Show Identities")
        case .showSnippets: String(localized: "Show Snippets")
        case .showPortForward: String(localized: "Show Port Forward")
        case .deleteSelection: String(localized: "Delete Selected Items")
        case .toggleSidebar: String(localized: "Hide or Show Sidebar")
        case .settings: String(localized: "Settings")
        case .newTerminal: String(localized: "New Terminal")
        case .newLocalTerminal: String(localized: "New Local Terminal")
        case .openTerminals: String(localized: "Open Terminals")
        case .closeTab: String(localized: "Close Tab")
        case .renameTerminal: String(localized: "Rename Terminal")
        case .muteTerminal: String(localized: "Mute or Unmute Alerts")
        case .reconnectTerminal: String(localized: "Reconnect Terminal")
        case .previousTab: String(localized: "Previous Tab")
        case .nextTab: String(localized: "Next Tab")
        case .findInTerminal: String(localized: "Find in Terminal")
        case .smallerText: String(localized: "Smaller Text")
        case .largerText: String(localized: "Larger Text")
        case .actualSize: String(localized: "Actual Size")
        case .splitRight: String(localized: "Split Right")
        case .splitDown: String(localized: "Split Down")
        case .splitWithServer: String(localized: "Split with Server")
        case .openFile: String(localized: "Open File")
        case .saveFile: String(localized: "Save")
        case .closeFile: String(localized: "Close File")
        case .goBack: String(localized: "Back")
        case .goForward: String(localized: "Forward")
        case .enclosingFolder: String(localized: "Enclosing Folder")
        case .goToFolder: String(localized: "Go to Folder")
        case .reload: String(localized: "Reload")
        case .sendCtrlAltDelete: String(localized: "Send Ctrl+Alt+Delete")
        case .pasteToRemote: String(localized: "Paste Clipboard to Remote")
        case .copyRemoteClipboard: String(localized: "Copy Remote Clipboard")
        case .toggleViewOnly: String(localized: "View Only")
        case .refreshScreen: String(localized: "Refresh Screen")
        case .reconnectDesktop: String(localized: "Reconnect Desktop")
        case .disconnectDesktop: String(localized: "Disconnect Desktop")
        }
    }

    /// Its name, and its keys in `shortcuts`.
    func help(in shortcuts: CommandShortcuts) -> String {
        shortcuts[self].map { "\(title) (\($0.text))" } ?? title
    }
}

extension View {
    /// Gives a menu item the keys `command` has now; nil gives it none.
    func shortcut(_ command: AppCommand?) -> some View {
        modifier(CommandShortcut(command: command))
    }

    /// A tooltip with the command's name and the keys it has now.
    func help(_ command: AppCommand) -> some View {
        modifier(CommandHelp(command: command))
    }
}

private struct CommandShortcut: ViewModifier {
    let command: AppCommand?
    #if os(macOS)
        @AppSetting(AppSettings.shortcuts) private var shortcuts
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
            content.keyboardShortcut(command.flatMap { shortcuts[$0] }?.keyboardShortcut)
        #else
            // The keys recorded on a Mac are for Macs: there is no page here
            // to see or change them.
            content.keyboardShortcut(command?.defaultShortcut?.keyboardShortcut)
        #endif
    }
}

private struct CommandHelp: ViewModifier {
    let command: AppCommand
    @AppSetting(AppSettings.shortcuts) private var shortcuts

    func body(content: Content) -> some View {
        content.help(command.help(in: shortcuts))
    }
}
