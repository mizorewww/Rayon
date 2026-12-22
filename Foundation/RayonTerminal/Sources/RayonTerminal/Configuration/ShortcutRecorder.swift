import GhosttyTerminal
import SwiftUI
#if os(macOS)
    import AppKit
#else
    import GameController
    import UIKit
#endif

/// A shortcut's keys as caps, "Record" without any; while recording, a prompt
/// for the next key combination. Click it to record: the combination is saved
/// at once, Esc cancels, and Delete clears when `clear` is given (otherwise
/// Delete is recorded like any other key).
struct ShortcutRecorder: View {
    let steps: [String]
    @Binding var isRecording: Bool
    /// Keys it does not take sound the alert and leave it waiting.
    var accepts: (String) -> Bool = { _ in true }
    let record: (String) -> Void
    var clear: (() -> Void)?

    /// Whether a key press can be recorded here: always on the Mac, on iOS
    /// only with a hardware keyboard.
    @MainActor static var canRecord: Bool {
        #if os(macOS)
            true
        #else
            GCKeyboard.coalesced != nil
        #endif
    }

    var body: some View {
        Button {
            isRecording.toggle()
        } label: {
            if isRecording {
                Text("Type Shortcut", bundle: .module)
                    .font(.callout)
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.tint))
            } else {
                ShortcutCaps(steps: steps)
            }
        }
        .buttonStyle(.plain)
        .help(hint)
        .background {
            if isRecording {
                KeyRecorder(
                    active: true,
                    accepts: accepts,
                    record: { step in
                        isRecording = false
                        record(step)
                    },
                    cancel: { isRecording = false },
                    clear: clear.map { clear in { isRecording = false; clear() } }
                )
            }
        }
        .onDisappear { isRecording = false }
    }

    private var hint: Text {
        if !isRecording { return Text("Click to record a new shortcut", bundle: .module) }
        if clear == nil { return Text("Press the new keys; Esc cancels", bundle: .module) }
        return Text("Press the new keys; Esc cancels, Delete removes the shortcut", bundle: .module)
    }
}

/// A shortcut's keys as caps, with "then" between the steps of a sequence;
/// when it has none, what a click does: "Record" or, where keys are picked
/// in the advanced editor, "Choose…".
struct ShortcutCaps: View {
    let steps: [String]
    var records = true

    var body: some View {
        HStack(spacing: 4) {
            if steps.isEmpty {
                (records ? Text("Record", bundle: .module) : Text("Choose…", bundle: .module))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary))
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { offset, step in
                if offset > 0 { Text(KeybindingNames.then).font(.caption).foregroundStyle(.secondary) }
                KeyCaps(text: KeybindingNames.step(step))
            }
        }
    }
}

/// What a recorder does with a key press: plain Esc cancels, plain Delete
/// clears when the recorder can, anything else is the new step.
enum RecordedPress: Equatable {
    case step(String)
    case cancel
    case clear
    /// A modifier on its own, or a key Ghostty has no name for: keep waiting.
    case ignore

    init(mods: [String], key: String?, canClear: Bool) {
        guard let key, !key.isEmpty else { self = .ignore; return }
        if mods.isEmpty, key == "escape" { self = .cancel; return }
        if mods.isEmpty, canClear, key == "backspace" || key == "delete" { self = .clear; return }
        self = .step((mods.sorted() + [key]).joined(separator: "+"))
    }
}

