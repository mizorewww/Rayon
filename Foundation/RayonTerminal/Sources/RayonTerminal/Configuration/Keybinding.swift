import Foundation
import GhosttyTerminal

extension TerminalKey {
    /// Canonical snake_case key name used in Ghostty `keybind` triggers,
    /// derived directly from `GhosttyTerminal.TerminalKey`.
    var ghosttyConfigName: String {
        Self.configNames[self] ?? String(describing: self).lowercased()
    }

    /// Resolves any Ghostty snake_case key or W3C `KeyboardEvent.code` name
    /// (such as `"ArrowUp"`, `"KeyK"`, `"Digit4"`, `"NumpadAdd"`) to Ghostty's
    /// canonical key name in $O(1)$ without per-step regular expressions.
    static func canonicalConfigName(for raw: String) -> String? {
        canonicalByAlias[raw.lowercased()]
    }

    /// True for keys that represent physical functional/navigation/keypad/F-keys
    /// rather than layout-translated character keys.
    var isNonCharacterShortcutKey: Bool {
        switch self {
        case .enter, .tab, .space, .backspace, .delete, .escape,
             .home, .end, .help, .insert, .pageUp, .pageDown,
             .arrowUp, .arrowDown, .arrowLeft, .arrowRight,
             .numLock, .numpad0, .numpad1, .numpad2, .numpad3, .numpad4,
             .numpad5, .numpad6, .numpad7, .numpad8, .numpad9,
             .numpadAdd, .numpadBackspace, .numpadClear, .numpadClearEntry,
             .numpadComma, .numpadDecimal, .numpadDivide, .numpadEnter,
             .numpadEqual, .numpadMemoryAdd, .numpadMemoryClear, .numpadMemoryRecall,
             .numpadMemoryStore, .numpadMemorySubtract, .numpadMultiply,
             .numpadParenLeft, .numpadParenRight, .numpadSubtract, .numpadSeparator,
             .numpadUp, .numpadDown, .numpadRight, .numpadLeft, .numpadBegin,
             .numpadHome, .numpadEnd, .numpadInsert, .numpadDelete, .numpadPageUp, .numpadPageDown,
             .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12,
             .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20, .f21, .f22, .f23, .f24, .f25,
             .printScreen, .scrollLock, .pause, .contextMenu, .convert, .kanaMode, .nonConvert:
            true
        default:
            false
        }
    }

    private static let configNames: [TerminalKey: String] = {
        var map: [TerminalKey: String] = [:]
        map.reserveCapacity(allCases.count)
        for key in allCases {
            map[key] = computeConfigName(for: key)
        }
        return map
    }()

    private static let canonicalByAlias: [String: String] = {
        var aliases: [String: String] = ["unidentified": "unidentified"]
        aliases.reserveCapacity(allCases.count * 3)
        for key in allCases {
            let canonical = computeConfigName(for: key)
            let caseName = String(describing: key).lowercased()
            aliases[canonical] = canonical
            aliases[caseName] = canonical
            if caseName.count == 1 {
                aliases["key\(caseName)"] = canonical
            }
        }
        return aliases
    }()

    private static func computeConfigName(for key: TerminalKey) -> String {
        let raw = String(describing: key)
        if raw.count == 1 { return "key_\(raw)" }
        if raw.hasPrefix("f"), raw.dropFirst().allSatisfy(\.isNumber) { return raw }
        var out = ""
        out.reserveCapacity(raw.count + 4)
        var previousWasLetter = false
        for scalar in raw.unicodeScalars {
            if CharacterSet.uppercaseLetters.contains(scalar) {
                if !out.isEmpty { out.append("_") }
                out.append(String(scalar).lowercased())
                previousWasLetter = true
            } else if CharacterSet.decimalDigits.contains(scalar) {
                if previousWasLetter { out.append("_") }
                out.append(Character(scalar))
                previousWasLetter = false
            } else {
                out.append(Character(scalar))
                previousWasLetter = CharacterSet.letters.contains(scalar)
            }
        }
        return out
    }
}

struct KeybindingCatalog: Decodable, Sendable {
    /// In Ghostty's order from `GhosttyTerminal.TerminalKey`, which the key pickers group by.
    let keys: [String]
    let actions: [KeybindingAction]
    let keySet: Set<String>
    let actionsByName: [String: KeybindingAction]

    private enum CodingKeys: String, CodingKey { case actions }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let derivedKeys = ["unidentified"] + TerminalKey.allCases.map(\.ghosttyConfigName)
        keys = derivedKeys
        actions = try container.decode([KeybindingAction].self, forKey: .actions)
        keySet = Set(derivedKeys)
        actionsByName = Dictionary(actions.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    static let shared = try! JSONDecoder().decode(Self.self, from: Data(contentsOf:
        Bundle.module.url(forResource: "keybindings", withExtension: "json")!))
}
struct KeybindingAction: Decodable, Identifiable, Sendable {
    var id: String { name }
    let name: String
    let description: String?
    let type: String
    let options: [String]?
    let allowEmpty: Bool?
    let min: Double?
}
struct Keybinding: Equatable, Sendable {
    var prefixes: [String] = []
    var steps: [String] = ["super+k"]
    var action = "ignore"
    var argument: String? = nil
    var errors: [String] = []
    var trigger: String { prefixes.map { $0 + ":" }.joined() + steps.joined(separator: ">") }
    var rendered: String { trigger + "=" + action + (argument.map { ":" + $0 } ?? "") }
    var canonical: String { steps.map(Self.canonicalStep).joined(separator: ">") }

