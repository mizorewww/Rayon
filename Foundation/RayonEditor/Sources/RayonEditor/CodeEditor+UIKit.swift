#if os(iOS)
import RayonDesign
import RunestoneEditor
import SwiftUI
import UIKit

extension EditorLanguage {
    var treeSitter: TreeSitterLanguage? {
        switch self {
        case .plain: return nil
        case .bash: return .bash
        case .c: return .c
        case .cpp: return .cpp
        case .css: return .css
        case .go: return .go
        case .html: return .html
        case .java: return .java
        case .javaScript: return .javaScript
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
        case .typeScript: return .typeScript
        case .yaml: return .yaml
        }
    }
}

public struct CodeEditor: UIViewRepresentable {
    @Binding var text: String
    let language: EditorLanguage
    let indentation: EditorIndentation?
    let wrapsLines: Bool
    let fontSize: CGFloat
    let onCaretChange: (EditorCaret) -> Void
    let onFocusChange: (Bool) -> Void

    public init(
        text: Binding<String>,
        language: EditorLanguage,
        indentation: EditorIndentation? = nil,
        wrapsLines: Bool = false,
        fontSize: CGFloat = 13,
        onCaretChange: @escaping (EditorCaret) -> Void = { _ in },
        onFocusChange: @escaping (Bool) -> Void = { _ in }
    ) {
        _text = text
        self.language = language
        self.indentation = indentation
        self.wrapsLines = wrapsLines
        self.fontSize = fontSize
        self.onCaretChange = onCaretChange
        self.onFocusChange = onFocusChange
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeUIView(context: Context) -> TextView {
        let view = TextView()
        view.backgroundColor = .clear
        view.editorDelegate = context.coordinator
        view.showLineNumbers = true
        view.lineSelectionDisplayType = .line
        view.gutterLeadingPadding = 12
        view.gutterTrailingPadding = 8
        view.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 8)
        view.lineHeightMultiplier = 1.2
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.characterPairs = [Pair("(", ")"), Pair("[", "]"), Pair("{", "}"), Pair("\"", "\""), Pair("'", "'")]
        view.isFindInteractionEnabled = true
        view.verticalOverscrollFactor = 0.4
        view.isLineWrappingEnabled = wrapsLines
        let initialIndentation = indentation ?? EditorIndentation.detect(in: text)
        Self.apply(initialIndentation, to: view)
        context.coordinator.lastIndentation = initialIndentation
        context.coordinator.load(text, into: view)
        return view
    }

    public func updateUIView(_ view: TextView, context: Context) {
        context.coordinator.parent = self
        if view.isLineWrappingEnabled != wrapsLines { view.isLineWrappingEnabled = wrapsLines }
        if let indentation, indentation != context.coordinator.lastIndentation {
            context.coordinator.lastIndentation = indentation
            Self.apply(indentation, to: view)
        }
        if text != context.coordinator.lastText || fontSize != context.coordinator.lastFontSize {
            if indentation == nil {
                let detected = EditorIndentation.detect(in: text)
                context.coordinator.lastIndentation = detected
                Self.apply(detected, to: view)
            }
            context.coordinator.load(text, into: view)
        } else if language != context.coordinator.lastLanguage {
            context.coordinator.lastLanguage = language
            if context.coordinator.inFlightLoads == 0 {
                view.setLanguageMode(language.treeSitter.map { TreeSitterLanguageMode(language: $0) } ?? PlainTextLanguageMode())
            }
        }
    }

    private static func apply(_ indentation: EditorIndentation, to view: TextView) {
        switch indentation {
        case .tabs: view.indentStrategy = .tab(length: 4)
        case let .spaces(width): view.indentStrategy = .space(length: width)
        }
    }

    @MainActor
    public final class Coordinator: NSObject, @preconcurrency TextViewDelegate {
        var parent: CodeEditor
        var lastText = ""
        var lastLanguage = EditorLanguage.plain
        var lastIndentation = EditorIndentation.spaces(4)
        var lastFontSize: CGFloat = 13
        private var loads = 0
        private(set) var inFlightLoads = 0

        init(_ parent: CodeEditor) {
            self.parent = parent
            lastFontSize = parent.fontSize
        }

        func load(_ text: String, into view: TextView) {
            lastText = text
            lastLanguage = parent.language
            lastFontSize = parent.fontSize
            let theme = EditorTheme(size: parent.fontSize)
            let loaded = parent.language
            view.isEditable = false
            loads += 1
            inFlightLoads += 1
            let load = loads
            Task { [weak self, weak view] in
                let ready = await Self.makeState(text: text, theme: theme, language: loaded)
                guard let self else { return }
                self.inFlightLoads = max(0, self.inFlightLoads - 1)
                guard self.loads == load, let view else { return }
                view.setState(ready)
                view.isEditable = true
                if self.lastLanguage != loaded {
                    view.setLanguageMode(self.lastLanguage.treeSitter.map { TreeSitterLanguageMode(language: $0) } ?? PlainTextLanguageMode())
                }
            }
        }

        /// Parsing a large file takes a while; it runs off the main actor.
        @concurrent
        private static func makeState(text: String, theme: EditorTheme, language: EditorLanguage) async -> sending TextViewState {
            language.treeSitter.map { TextViewState(text: text, theme: theme, language: $0) }
                ?? TextViewState(text: text, theme: theme)
        }

        public func textViewDidBeginEditing(_: TextView) {
            parent.onFocusChange(true)
        }

        public func textViewDidEndEditing(_: TextView) {
            parent.onFocusChange(false)
        }

        public func textViewDidChange(_ textView: TextView) {
            // Read `textView.text` once so `lastText` and `parent.text` share
            // the same String storage and `updateUIView` compares in O(1).
            let updated = textView.text
            lastText = updated
            parent.text = updated
        }

        public func textViewDidChangeSelection(_ textView: TextView) {
            if let location = textView.textLocation(at: textView.selectedRange.location) {
                parent.onCaretChange(EditorCaret(line: location.lineNumber + 1, column: location.column + 1))
            }
        }
    }
}

private struct Pair: CharacterPair {
    let leading: String
    let trailing: String
    init(_ leading: String, _ trailing: String) {
        self.leading = leading
        self.trailing = trailing
    }
}

#endif
