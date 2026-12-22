//
//  RayonCommands.swift
//  Rayon
//
//  The menu-bar commands, on the Mac and on iPad (whose hardware keyboard
//  lists them when ⌘ is held). Terminal, Editor and Go act on the page in
//  front through FocusedCommands; the Mac's app and window commands are in
//  RayonCommands+macOS. Their keys are the ones Settings › Shortcuts has.
//

import RayonModule
import SwiftUI

struct RayonCommands: Commands {
    @FocusedValue(\.terminalCommands) private var terminal
    @FocusedValue(\.editorCommands) private var editor
    @FocusedValue(\.fileBrowserCommands) private var files
    @FocusedValue(\.deleteSelection) private var deleteSelection
    @AppSetting(AppSettings.terminalFontSize) private var fontSize

    var body: some Commands {
        #if os(macOS)
            MacAppCommands()
        #endif
        CommandGroup(after: .newItem) {
            #if os(iOS)
                Button("New Terminal Tab", action: run(terminal?.newTab))
                    .shortcut(.newTerminal)
                    .disabled(terminal?.newTab == nil)
            #endif
            Button("Open File…", action: run(editor?.openFile))
                .shortcut(.openFile)
                .disabled(editor == nil)
        }
        CommandGroup(after: .saveItem) {
            Button("Save", action: run(editor?.save))
                .shortcut(.saveFile)
                .disabled(editor?.save == nil)
            #if os(iOS)
                // The Mac's ⌘W closes the session page in front instead.
                if terminal != nil {
                    Button("Close Tab", action: run(terminal?.closeTab))
                        .shortcut(.closeTab)
                        .disabled(terminal?.closeTab == nil)
                } else {
                    Button("Close File", action: run(editor?.closeFile))
                        .shortcut(.closeTab)
                        .disabled(editor?.closeFile == nil)
                }
            #else
                Button("Close File", action: run(editor?.closeFile))
                    .shortcut(.closeFile)
                    .disabled(editor?.closeFile == nil)
            #endif
        }
        CommandGroup(after: .pasteboard) {
            Button("Delete…", action: run(deleteSelection))
                .shortcut(.deleteSelection)
                .disabled(deleteSelection == nil)
        }
        CommandMenu("Terminal") {
            Button("Find in Terminal", action: run(terminal?.find))
                .shortcut(.findInTerminal)
                .disabled(terminal == nil)
            Divider()
            Button("Split Right", action: run(terminal?.splitRight))
                .shortcut(.splitRight)
                .disabled(terminal?.splitRight == nil)
            Button("Split Down", action: run(terminal?.splitDown))
                .shortcut(.splitDown)
                .disabled(terminal?.splitDown == nil)
            #if os(macOS)
                Button("Split with Server…", action: run(terminal?.splitWithServer))
                    .shortcut(.splitWithServer)
                    .disabled(terminal?.splitWithServer == nil)
            #endif
            Divider()
            Button("Smaller Text") { terminal?.adjustFontSize?(-1) }
                .shortcut(.smallerText)
                .disabled(terminal?.adjustFontSize == nil || fontSize <= 4)
            Button("Larger Text") { terminal?.adjustFontSize?(1) }
                .shortcut(.largerText)
                .disabled(terminal?.adjustFontSize == nil || fontSize >= 30)
            #if os(macOS)
                Button("Actual Size", action: run(terminal?.resetFontSize))
                    .shortcut(.actualSize)
                    .disabled(terminal == nil || fontSize == AppSettings.terminalFontSize.defaultValue)
                Divider()
                Button("Rename…", action: run(terminal?.rename))
                    .shortcut(.renameTerminal)
                    .disabled(terminal?.rename == nil)
                TerminalStateCommands()
            #endif
            Divider()
            #if os(macOS)
                SessionCommands()
            #else
                Button("Previous Tab") { terminal?.cycleTab(-1) }
                    .shortcut(.previousTab)
                    .disabled((terminal?.tabCount ?? 0) < 2)
                Button("Next Tab") { terminal?.cycleTab(1) }
                    .shortcut(.nextTab)
                    .disabled((terminal?.tabCount ?? 0) < 2)
                if let terminal, terminal.tabCount > 0 {
                    Divider()
                    // ⌘1…⌘8 pick that tab, ⌘9 the last.
                    ForEach(0 ..< min(terminal.tabCount, 8), id: \.self) { index in
                        Button("Tab \(index + 1)") { terminal.selectTab(index) }
                            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    }
                    Button("Last Tab") { terminal.selectTab(terminal.tabCount - 1) }
                        .keyboardShortcut("9", modifiers: .command)
                }
            #endif
        }
        CommandMenu("Go") {
            Button("Back", action: run(files?.back))
                .shortcut(.goBack)
                .disabled(files?.back == nil)
            Button("Forward", action: run(files?.forward))
                .shortcut(.goForward)
                .disabled(files?.forward == nil)
            Button("Enclosing Folder", action: run(files?.enclosingFolder))
                .shortcut(.enclosingFolder)
                .disabled(files?.enclosingFolder == nil)
            Button("Go to Folder…", action: run(files?.goToFolder))
                .shortcut(.goToFolder)
                .disabled(files?.goToFolder == nil)
            Divider()
            Button("Reload", action: run(files?.reload))
                .shortcut(.reload)
                .disabled(files?.reload == nil)
        }
    }
}

/// A command's action, held back while the Mac shows a sheet or a modal
/// over the window: the menu bar stays live under one.
@MainActor func run(_ action: (() -> Void)?) -> () -> Void {
    {
        #if os(macOS)
            if MainWindow.isShowingSheetOrModal { return }
        #endif
        action?()
    }
}
