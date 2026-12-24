//
//  SnippetEditor.swift
//  Rayon
//
//  New / Edit Snippet: Name, Group, Comment; Icon (a grid of SF Symbols
//  and the full picker); the command, highlighted as shell.
//

import RayonDesign
import RayonEditor
import RayonModule
import SwiftUI
import SymbolPicker

struct SnippetEditor: View {
    /// nil creates a new snippet.
    let snippet: RDSnippet.ID?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var group = ""
    @State private var code = "#!/bin/bash\n"
    @State private var comment = ""
    @State private var symbol = "terminal"
    @ScaledMetric private var symbolWidth: CGFloat = 32
    @State private var showsAllSymbols = false
    #if os(iOS)
        @State private var isTypingCommand = false
    #endif

    /// SF Symbols offered in the icon grid, with what VoiceOver calls them.
    private static let symbols: KeyValuePairs<String, LocalizedStringResource> = [
        "terminal": "Terminal", "chevron.left.forwardslash.chevron.right": "Code",
        "arrow.clockwise": "Restart", "power": "Power", "trash": "Trash", "externaldrive": "Disk",
        "cpu": "Processor", "memorychip": "Memory", "network": "Network", "globe": "Globe",
        "lock": "Lock", "key": "Key", "shippingbox": "Package", "hammer": "Hammer",
        "wrench.and.screwdriver": "Tools", "doc.text": "Document", "folder": "Folder", "clock": "Clock",
        "bolt": "Bolt", "flame": "Flame", "ladybug": "Bug", "chart.bar": "Chart",
        "server.rack": "Server", "magnifyingglass": "Search",
    ]

    init(snippet: RDSnippet.ID?) {
        self.snippet = snippet
        if let read = snippet.flatMap({ RayonStore.shared.snippet($0) }) {
            _name = State(initialValue: read.name)
            _group = State(initialValue: read.group)
            _code = State(initialValue: read.code)
            _comment = State(initialValue: read.comment)
            _symbol = State(initialValue: read.displaySymbol)
        }
    }

    private var isNew: Bool { snippet == nil }

    /// The grid always shows the current symbol.
    private var symbolChoices: [String] {
        let offered = Self.symbols.map(\.key)
        return offered.contains(symbol) ? offered : [symbol] + offered.dropLast()
    }

    /// A symbol from More Symbols has no name of ours: its own, in words.
    private func symbolName(_ symbol: String) -> String {
        Self.symbols.first { $0.key == symbol }.map { String(localized: $0.value) }
            ?? symbol.replacingOccurrences(of: ".", with: " ")
    }

    var body: some View {
        ScrollViewReader { reader in
            form
            #if os(iOS)
                // A form keeps the system's own text fields above the
                // keyboard; the editor is none.
                .onChange(of: isTypingCommand) {
                    if isTypingCommand { reader.scrollTo(Self.commandID, anchor: .top) }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    if isTypingCommand { withAnimation { reader.scrollTo(Self.commandID, anchor: .top) } }
                }
            #endif
        }
        .editorSheet(
            isNew ? "New Snippet" : "Edit Snippet",
            width: 520,
            maxHeight: 460,
            confirmTitle: isNew ? "Create" : "Save",
            canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty,
            confirmShortcut: KeyboardShortcut("s", modifiers: .command),
            onCancel: { dismiss() },
            onConfirm: save
        )
    }

    private static let commandID = "command"

    private var commandEditor: some View {
        let size = CGFloat(AppSettings.terminalFontSize.value)
        #if os(iOS)
            return CodeEditor(text: $code, language: .bash, wrapsLines: true, fontSize: size, onFocusChange: { isTypingCommand = $0 })
        #else
            return CodeEditor(text: $code, language: .bash, wrapsLines: true, fontSize: size)
        #endif
    }

    private var form: some View {
        Form {
            Section {
                FormField("Name", text: $name, prompt: Text("Restart nginx"))
                FormField("Group", text: $group, prompt: Text("Default"))
                FormField("Comment", text: $comment, prompt: Text("Optional"))
            }
            Section("Icon") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: symbolWidth), spacing: 4)], spacing: 4) {
                    ForEach(symbolChoices, id: \.self) { item in
                        Button {
                            symbol = item
                        } label: {
                            Image(systemName: item)
                                .foregroundStyle(symbol == item ? Color.rxOnAccent : Color.rxInkSecondary)
                                .frame(maxWidth: .infinity, minHeight: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(symbol == item ? Color.rxAccent : Color.clear)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(symbolName(item))
                        .accessibilityLabel(symbolName(item))
                        .accessibilityAddTraits(symbol == item ? .isSelected : [])
                    }
                }
                // Picking a symbol closes it; going back leaves the symbol as it was.
                Button("More Symbols…") { showsAllSymbols = true }
                    .popover(isPresented: $showsAllSymbols) {
                        SymbolPicker(symbol: $symbol)
                    }
            }
            Section("Command") {
                commandEditor
                    .frame(height: 200)
                    // The line numbers' background reaches past it.
                    .clipped()
                    .id(Self.commandID)
            }
            if let snippet {
                Section {
                    Button("Delete Snippet", systemImage: "trash", role: .destructive) {
                        SnippetActions.delete(snippet) { dismiss() }
                    }
                    .destructiveIcon()
                }
            }
        }
        .formStyle(.grouped)
    }

    private func save() {
        let store = RayonStore.shared
        var target = snippet.flatMap { store.snippet($0) } ?? RDSnippet(name: "", group: "", code: "", comment: "")
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.group = group.trimmingCharacters(in: .whitespaces)
        target.code = code
        target.comment = comment
        target.symbol = symbol
        store.save(target)
        dismiss()
    }
}
