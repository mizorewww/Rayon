import SwiftUI
import XCTest
@testable import RayonTerminal

final class ShortcutTests: XCTestCase {
    /// Ghostty's names for one key are one key here, whatever the order of
    /// the modifiers and whichever way they are written.
    func testAKeyHasOneName() {
        for step in ["super+shift+equal", "shift+cmd+=", "command+shift+physical:equal", "SHIFT+super+Equal"] {
            XCTAssertEqual(KeyCombination(rawValue: step)?.rawValue, "shift+super+=", step)
        }
        XCTAssertEqual(KeyCombination(rawValue: "super+physical:four"), "super+4")
        XCTAssertEqual(KeyCombination(rawValue: "super+digit_4"), "super+4")
        XCTAssertEqual(KeyCombination(rawValue: "super+numpad_4"), "super+4")
        XCTAssertEqual(KeyCombination(rawValue: "super+key_k"), "super+k")
        XCTAssertEqual(KeyCombination(rawValue: "super++"), "super+plus")
        XCTAssertNil(KeyCombination(rawValue: ""))
        XCTAssertNil(KeyCombination(rawValue: "super+"))
        XCTAssertNil(KeyCombination(rawValue: "super+print_screen"))
        XCTAssertNil(KeyCombination(rawValue: "hyper+k"))
    }

    func testKeysBecomeAMenuItems() {
        XCTAssertEqual(("shift+super+d" as KeyCombination).keyboardShortcut, KeyboardShortcut("d", modifiers: [.command, .shift]))
        XCTAssertEqual(("super++" as KeyCombination).keyboardShortcut, KeyboardShortcut("+", modifiers: .command))
        XCTAssertEqual(("super+arrow_up" as KeyCombination).keyboardShortcut, KeyboardShortcut(.upArrow, modifiers: .command))
        XCTAssertEqual(("super+backspace" as KeyCombination).keyboardShortcut, KeyboardShortcut(.delete, modifiers: .command))
        XCTAssertEqual(("f5" as KeyCombination).keyboardShortcut, KeyboardShortcut(KeyEquivalent("\u{F708}"), modifiers: []))
        XCTAssertEqual(("super+ctrl+s" as KeyCombination).text, "⌃⌘S")
    }

    /// Only keys that never type a character can be an app command's.
    func testKeysThatType() {
        for typing in ["d", "shift+d", "alt+d", "space", "arrow_up"] as [KeyCombination] {
            XCTAssertTrue(typing.typesText, typing.text)
        }
        for held in ["super+d", "ctrl+d", "alt+super+d", "f5", "shift+f5"] as [KeyCombination] {
            XCTAssertFalse(held.typesText, held.text)
        }
    }

    func testKeysAreStoredAsGhosttyWritesThem() throws {
        let keys: [KeyCombination] = ["super+shift+d", "f5"]
        let data = try JSONEncoder().encode(keys)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"["shift+super+d","f5"]"#)
        XCTAssertEqual(try JSONDecoder().decode([KeyCombination].self, from: data), keys)
        XCTAssertThrowsError(try JSONDecoder().decode([KeyCombination].self, from: Data(#"["super+nothing"]"#.utf8)))
    }

    func testFindingShortcutsByNameAndByKeys() {
        func found(_ query: String, _ name: String, _ keys: KeyCombination?) -> Bool {
            ShortcutQuery(query).matches(name, keys: keys)
        }
        for query in ["⌘D", "⌘d", "cmd+d", "command+D", "cmd d", "split", "SPLIT right", "right ⌘", "cmd", ""] {
            XCTAssertTrue(found(query, "Split Right", "super+d"), query)
        }
        for query in ["⇧⌘D", "⌘⇧D", "shift+cmd+d", "cmd shift d", "⌘D"] {
            XCTAssertTrue(found(query, "Split Down", "super+shift+d"), query)
        }
        for query in ["⇧⌘D", "⌘K", "cmd+k", "ctrl", "⌥", "split cmd shift"] {
            XCTAssertFalse(found(query, "Split Right", "super+d"), query)
        }
        XCTAssertTrue(found("cmd+up", "Enclosing Folder", "super+arrow_up"))
        XCTAssertTrue(found("⌘+", "Larger Text", "super++"))
        XCTAssertTrue(found("cmd++", "Larger Text", "super++"))
        XCTAssertFalse(found("⌘+", "Smaller Text", "super+-"))
        XCTAssertTrue(found("reinitialiser", "Réinitialiser la taille du texte", nil))
        XCTAssertTrue(found("f5", "Reload", "f5"))
        XCTAssertFalse(found("cmd", "Rename", nil))
        XCTAssertTrue(found("rename", "Rename", nil))
        XCTAssertTrue(ShortcutQuery("  ").isEmpty)
        // A modifier's name can be a word of the name, too.
        XCTAssertTrue(found("option", "Use Option as Alt", nil))
    }

    /// Ghostty's own shortcuts share no keys, and one set later on the keys
    /// of another says so on both.
    @MainActor func testTerminalShortcutsOnTheSameKeys() throws {
        let settings = TerminalSettings(fileURL: .temporaryDirectory.appending(path: "RayonShortcuts-\(UUID()).json"))
        XCTAssertEqual(settings.parsedShortcuts.filter { !$0.usedBy.isEmpty }.map(\.raw), [])
        XCTAssertTrue(settings.parsedShortcuts.allSatisfy(\.isDefault))

        settings.setShortcuts(TerminalSettings.defaultShortcuts + ["super+physical:equal=scroll_to_top"])
        let bigger = try XCTUnwrap(settings.parsedShortcuts.first { $0.raw == "super+equal=increase_font_size:1" })
        XCTAssertEqual(bigger.usedBy, ["Scroll to Top"])
        XCTAssertEqual(settings.parsedShortcuts.last?.usedBy, ["Make Text Bigger (1 pt)"])
        XCTAssertEqual(settings.parsedShortcuts.last?.isDefault, false)
        #if os(macOS)
            XCTAssertEqual(settings.shortcuts(using: "super+=", includingDefaults: true), ["Make Text Bigger (1 pt)", "Scroll to Top"])
            XCTAssertEqual(settings.shortcuts(using: "super+=", includingDefaults: false), ["Scroll to Top"])
            XCTAssertTrue(settings.hasOwnShortcuts)
            XCTAssertTrue(settings.hasShortcuts(for: ShortcutQuery("⌘K")))
            XCTAssertTrue(settings.hasShortcuts(for: ShortcutQuery("option as alt")))
            XCTAssertFalse(settings.hasShortcuts(for: ShortcutQuery("⌘T")))
        #endif
        // Back to the same shortcuts, in whatever order, is back to the default.
        settings.setShortcuts(TerminalSettings.defaultShortcuts.reversed())
        XCTAssertFalse(settings.isSet("keybind"))
    }
}