    init() {}
    init(_ text: String) {
        guard let eq = text.firstIndex(of: "=") else { errors = [String(localized: "Missing '=' between trigger and action", bundle: .module)]; return }
        var trigger = String(text[..<eq]).filter { !$0.isWhitespace }
        while let colon = trigger.firstIndex(of: ":"), ["all", "global", "unconsumed", "performable"].contains(String(trigger[..<colon])) {
            prefixes.append(String(trigger[..<colon])); trigger = String(trigger[trigger.index(after: colon)...])
        }
        steps = trigger.components(separatedBy: ">")
        let tail = text[text.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if let colon = tail.firstIndex(of: ":") {
            action = String(tail[..<colon]); argument = String(tail[tail.index(after: colon)...])
        } else { action = tail }
        if steps.count > 1 && prefixes.contains(where: { $0 == "all" || $0 == "global" }) { errors.append(String(localized: "Global/all bindings cannot be sequences", bundle: .module)) }
        for step in steps {
            let (mods, key) = Self.splitStep(step)
            if mods.count > 4 || mods.contains(where: { !["super", "ctrl", "shift", "alt"].contains($0) }) { errors.append(String(localized: "Invalid modifiers in \(step)", bundle: .module)) }
            if key.isEmpty || !(key.unicodeScalars.count == 1 || key.hasPrefix("physical:") || KeybindingCatalog.shared.keySet.contains(key)) { errors.append(String(localized: "Invalid key: \(key)", bundle: .module)) }
        }
        guard let definition = KeybindingCatalog.shared.actionsByName[action] else {
            errors.append(String(localized: "Unknown action: \(action)", bundle: .module)); return
        }
        let arg = argument ?? ""
        switch definition.type {
        case "none": if !arg.isEmpty { errors.append(String(localized: "This action takes no argument", bundle: .module)) }
        case "free", "text": if argument == nil && definition.allowEmpty != true { errors.append(String(localized: "An argument is required", bundle: .module)) }
        case "enum": if !(argument == nil && definition.allowEmpty == true) && !(definition.options ?? []).contains(arg) { errors.append(String(localized: "Choose a valid action argument", bundle: .module)) }
        case "number", "integer", "unsignedInteger":
            guard let n = Double(arg), n.isFinite else { errors.append(String(localized: "A numeric argument is required", bundle: .module)); return }
            if definition.type != "number" && n.rounded() != n { errors.append(String(localized: "An integer is required", bundle: .module)) }
            if definition.type == "unsignedInteger" && n < (definition.min ?? 0) { errors.append(String(localized: "Argument is below its minimum", bundle: .module)) }
        case "resize":
            let parts = arg.components(separatedBy: ",")
            if parts.count != 2 || !["up", "down", "left", "right"].contains(parts[0]) || Int(parts.last ?? "").map({ $0 >= 0 }) != true { errors.append(String(localized: "Use direction,offset (for example right,10)", bundle: .module)) }
        default: break
        }
    }

    private static let modifierAliases = [
        "cmd": "super", "command": "super", "control": "ctrl", "opt": "alt", "option": "alt",
    ]

    static func splitStep(_ step: String) -> ([String], String) {
        var mods: [String] = []
        var key = step
        if step == "+" { return ([], "+") }
        if step.hasSuffix("++") {
            key = "+"
            mods = String(step.dropLast(2)).components(separatedBy: "+")
        } else if let plus = step.lastIndex(of: "+") {
            mods = String(step[..<plus]).components(separatedBy: "+")
            key = String(step[step.index(after: plus)...])
        }
        mods = mods.filter { !$0.isEmpty }.map { modifierAliases[$0.lowercased()] ?? $0.lowercased() }
        let lowered = key.lowercased()
        if lowered.hasPrefix("physical:") {
            let rest = String(lowered.dropFirst("physical:".count))
            return (mods, "physical:" + (TerminalKey.canonicalConfigName(for: rest) ?? rest))
        }
        if key.unicodeScalars.count > 1, let canonical = TerminalKey.canonicalConfigName(for: lowered) {
            return (mods, canonical)
        }
        return (mods, lowered)
    }

    static func canonicalStep(_ text: String) -> String {
        let (mods, key) = splitStep(text)
        // "equal" and "=" are one key; the keypad's are keys of their own.
        let name = key.hasPrefix("numpad_") ? key : KeyCombination.key(named: key) ?? key
        return (mods.sorted() + [name]).joined(separator: "+")
    }
}
