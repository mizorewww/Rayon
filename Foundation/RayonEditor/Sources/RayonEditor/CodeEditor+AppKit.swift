#if os(macOS)
import AppKit
import CodeEditLanguages
import CodeEditSourceEditor
import CodeEditTextView
import RayonDesign
import SwiftUI

extension EditorLanguage {
    /// The CodeEditLanguages grammar this language is highlighted with.
    var codeLanguage: CodeLanguage {
        switch self {
        case .plain: return .default
        case .bash: return .bash
        case .c: return .c
        case .cpp: return .cpp
        case .css: return .css
        case .go: return .go
        case .html: return .html
        case .java: return .java
        case .javaScript: return .javascript
        case .json: return .json
        case .lua: return .lua
        case .markdown: return .markdown
        case .perl: return .perl
        case .php: return .php
        case .python: return .python
        case .ruby: return .ruby
        case .rust: return .rust
        case .sql: return .sql
        case .swift: return .swift
        case .toml: return .toml
        case .typeScript: return .typescript
        case .yaml: return .yaml
        }
    }
}

/// The Mac code editor: CodeEditSourceEditor's incremental Tree-sitter
/// highlighting, line-number gutter and find panel (⌘F), in Rayon's colours.
public struct CodeEditor: View {
    @Binding var text: String
    let language: EditorLanguage
    let indentation: EditorIndentation?
    let wrapsLines: Bool
    let fontSize: CGFloat
    private var takesFocus = false
    let onCaretChange: (EditorCaret) -> Void
    @State private var state = SourceEditorState()
    @State private var textSync = EditorTextSync()
    @State private var focus = EditorFocus()
    @State private var rows = EditorRows()
    @State private var initialIndentation: EditorIndentation
    @Environment(\.colorScheme) private var colorScheme

    public init(
        text: Binding<String>,
        language: EditorLanguage,
        indentation: EditorIndentation? = nil,
        wrapsLines: Bool = false,
        fontSize: CGFloat = 13,
        onCaretChange: @escaping (EditorCaret) -> Void = { _ in }
    ) {
        _text = text
        self.language = language
        self.indentation = indentation
        self.wrapsLines = wrapsLines
        self.fontSize = fontSize
        self.onCaretChange = onCaretChange
        _initialIndentation = State(initialValue: indentation ?? EditorIndentation.detect(in: text.wrappedValue))
    }

    /// Whether the text gets the keyboard when the editor appears.
    public func takesFocus(_ takesFocus: Bool) -> Self {
        var editor = self
        editor.takesFocus = takesFocus
        return editor
    }

    private var editorBinding: Binding<String> {
        Binding(
            get: { text },
            set: { updated in
                textSync.noteEditorDidChange(updated)
                text = updated
            }
        )
    }

    public var body: some View {
        SourceEditor(
            editorBinding,
            language: language.codeLanguage,
            configuration: Self.configuration(
                indentation: indentation ?? initialIndentation,
                wrapsLines: wrapsLines,
                fontSize: fontSize,
                dark: colorScheme == .dark
            ),
            state: $state,
            coordinators: takesFocus ? [textSync, rows, focus] : [textSync, rows]
        )
            .onChange(of: text) { textSync.show($0) }
            .onChange(of: state.cursorPositions) { positions in
                guard let start = positions?.first?.start, start.line > 0 else { return }
                onCaretChange(EditorCaret(line: start.line, column: start.column))
            }
    }

    static func configuration(for text: String, wrapsLines: Bool, fontSize: CGFloat, dark: Bool) -> SourceEditorConfiguration {
        configuration(indentation: EditorIndentation.detect(in: text), wrapsLines: wrapsLines, fontSize: fontSize, dark: dark)
    }

    static func configuration(
        indentation: EditorIndentation, wrapsLines: Bool, fontSize: CGFloat, dark: Bool
    ) -> SourceEditorConfiguration {
        let indentOption: IndentOption
        switch indentation {
        case .tabs: indentOption = .tab
        case let .spaces(width): indentOption = .spaces(count: width)
        }
        return SourceEditorConfiguration(
            appearance: .init(
                theme: .rayon(dark: dark),
                font: .monospacedSystemFont(ofSize: fontSize, weight: .regular),
                wrapLines: wrapsLines
            ),
            behavior: .init(indentOption: indentOption),
            // Of our own: the scroll view's automatic ones take back the room
            // the find bar makes for itself above the text.
            layout: .init(contentInsets: NSEdgeInsetsZero),
            peripherals: .init(showMinimap: false, showFoldingRibbon: false)
        )
    }
}

