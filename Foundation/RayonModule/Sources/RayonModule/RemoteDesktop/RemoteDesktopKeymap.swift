//
//  RemoteDesktopKeymap.swift
//  RayonModule
//
//  Unified key-code translation for the remote-desktop canvas, VNC
//  (via RoyalVNCKit's VNCKeyCode), and UU Remote. UIKit delivers
//  `UIKeyboardHIDUsage` values (USB HID); macOS AppKit and Mac UU targets
//  use Carbon virtual keycodes; Windows UU targets use Windows VK codes.
//

import Foundation
import RoyalVNCKit

enum RemoteDesktopKeymap {
    /// `UIKeyboardHIDUsage.rawValue` -> Carbon virtual keycode.
    static let carbonForHID: [Int: UInt16] = [
        // Letters A-Z: HID 0x04-0x1D.
        0x04: 0, 0x05: 11, 0x06: 8, 0x07: 2, 0x08: 14, 0x09: 3,
        0x0A: 5, 0x0B: 4, 0x0C: 34, 0x0D: 38, 0x0E: 40, 0x0F: 37,
        0x10: 46, 0x11: 45, 0x12: 31, 0x13: 35, 0x14: 12, 0x15: 15,
        0x16: 1, 0x17: 17, 0x18: 32, 0x19: 9, 0x1A: 13, 0x1B: 7,
        0x1C: 16, 0x1D: 6,
        // Number row 1-0: HID 0x1E-0x27.
        0x1E: 18, 0x1F: 19, 0x20: 20, 0x21: 21, 0x22: 23,
        0x23: 22, 0x24: 26, 0x25: 28, 0x26: 25, 0x27: 29,
        // Editing & navigation.
        0x28: 36, 0x29: 53, 0x2A: 51, 0x2B: 48, 0x2C: 49,
        0x2D: 27, 0x2E: 24, 0x2F: 33, 0x30: 30, 0x31: 42,
        0x33: 41, 0x34: 39, 0x35: 50, 0x36: 43, 0x37: 47, 0x38: 44,
        0x39: 57, // Caps Lock
        // F1-F12: HID 0x3A-0x45.
        0x3A: 122, 0x3B: 120, 0x3C: 99, 0x3D: 118,
        0x3E: 96, 0x3F: 97, 0x40: 98, 0x41: 100,
        0x42: 101, 0x43: 109, 0x44: 103, 0x45: 111,
        // PrintScreen / ScrollLock / Pause ride F13-F15 slots.
        0x46: 105, 0x47: 107, 0x48: 113,
        0x49: 114, 0x4A: 115, 0x4B: 116, 0x4C: 117, 0x4D: 119, 0x4E: 121,
        0x4F: 124, 0x50: 123, 0x51: 125, 0x52: 126,
        // Keypad.
        0x53: 71, 0x54: 75, 0x55: 67, 0x56: 78, 0x57: 69, 0x58: 76,
        0x59: 83, 0x5A: 84, 0x5B: 85, 0x5C: 86, 0x5D: 87,
        0x5E: 88, 0x5F: 89, 0x60: 91, 0x61: 92, 0x62: 82, 0x63: 65,
        0x64: 10,
        // Modifiers.
        0xE0: 59, 0xE1: 56, 0xE2: 58, 0xE3: 55,
        0xE4: 62, 0xE5: 60, 0xE6: 61, 0xE7: 54,
    ]

