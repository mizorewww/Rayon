//
//  TerminalClipboardSettings.swift
//  Rayon
//
//  Settings › Mouse & Clipboard, above Ghostty's copy settings: what programs
//  may do with the clipboard and links, and Rayon's own Copy on Select, since a touch
//  selection never passes through Ghostty's `copy-on-select`.
//

import RayonModule
import RayonTerminal
import SwiftUI

struct TerminalAccessSettings: View {
    @AppSetting(AppSettings.terminalClipboardWrite, title: "Replace the clipboard") private var write
    @AppSetting(AppSettings.terminalClipboardRead, title: "Read the clipboard") private var read
    @AppSetting(AppSettings.terminalOpensLinks, title: "Open links to other apps") private var opensLinks

    var body: some View {
        picker($write) {
            Text("Replace the clipboard")
            Text("So a copy in vim or tmux on a server lands here (OSC 52).")
        }
        picker($read) {
            Text("Read the clipboard")
            Text("It can hold passwords. Rayon shows what the program would get.")
        }
        picker($opensLinks) {
            Text("Open links to other apps")
            Text("When you open a link that is not a web page, such as mailto: or vscode:.")
        }
    }

    private func picker(_ access: Binding<TerminalAccess>, @ViewBuilder label: () -> some View) -> some View {
        Picker(selection: access) {
            ForEach(TerminalAccess.allCases, id: \.self) { Text($0.title).tag($0) }
        } label: {
            label()
        }
    }
}

struct TerminalClipboardSettings: View {
    @AppSetting(AppSettings.terminalCopiesOnSelect, title: "Copy on select") private var copiesOnSelect

    var body: some View {
        Toggle(isOn: $copiesOnSelect) {
            Text("Copy on select")
            // As in the terminal's own rows, which it is among.
            Text("Copy text to the clipboard as soon as you finish selecting it.")
                .font(.caption)
        }
    }
}