/// Translates platform hardware keycodes (macOS virtual keycodes & USB HID usages)
/// into `GhosttyTerminal.TerminalKey` cases, supporting all Ghostty function keys
/// (F1–F24), numeric keypad keys, navigation keys, and ISO/JIS international keys.
enum PlatformKeyTranslation {
    static let appKitKeys: [UInt16: TerminalKey] = [
        0x00: .a, 0x01: .s, 0x02: .d, 0x03: .f, 0x04: .h, 0x05: .g, 0x06: .z, 0x07: .x,
        0x08: .c, 0x09: .v, 0x0A: .intlBackslash, 0x0B: .b, 0x0C: .q, 0x0D: .w, 0x0E: .e, 0x0F: .r,
        0x10: .y, 0x11: .t, 0x12: .digit1, 0x13: .digit2, 0x14: .digit3, 0x15: .digit4,
        0x16: .digit6, 0x17: .digit5, 0x18: .equal, 0x19: .digit9, 0x1A: .digit7, 0x1B: .minus,
        0x1C: .digit8, 0x1D: .digit0, 0x1E: .bracketRight, 0x1F: .o, 0x20: .u, 0x21: .bracketLeft,
        0x22: .i, 0x23: .p, 0x24: .enter, 0x25: .l, 0x26: .j, 0x27: .quote, 0x28: .k,
        0x29: .semicolon, 0x2A: .backslash, 0x2B: .comma, 0x2C: .slash, 0x2D: .n, 0x2E: .m,
        0x2F: .period, 0x30: .tab, 0x31: .space, 0x32: .backquote, 0x33: .backspace, 0x35: .escape,
        0x40: .f17, 0x41: .numpadDecimal, 0x43: .numpadMultiply, 0x45: .numpadAdd, 0x47: .numLock,
        0x4B: .numpadDivide, 0x4C: .numpadEnter, 0x4E: .numpadSubtract, 0x4F: .f18, 0x50: .f19,
        0x51: .numpadEqual, 0x52: .numpad0, 0x53: .numpad1, 0x54: .numpad2, 0x55: .numpad3,
        0x56: .numpad4, 0x57: .numpad5, 0x58: .numpad6, 0x59: .numpad7, 0x5A: .f20,
        0x5B: .numpad8, 0x5C: .numpad9, 0x5D: .intlYen, 0x5E: .intlRo, 0x5F: .numpadComma,
        0x60: .f5, 0x61: .f6, 0x62: .f7, 0x63: .f3, 0x64: .f8, 0x65: .f9, 0x67: .f11,
        0x68: .kanaMode, 0x69: .f13, 0x6A: .f16, 0x6B: .f14, 0x6D: .f10, 0x6E: .contextMenu,
        0x6F: .f12, 0x71: .f15, 0x72: .insert, 0x73: .home, 0x74: .pageUp, 0x75: .delete,
        0x76: .f4, 0x77: .end, 0x78: .f2, 0x79: .pageDown, 0x7A: .f1,
        0x7B: .arrowLeft, 0x7C: .arrowRight, 0x7D: .arrowDown, 0x7E: .arrowUp,
    ]