    /// Carbon virtual keycode -> Windows virtual-key code (for Windows UU Remote hosts).
    static let windowsVKForCarbon: [UInt16: Int32] = [
        0: 0x41, 11: 0x42, 8: 0x43, 2: 0x44, 14: 0x45, 3: 0x46,
        5: 0x47, 4: 0x48, 34: 0x49, 38: 0x4A, 40: 0x4B, 37: 0x4C,
        46: 0x4D, 45: 0x4E, 31: 0x4F, 35: 0x50, 12: 0x51, 15: 0x52,
        1: 0x53, 17: 0x54, 32: 0x55, 9: 0x56, 13: 0x57, 7: 0x58,
        16: 0x59, 6: 0x5A,
        18: 0x31, 19: 0x32, 20: 0x33, 21: 0x34, 23: 0x35,
        22: 0x36, 26: 0x37, 28: 0x38, 25: 0x39, 29: 0x30,
        36: 0x0D, 53: 0x1B, 51: 0x08, 48: 0x09, 49: 0x20,
        27: 0xBD, 24: 0xBB, 33: 0xDB, 30: 0xDD, 42: 0xDC,
        41: 0xBA, 39: 0xDE, 50: 0xC0, 43: 0xBC, 47: 0xBE, 44: 0xBF,
        10: 0xE2, 57: 0x14,
        122: 0x70, 120: 0x71, 99: 0x72, 118: 0x73,
        96: 0x74, 97: 0x75, 98: 0x76, 100: 0x77,
        101: 0x78, 109: 0x79, 103: 0x7A, 111: 0x7B,
        105: 0x2C, 107: 0x91, 113: 0x13, 114: 0x2D, 115: 0x24,
        116: 0x21, 117: 0x2E, 119: 0x23, 121: 0x22,
        124: 0x27, 123: 0x25, 125: 0x28, 126: 0x26,
        71: 0x90, 75: 0x6F, 67: 0x6A, 78: 0x6D, 69: 0x6B, 76: 0x0D,
        83: 0x61, 84: 0x62, 85: 0x63, 86: 0x64, 87: 0x65,
        88: 0x66, 89: 0x67, 91: 0x68, 92: 0x69, 82: 0x60, 65: 0x6E,
        59: 0xA2, 56: 0xA0, 58: 0xA4, 55: 0x5B,
        62: 0xA3, 60: 0xA1, 61: 0xA5, 54: 0x5C,
    ]

    /// Non-text Carbon virtual keycodes mapped to RoyalVNCKit `VNCKeyCode` X11 KeySyms.
    private static let vncKeyForCarbon: [UInt16: UInt32] = [
        36: VNCKeyCode.return.rawValue, 76: VNCKeyCode.return.rawValue,
        48: VNCKeyCode.tab.rawValue, 51: VNCKeyCode.delete.rawValue,
        53: VNCKeyCode.escape.rawValue, 49: VNCKeyCode.space.rawValue,
        117: VNCKeyCode.forwardDelete.rawValue, 114: VNCKeyCode.insert.rawValue,
        115: VNCKeyCode.home.rawValue, 119: VNCKeyCode.end.rawValue,
        116: VNCKeyCode.pageUp.rawValue, 121: VNCKeyCode.pageDown.rawValue,
        123: VNCKeyCode.leftArrow.rawValue, 126: VNCKeyCode.upArrow.rawValue,
        124: VNCKeyCode.rightArrow.rawValue, 125: VNCKeyCode.downArrow.rawValue,
        122: VNCKeyCode.f1.rawValue, 120: VNCKeyCode.f2.rawValue,
        99: VNCKeyCode.f3.rawValue, 118: VNCKeyCode.f4.rawValue,
        96: VNCKeyCode.f5.rawValue, 97: VNCKeyCode.f6.rawValue,
        98: VNCKeyCode.f7.rawValue, 100: VNCKeyCode.f8.rawValue,
        101: VNCKeyCode.f9.rawValue, 109: VNCKeyCode.f10.rawValue,
        103: VNCKeyCode.f11.rawValue, 111: VNCKeyCode.f12.rawValue,
        105: VNCKeyCode.f13.rawValue, 107: VNCKeyCode.f14.rawValue,
        113: VNCKeyCode.f15.rawValue,
        56: VNCKeyCode.shift.rawValue, 60: VNCKeyCode.rightShift.rawValue,
        59: VNCKeyCode.control.rawValue, 62: VNCKeyCode.rightControl.rawValue,
        58: VNCKeyCode.option.rawValue, 61: VNCKeyCode.rightOption.rawValue,
        55: VNCKeyCode.command.rawValue, 54: VNCKeyCode.rightCommand.rawValue,
        57: 0xFFE5, // Caps_Lock
        71: 0xFF7F, // Num_Lock
    ]

