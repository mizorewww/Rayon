import SwiftUI
#if os(macOS)
    import AppKit
#endif

/// Keys pressed together, such as ⇧⌘D, kept as Ghostty writes a step of a
/// shortcut (`shift+super+d`). Ghostty has several names for one key
/// (`equal`, `physical:equal`, `=`); here it has one, so the keys of an app
/// command and of a terminal shortcut can be compared.
public struct KeyCombination: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String

    /// Nil for a key that no menu item can have.
    public init?(rawValue: String) {
        let (modifiers, name) = Keybinding.splitStep(rawValue)
        guard let key = Self.key(named: name), modifiers.allSatisfy({ Self.modifiers[$0] != nil }) else { return nil }
        self.rawValue = (Set(modifiers).sorted() + [key]).joined(separator: "+")
    }

    /// ⇧⌘D, as menus draw it.
    public var text: String {
        KeybindingNames.step(rawValue)
    }

    /// Whether pressing it only types, as D and ⌥D do: a menu item with it
    /// would take the character from every text field and terminal.
    var typesText: Bool {
        let (modifiers, key) = Keybinding.splitStep(rawValue)
        return !modifiers.contains("super") && !modifiers.contains("ctrl") && Self.functionKey(key) == nil
    }

    public var keyboardShortcut: KeyboardShortcut {
        let (names, key) = Keybinding.splitStep(rawValue)
        let modifiers = names.compactMap { Self.modifiers[$0] }.reduce(into: EventModifiers()) { $0.formUnion($1) }
        return KeyboardShortcut(Self.namedKeys[key] ?? Self.functionKey(key) ?? KeyEquivalent(Character(key)), modifiers: modifiers)
    }

    // MARK: Keys

    private static let modifiers: [String: EventModifiers] = ["super": .command, "shift": .shift, "alt": .option, "ctrl": .control]

    private static let namedKeys: [String: KeyEquivalent] = [
        "arrow_up": .upArrow, "arrow_down": .downArrow, "arrow_left": .leftArrow, "arrow_right": .rightArrow,
        "home": .home, "end": .end, "page_up": .pageUp, "page_down": .pageDown,
        "enter": .return, "tab": .tab, "space": .space, "backspace": .delete, "delete": .deleteForward, "escape": .escape,
    ]

    /// Ghostty's names for keys that type a character, the keypad's included:
    /// a menu item answers to either key.
    private static let characters: [String: String] = [
        "equal": "=", "minus": "-", "plus": "+", "comma": ",", "period": ".", "slash": "/", "backslash": "\\",
        "semicolon": ";", "quote": "'", "backquote": "`", "bracket_left": "[", "bracket_right": "]",
        "add": "+", "subtract": "-", "multiply": "*", "divide": "/", "decimal": ".",
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4",
        "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
    ]

    /// F1 to F20 are the characters AppKit gives them from U+F704.
    private static func functionKey(_ name: String) -> KeyEquivalent? {
        guard name.hasPrefix("f"), let number = Int(name.dropFirst()), (1 ... 20).contains(number),
              let scalar = Unicode.Scalar(0xF703 + number)
        else { return nil }
        return KeyEquivalent(Character(scalar))
    }

    /// The one name a key has here.
    static func key(named name: String) -> String? {
        var name = name.lowercased()
        for prefix in ["physical:", "numpad_", "key_", "digit_"] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
        }
        if let character = characters[name] { return character }
        if name.count == 1 || namedKeys[name] != nil || functionKey(name) != nil { return name }
        return nil
    }
}

/// For the ones written in code; the tests read every one.
extension KeyCombination: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self.init(rawValue: value)!
    }
}

#if os(macOS)
    public extension KeyCombination {
        /// The keys of a key press; nil for a modifier on its own.
        init?(_ event: NSEvent) {
            guard let key = PlatformKeyTranslation.key(for: event) else { return nil }
            self.init(rawValue: (PlatformKeyTranslation.modifiers(event.modifierFlags) + [key]).joined(separator: "+"))
        }
    }
#endif

/// What is typed to find a shortcut: words of its name, its keys (⌘D, cmd+d,
/// cmd shift d), or both.
public struct ShortcutQuery: Sendable {
    /// A word, or keys: held modifiers and perhaps the key pressed with them.
    private struct Term {
        var text: String
        var modifiers: Set<String> = []
        var key: String?
    }

    private let terms: [Term]

    /// What people call keys that Ghostty names otherwise.
    private static let aliases = [
        "up": "arrow_up", "down": "arrow_down", "left": "arrow_left", "right": "arrow_right",
        "return": "enter", "esc": "escape",
    ]

    private static let modifierNames = Set(KeybindingNames.modifiers.map(\.id))

    public init(_ text: String) {
        var terms: [Term] = []
        // Modifiers typed on their own join the key after them.
        var held: Term?
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            var spelled = word.lowercased()
            for modifier in KeybindingNames.modifiers {
                spelled = spelled.replacingOccurrences(of: modifier.symbol, with: modifier.id + "+")
            }
            var (modifiers, key) = Keybinding.splitStep(spelled)
            // "cmd" alone is a modifier, not a key: read it as one is written before a key.
            if key.count > 1, let named = Keybinding.splitStep(key + "+k").0.first, Self.modifierNames.contains(named) {
                modifiers.append(named)
                key = ""
            }
            guard modifiers.allSatisfy(Self.modifierNames.contains) else {
                terms.append(Term(text: word))
                continue
            }
            let all = (held?.modifiers ?? []).union(modifiers)
            let typed = held.map { $0.text + " " + word } ?? word
            if key.isEmpty {
                held = Term(text: typed, modifiers: all)
            } else if !all.isEmpty, let name = KeyCombination.key(named: Self.aliases[key] ?? key) {
                terms.append(Term(text: typed, modifiers: all, key: name))
                held = nil
            } else {
                if let held { terms.append(held) }
                held = nil
                terms.append(Term(text: word))
            }
        }
        self.terms = terms + (held.map { [$0] } ?? [])
    }

    public var isEmpty: Bool {
        terms.isEmpty
    }

    /// Whether every word typed is in `text`, or names keys of `steps`: ⌘D
    /// finds ⇧⌘D too.
    func matches(_ text: String, steps: [String]) -> Bool {
        terms.allSatisfy { term in
            if text.localizedCaseInsensitiveContains(term.text) { return true }
            guard !term.modifiers.isEmpty else { return false }
            return steps.contains { step in
                let (modifiers, key) = Keybinding.splitStep(step)
                return term.modifiers.isSubset(of: modifiers) && (term.key == nil || term.key == KeyCombination.key(named: key))
            }
        }
    }

    /// Whether a command answers to it by its name or its keys.
    public func matches(_ name: String, keys: KeyCombination?) -> Bool {
        matches([name, keys?.text].compactMap(\.self).joined(separator: " "), steps: keys.map { [$0.rawValue] } ?? [])
    }
}