    static let hidKeys: [UInt16: TerminalKey] = {
        var map: [UInt16: TerminalKey] = [
            0x28: .enter, 0x29: .escape, 0x2A: .backspace, 0x2B: .tab, 0x2C: .space,
            0x2D: .minus, 0x2E: .equal, 0x2F: .bracketLeft, 0x30: .bracketRight, 0x31: .backslash,
            0x33: .semicolon, 0x34: .quote, 0x35: .backquote, 0x36: .comma, 0x37: .period, 0x38: .slash,
            0x46: .printScreen, 0x47: .scrollLock, 0x48: .pause, 0x49: .insert, 0x4A: .home,
            0x4B: .pageUp, 0x4C: .delete, 0x4D: .end, 0x4E: .pageDown,
            0x4F: .arrowRight, 0x50: .arrowLeft, 0x51: .arrowDown, 0x52: .arrowUp,
            0x53: .numLock, 0x54: .numpadDivide, 0x55: .numpadMultiply, 0x56: .numpadSubtract,
            0x57: .numpadAdd, 0x58: .numpadEnter, 0x63: .numpadDecimal, 0x64: .intlBackslash,
            0x65: .contextMenu, 0x67: .numpadEqual, 0x75: .help, 0x85: .numpadComma,
            0x87: .intlRo, 0x88: .kanaMode, 0x89: .intlYen,
        ]
        let letters: [TerminalKey] = [
            .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m,
            .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z,
        ]
        for (i, key) in letters.enumerated() { map[0x04 + UInt16(i)] = key }
        let digits: [TerminalKey] = [.digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9, .digit0]
        for (i, key) in digits.enumerated() { map[0x1E + UInt16(i)] = key }
        let f1To12: [TerminalKey] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]
        for (i, key) in f1To12.enumerated() { map[0x3A + UInt16(i)] = key }
        let numpadDigits: [TerminalKey] = [.numpad1, .numpad2, .numpad3, .numpad4, .numpad5, .numpad6, .numpad7, .numpad8, .numpad9, .numpad0]
        for (i, key) in numpadDigits.enumerated() { map[0x59 + UInt16(i)] = key }
        let f13To24: [TerminalKey] = [.f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20, .f21, .f22, .f23, .f24]
        for (i, key) in f13To24.enumerated() { map[0x68 + UInt16(i)] = key }
        return map
    }()

    /// Resolves a key press to Ghostty's canonical trigger key string, preferring
    /// `TerminalKey.ghosttyConfigName` for functional/keypad/F-keys and the layout's
    /// unshifted printable scalar for character keys.
    static func ghosttyKeyString(terminalKey: TerminalKey?, unshiftedText: String?) -> String? {
        if let terminalKey, terminalKey.isNonCharacterShortcutKey {
            return terminalKey.ghosttyConfigName
        }
        if let unshiftedText {
            let lowered = unshiftedText.lowercased()
            if lowered.unicodeScalars.count == 1,
               let scalar = lowered.unicodeScalars.first,
               scalar.value > 0x20, scalar.value != 0x7F,
               !(0xF700 ... 0xF8FF).contains(scalar.value)
            {
                // As a character it would end the keys in `keys=action`.
                return lowered == "=" ? "equal" : lowered
            }
        }
        if let terminalKey {
            if let unshifted = terminalKey.usLayoutCharacters?.unshifted {
                return String(unshifted).lowercased()
            }
            return terminalKey.ghosttyConfigName
        }
        return nil
    }
}

#if os(macOS)
    /// Captures the next key press with its modifiers while `active`. Uses a
    /// first-responder view so clicking elsewhere cancels recording cleanly,
    /// plus a scoped local event monitor only while `active` so menu-bar and
    /// sheet key equivalents (`⌘,`, `⌘W`, `Esc`) are captured before dispatch.
    private struct KeyRecorder: NSViewRepresentable {
        let active: Bool
        let accepts: (String) -> Bool
        let record: (String) -> Void
        let cancel: () -> Void
        let clear: (() -> Void)?

        final class RecorderView: NSView {
            var monitor: Any?
            var handle: ((RecordedPress) -> Void)?
            var cancelled: (() -> Void)?
            var canClear = false
            var accepts: (String) -> Bool = { _ in true }
            var armed = false

            override var acceptsFirstResponder: Bool { true }

            deinit { stopMonitoring() }

            func stopMonitoring() {
                if let monitor {
                    NSEvent.removeMonitor(monitor)
                    self.monitor = nil
                }
            }

            override func resignFirstResponder() -> Bool {
                let resigned = super.resignFirstResponder()
                if resigned, armed {
                    armed = false
                    stopMonitoring()
                    DispatchQueue.main.async { [weak self] in self?.cancelled?() }
                }
                return resigned
            }
        }

        func makeNSView(context _: Context) -> RecorderView { RecorderView() }

        func updateNSView(_ view: RecorderView, context _: Context) {
            view.canClear = clear != nil
            view.accepts = accepts
            view.cancelled = cancel
            view.handle = { press in
                switch press {
                case let .step(step): record(step)
                case .cancel: cancel()
                case .clear: clear?()
                case .ignore: break
                }
            }
            view.armed = active
            if active {
                if view.window?.firstResponder !== view {
                    DispatchQueue.main.async { [weak view] in
                        guard let view, view.armed else { return }
                        view.window?.makeFirstResponder(view)
                    }
                }
                if view.monitor == nil {
                    view.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
                        guard let view, view.armed else { return event }
                        let press = RecordedPress(
                            mods: PlatformKeyTranslation.modifiers(event.modifierFlags),
                            key: PlatformKeyTranslation.key(for: event),
                            canClear: view.canClear
                        )
                        if case .ignore = press { return nil }
                        if case let .step(step) = press, !view.accepts(step) {
                            NSSound.beep()
                            return nil
                        }
                        view.armed = false
                        view.stopMonitoring()
                        view.handle?(press)
                        return nil
                    }
                }
            } else {
                view.stopMonitoring()
                if view.window?.firstResponder === view {
                    view.window?.makeFirstResponder(nil)
                }
            }
        }
    }

    extension PlatformKeyTranslation {
        /// Ghostty's names of the modifiers held.
        static func modifiers(_ flags: NSEvent.ModifierFlags) -> [String] {
            var mods: [String] = []
            if flags.contains(.control) { mods.append("ctrl") }
            if flags.contains(.option) { mods.append("alt") }
            if flags.contains(.shift) { mods.append("shift") }
            if flags.contains(.command) { mods.append("super") }
            return mods
        }

        static func key(for event: NSEvent) -> String? {
            var text = event.characters(byApplyingModifiers: [])
            // A Cyrillic or Greek layout types Latin letters with ⌘, and
            // those are what a menu compares.
            if text?.allSatisfy(\.isASCII) == false { text = event.characters(byApplyingModifiers: .command) }
            return ghosttyKeyString(terminalKey: appKitKeys[event.keyCode], unshiftedText: text)
        }
    }