    /// Resolves a Carbon keycode and/or unmodified character to an X11 KeySym.
    static func keySym(forKeyCode keyCode: UInt16, characters: String) -> UInt32? {
        if let special = vncKeyForCarbon[keyCode] {
            return special
        }
        #if os(macOS)
            if let mapped = VNCKeyCode.from(cgKeyCode: keyCode) {
                return mapped.rawValue
            }
        #endif
        return keySym(forCharacter: characters)
    }

    /// Resolves a single typed character to an X11 KeySym (RFC 6143 §7.5.4).
    static func keySym(forCharacter characters: String) -> UInt32? {
        guard !characters.hasPrefix("UIKeyInput"), let scalar = characters.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 0x08, 0x7F: return VNCKeyCode.delete.rawValue
        case 0x09: return VNCKeyCode.tab.rawValue
        case 0x0A, 0x0D: return VNCKeyCode.return.rawValue
        case 0x1B: return VNCKeyCode.escape.rawValue
        case 0x00 ... 0x1F, 0xF700 ... 0xF8FF: return nil
        case 0x20 ... 0x7E, 0xA0 ... 0xFF: return scalar.value
        default: return 0x0100_0000 | scalar.value
        }
    }

    static func stroke(hidUsage: Int, typing characters: String, isDown: Bool) -> RemoteDesktopKeyStroke? {
        guard let keyCode = carbonForHID[hidUsage] else { return nil }
        let sym = keySym(forKeyCode: keyCode, characters: characters)
        return RemoteDesktopKeyStroke(keyCode: keyCode, keySym: sym, characters: characters, isDown: isDown)
    }

    static func key(typing character: Character) -> (stroke: RemoteDesktopKeyStroke, shift: Bool)? {
        let text = String(character)
        guard let (keyCode, shift) = keyForCharacter[character] else { return nil }
        let sym = keySym(forKeyCode: keyCode, characters: text)
        return (RemoteDesktopKeyStroke(keyCode: keyCode, keySym: sym, characters: text, isDown: true), shift)
    }

    private static let keyForCharacter: [Character: (UInt16, Bool)] = {
        var table: [Character: (UInt16, Bool)] = [:]
        for (offset, letter) in "abcdefghijklmnopqrstuvwxyz".enumerated() {
            guard let code = carbonForHID[0x04 + offset] else { continue }
            table[letter] = (code, false)
            table[Character(letter.uppercased())] = (code, true)
        }
        let pairs: [(usage: Int, plain: Character, shifted: Character)] = [
            (0x1E, "1", "!"), (0x1F, "2", "@"), (0x20, "3", "#"), (0x21, "4", "$"), (0x22, "5", "%"),
            (0x23, "6", "^"), (0x24, "7", "&"), (0x25, "8", "*"), (0x26, "9", "("), (0x27, "0", ")"),
            (0x2D, "-", "_"), (0x2E, "=", "+"), (0x2F, "[", "{"), (0x30, "]", "}"), (0x31, "\\", "|"),
            (0x33, ";", ":"), (0x34, "'", "\""), (0x35, "`", "~"), (0x36, ",", "<"), (0x37, ".", ">"),
            (0x38, "/", "?"),
        ]
        for pair in pairs {
            guard let code = carbonForHID[pair.usage] else { continue }
            table[pair.plain] = (code, false)
            table[pair.shifted] = (code, true)
        }
        table[" "] = (49, false)
        table["\t"] = (48, false)
        table["\n"] = (36, false)
        table["\r"] = (36, false)
        return table
    }()
}
