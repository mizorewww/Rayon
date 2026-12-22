//
//  TerminalClipboardPrompt.swift
//  Rayon
//
//  Asks before a program in a terminal reads or replaces the clipboard, when
//  Settings › Mouse & Clipboard says to ask, and before a paste that could
//  run commands. The question shows the text it is about.
//

import RayonModule
import RayonTerminal

@MainActor
final class TerminalClipboardPrompt {
    static let shared = TerminalClipboardPrompt()

    /// The terminals with a question up: a program that keeps asking gets no
    /// second one.
    private var asking: Set<TerminalContext.ID> = []
    /// What a program was told for as long as its terminal is open.
    private var remembered: [TerminalContext.ID: [TerminalClipboardQuestion.Kind: Bool]] = [:]

    func start() {
        TerminalManager.shared.onClipboardQuestion = { [weak self] in self?.ask(about: $1, in: $0) }
    }

    private func ask(about question: TerminalClipboardQuestion, in context: TerminalContext) {
        // A closed terminal runs on for a moment, in case it is taken back.
        guard TerminalManager.shared.sessionContexts.contains(context) else { return question.answer(false) }
        if let answer = remembered[context.id]?[question.kind] { return question.answer(answer) }
        guard asking.insert(context.id).inserted else { return question.answer(false) }
        Task {
            let answer = await Indicator.confirm(question, in: context)
            question.answer(answer.allows)
            asking.remove(context.id)
            guard answer.isRemembered else { return }
            let open = Set(TerminalManager.shared.sessionContexts.map(\.id))
            remembered = remembered.filter { open.contains($0.key) }
            remembered[context.id, default: [:]][question.kind] = answer.allows
        }
    }
}

struct TerminalClipboardAnswer {
    var allows: Bool
    /// For the program's next questions too, until the terminal is closed.
    var isRemembered = false
}

extension TerminalClipboardQuestion {
    /// Pasting is the person's own doing; the others are a program's.
    var isPaste: Bool { kind == .paste }

    func title(in context: TerminalContext) -> String {
        let host = context.remoteType == .local
            ? String(localized: "this Mac")
            : context.hostName(shownBy: AppSettings.serverRedaction.value) ?? String(localized: "the server")
        return switch kind {
        case .paste: String(localized: "Paste text that could run commands?")
        case .read: String(localized: "Let a program on \(host) read the clipboard?")
        case .write: String(localized: "Let a program on \(host) replace the clipboard?")
        }
    }

    func message(in context: TerminalContext) -> String {
        let terminal = context.tabTitle(number: nil)
        return switch kind {
        case .paste: String(localized: "A shell may run a line as soon as it is pasted.")
        case .read: String(localized: "It runs in “\(terminal)” and would get this text:")
        case .write: String(localized: "It runs in “\(terminal)” and would put this text there:")
        }
    }

    var allowTitle: String {
        isPaste ? String(localized: "Paste") : String(localized: "Allow")
    }

    var refuseTitle: String {
        isPaste ? String(localized: "Cancel") : String(localized: "Don't Allow")
    }

    /// The start of the text, on a few lines.
    var excerpt: String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let shown = lines.prefix(6).map { line in
            String(line.prefix(120).filter { !$0.isASCII || $0 >= " " }) + (line.count > 120 ? "…" : "")
        }
        return (shown + (lines.count > 6 ? ["…"] : [])).joined(separator: "\n")
    }
}
