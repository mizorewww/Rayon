import GhosttyTerminal

/// What a program in a terminal may do on this device. The raw values are
/// Ghostty's own.
public enum TerminalAccess: String, Codable, CaseIterable, Sendable {
    case allow
    case ask
    case deny

    public var title: String {
        switch self {
        case .allow: String(localized: "Allow", bundle: .module)
        case .ask: String(localized: "Ask", bundle: .module)
        case .deny: String(localized: "Never", bundle: .module)
        }
    }
}

/// Something a terminal wants done with the clipboard, waiting for the
/// person's answer. Refused when it goes away unanswered.
@MainActor
public final class TerminalClipboardQuestion {
    public enum Kind: Sendable {
        /// The person pastes text that could run commands.
        case paste
        /// A program asks what is on the clipboard.
        case read
        /// A program wants to replace what is on the clipboard.
        case write
    }

    public let kind: Kind
    /// The text that would be pasted, read or written.
    public let text: String
    private let respond: (Bool) -> Void

    init(_ request: TerminalClipboardConfirmationRequest) {
        respond = { request.respond(allow: $0) }
        text = request.contents
        kind = switch request.kind {
        case .paste: .paste
        case .osc52Read: .read
        case .osc52Write: .write
        }
    }

    /// Pasting `text` from somewhere other than the clipboard.
    init(pasting text: String, respond: @escaping (Bool) -> Void) {
        kind = .paste
        self.text = text
        self.respond = respond
    }

    public func answer(_ allow: Bool) {
        respond(allow)
    }
}
