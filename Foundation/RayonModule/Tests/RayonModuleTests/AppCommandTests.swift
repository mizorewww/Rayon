//
//  AppCommandTests.swift
//  RayonModuleTests
//

import Foundation
@testable import RayonModule
import RayonTerminal
import SwiftUI
import Testing

struct AppCommandTests {
    /// The keys Rayon 3.2's menus had, and those of the commands added since.
    @Test
    func defaultsAreTheKeysTheMenusHad() {
        let shown = AppCommand.allCases.compactMap { command in command.defaultShortcut.map { "\(command.id) \($0.text)" } }
        #expect(shown == [
            "commandPalette ⇧⌘P", "newSession ⌘N", "newWindow ⌃⌘N", "closeWindow ⇧⌘W", "newServer ⇧⌘N",
            "showHome ⌘1", "showServers ⌘2", "showIdentities ⌘3", "showSnippets ⌘4", "showPortForward ⌘5",
            "deleteSelection ⌘⌫", "toggleSidebar ⌃⌘S", "settings ⌘,",
            "newTerminal ⌘T", "newLocalTerminal ⌥⌘T", "openTerminals ⇧⌘T", "closeTab ⌘W",
            "previousTab ⇧⌘[", "nextTab ⇧⌘]", "findInTerminal ⌘F", "smallerText ⌘-", "largerText ⌘+", "actualSize ⌘0",
            "splitRight ⌘D", "splitDown ⇧⌘D", "splitWithServer ⌥⌘D",
            "openFile ⌘O", "saveFile ⌘S", "goBack ⌘[", "goForward ⌘]", "enclosingFolder ⌘↑", "goToFolder ⇧⌘G", "reload ⌘R",
            "pasteToRemote ⇧⌘V", "refreshScreen ⌘R", "reconnectDesktop ⇧⌘R",
        ])
        #expect(AppCommand.largerText.defaultShortcut?.keyboardShortcut == KeyboardShortcut("+", modifiers: .command))
        #expect(AppCommand.previousTab.defaultShortcut?.keyboardShortcut == KeyboardShortcut("[", modifiers: [.command, .shift]))
        #expect(AppCommand.deleteSelection.defaultShortcut?.keyboardShortcut == KeyboardShortcut(.delete, modifiers: .command))
    }

    @Test
    func everyCommandIsInOneGroup() {
        #expect(AppCommand.Group.allCases.flatMap(\.commands) == AppCommand.allCases)
    }

    @Test
    func onlyChangedKeysAreKept() throws {
        var shortcuts = CommandShortcuts()
        #expect(shortcuts[.splitRight] == "super+d")
        shortcuts[.splitRight] = "super+shift+backslash"
        shortcuts[.reload] = nil
        shortcuts[.closeFile] = "ctrl+super+="
        shortcuts[.newTerminal] = "super+t"
        #expect(shortcuts[.splitRight]?.text == "⇧⌘\\")
        #expect(shortcuts[.reload] == nil)
        #expect(shortcuts.isChanged(.reload))
        #expect(!shortcuts.isChanged(.newTerminal))

        let data = try JSONEncoder().encode(shortcuts)
        #expect(try JSONDecoder().decode([String].self, from: data) == ["closeFile=ctrl+super+=", "reload=", "splitRight=shift+super+\\"])
        #expect(try JSONDecoder().decode(CommandShortcuts.self, from: data) == shortcuts)

        shortcuts.reset(.reload)
        shortcuts[.closeFile] = nil
        shortcuts[.splitRight] = "super+d"
        #expect(shortcuts.isEmpty)
        #expect(shortcuts == CommandShortcuts())
    }

    /// Another device may run a newer Rayon.
    @Test
    func commandsThisVersionDoesNotHaveAreKept() throws {
        let stored = Data(#"["reload=super+nothing","somethingNew=super+j","splitRight=super+j","junk"]"#.utf8)
        let shortcuts = try JSONDecoder().decode(CommandShortcuts.self, from: stored)
        #expect(shortcuts[.splitRight] == "super+j")
        #expect(shortcuts[.reload] == "super+r")
        #expect(try JSONDecoder().decode([String].self, from: JSONEncoder().encode(shortcuts)) == ["somethingNew=super+j", "splitRight=super+j"])
    }

    @Test
    func noCommandComesWithAnothersKeys() {
        let shortcuts = CommandShortcuts()
        for command in AppCommand.allCases {
            #expect(shortcuts.commands(sharingKeysWith: command).isEmpty)
            guard let keys = command.defaultShortcut else { continue }
            #expect(shortcuts.commands(using: keys, on: command.pages, includingDefaults: true) == [command])
        }
    }

    @Test
    func sharedKeysAreNamedOnBothCommands() {
        var shortcuts = CommandShortcuts()
        shortcuts[.newServer] = "super+d"
        #expect(shortcuts.commands(sharingKeysWith: .newServer) == [.splitRight])
        #expect(shortcuts.commands(sharingKeysWith: .splitRight) == [.newServer])
        // A folder and a remote desktop are never in front together.
        shortcuts[.goBack] = "super+shift+r"
        #expect(shortcuts.commands(sharingKeysWith: .goBack).isEmpty)
        #expect(shortcuts.commands(sharingKeysWith: .reconnectDesktop).isEmpty)
        #expect(shortcuts.commands(using: "super+d", on: .terminal, includingDefaults: false) == [.newServer])
    }
}