#else
    /// Captures the next key press, with its modifiers, while `active`, from
    /// a hardware keyboard.
    private struct KeyRecorder: UIViewRepresentable {
        let active: Bool
        let accepts: (String) -> Bool
        let record: (String) -> Void
        let cancel: () -> Void
        let clear: (() -> Void)?

        final class Catcher: UIView {
            var handle: ((RecordedPress) -> Void)?
            var canClear = false
            var accepts: (String) -> Bool = { _ in true }
            var cancelled: (() -> Void)?
            var armed = false
            override var canBecomeFirstResponder: Bool { true }

            override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
                for press in presses {
                    guard let key = press.key else { continue }
                    let recorded = RecordedPress(mods: KeyRecorder.mods(key.modifierFlags), key: KeyRecorder.key(for: key), canClear: canClear)
                    if case .ignore = recorded { continue }
                    if case let .step(step) = recorded, !accepts(step) { continue }
                    armed = false
                    handle?(recorded)
                    return
                }
            }

            override func resignFirstResponder() -> Bool {
                let resigned = super.resignFirstResponder()
                if resigned, armed { DispatchQueue.main.async { self.cancelled?() } }
                return resigned
            }
        }

        func makeUIView(context _: Context) -> Catcher { Catcher() }

        func updateUIView(_ view: Catcher, context _: Context) {
            view.canClear = clear != nil
            view.accepts = accepts
            view.cancelled = cancel
            view.handle = { press in
                switch press {
                case let .step(step): record(step)
                case .cancel: cancel()
                case .clear: clear?()
                case .ignore: break
                }
            }
            view.armed = active
            if active, !view.isFirstResponder {
                DispatchQueue.main.async { if view.armed { view.becomeFirstResponder() } }
            } else if !active, view.isFirstResponder {
                _ = view.resignFirstResponder()
            }
        }

        fileprivate static func mods(_ flags: UIKeyModifierFlags) -> [String] {
            var mods: [String] = []
            if flags.contains(.control) { mods.append("ctrl") }
            if flags.contains(.alternate) { mods.append("alt") }
            if flags.contains(.shift) { mods.append("shift") }
            if flags.contains(.command) { mods.append("super") }
            return mods
        }

        fileprivate static func key(for key: UIKey) -> String? {
            let terminalKey = PlatformKeyTranslation.hidKeys[UInt16(key.keyCode.rawValue)]
            let shifted = key.modifierFlags.contains(.shift) || key.modifierFlags.contains(.alternate)
            let unshiftedText: String? = if shifted, let base = terminalKey?.usLayoutCharacters?.unshifted {
                String(base)
            } else {
                key.charactersIgnoringModifiers
            }
            return PlatformKeyTranslation.ghosttyKeyString(terminalKey: terminalKey, unshiftedText: unshiftedText)
        }
    }
#endif