/// Puts text the binding gets from outside the editor into it: a snippet
/// read after the editor appeared, a file loaded again. SourceEditor takes
/// its binding's text once, when it is made, and from then on only writes
/// the binding.
@MainActor
final class EditorTextSync: @preconcurrency TextViewCoordinator {
    private weak var controller: TextViewController?
    private var lastKnownText: String?

    func prepareCoordinator(controller: TextViewController) {
        self.controller = controller
    }

    func destroy() {
        controller = nil
        lastKnownText = nil
    }

    func noteEditorDidChange(_ text: String) {
        lastKnownText = text
    }

    func show(_ text: String) {
        guard let controller else { return }
        if let lastKnownText, lastKnownText == text { return }
        lastKnownText = text
        guard controller.text != text else { return }
        controller.setText(text)
    }
}

/// Gives the text the keyboard when the editor appears, with the caret at its
/// start: SourceEditor shows none until it is clicked.
@MainActor
final class EditorFocus: @preconcurrency TextViewCoordinator {
    func prepareCoordinator(controller _: TextViewController) {}

    func controllerDidAppear(controller: TextViewController) {
        if controller.cursorPositions.isEmpty { controller.setCursorPositions([CursorPosition(line: 1, column: 1)]) }
        controller.view.window?.makeFirstResponder(controller.textView)
    }
}

/// Draws each row of a wrapped line as wide as its own text.
/// CodeEditTextView 0.12.1 sets the text that follows a row into it too, so
/// that the start of the next one showed again at its end
/// (CodeEditApp/CodeEditTextView#122).
@MainActor
final class EditorRows: @preconcurrency TextViewCoordinator, @preconcurrency TextLayoutManagerRenderDelegate {
    func prepareCoordinator(controller: TextViewController) {
        controller.textView.layoutManager.renderDelegate = self
    }

    func lineFragmentView(for _: LineFragment) -> LineFragmentView { Row() }

    private final class Row: LineFragmentView {
        override func setLineFragment(_ newFragment: LineFragment, fragmentRange: NSRange, renderer: LineFragmentRenderer) {
            super.setLineFragment(newFragment, fragmentRange: fragmentRange, renderer: renderer)
            guard newFragment.contents.count == 1, case let .text(line) = newFragment.contents[0].data else { return }
            let end = CTLineGetStringRange(line).location + fragmentRange.length
            clipsToBounds = end < CTLineGetStringRange(line).location + CTLineGetStringRange(line).length
            if clipsToBounds { frame.size.width = CTLineGetOffsetForStringIndex(line, end, nil) }
        }
    }
}

extension EditorTheme {
    /// Editor colours drawn from the app's tokens, so the editor reads as part
    /// of Rayon in light and dark mode rather than as a separate tool.
    @MainActor static func rayon(dark: Bool) -> EditorTheme { dark ? rayonDark : rayonLight }

    // Built once: the editor reloads whenever its configuration compares
    // unequal, and fresh dynamic colours never compare equal.
    @MainActor private static let rayonLight = theme(background: windowBackground(in: .aqua))
    @MainActor private static let rayonDark = theme(background: windowBackground(in: .darkAqua))

    /// The window's background as it is in one mode: the editor reads its
    /// brightness, which AppKit raises on for a dynamic colour.
    private static func windowBackground(in appearance: NSAppearance.Name) -> NSColor {
        var color = NSColor.white
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            color = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? color
        }
        return color
    }

    private static func theme(background: NSColor) -> EditorTheme {
        EditorTheme(
            text: Attribute(color: NSColor(Color.rxInk)),
            insertionPoint: NSColor(Color.rxAccent),
            invisibles: Attribute(color: NSColor(Color.rxInkTertiary)),
            background: background,
            lineHighlight: NSColor(Color.rxAccent).withAlphaComponent(0.07),
            selection: .selectedTextBackgroundColor,
            keywords: Attribute(color: NSColor(EditorPalette.keyword)),
            commands: Attribute(color: NSColor(EditorPalette.function)),
            types: Attribute(color: NSColor(EditorPalette.type)),
            attributes: Attribute(color: NSColor(EditorPalette.property)),
            variables: Attribute(color: NSColor(EditorPalette.function)),
            values: Attribute(color: NSColor(EditorPalette.constant)),
            numbers: Attribute(color: NSColor(EditorPalette.number)),
            strings: Attribute(color: NSColor(EditorPalette.string)),
            characters: Attribute(color: NSColor(EditorPalette.string)),
            comments: Attribute(color: NSColor(EditorPalette.comment), italic: true)
        )
    }
}

private extension NSColor {
    convenience init(_ swatch: EditorPalette.Swatch) {
        self.init(name: nil) { appearance in
            let rgb = swatch.components(dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        }
    }
}
#endif
