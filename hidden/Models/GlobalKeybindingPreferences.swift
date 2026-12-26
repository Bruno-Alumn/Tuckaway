//
//  GlobalKeybindingPreferences.swift
//  Hidden Bar
//
//  Created by phucld on 12/18/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import Carbon
import Foundation

struct GlobalKeybindPreferences: Codable, CustomStringConvertible {
    let function : Bool
    let control : Bool
    let command : Bool
    let shift : Bool
    let option : Bool
    let capsLock : Bool
    let carbonFlags : UInt32
    let characters : String?
    let keyCode : UInt32

    // Replaced by tests, which must not depend on the Mac's keyboard.
    static var currentCharacter: (UInt32) -> String? = KeyboardLayout.character(for:)

    // F-keys arrive with the .function modifier flag set; rendering them as
    // "Fn18" is wrong (#191). Map the keyCode to its proper name instead.
    private var functionKeyName: String? {
        switch keyCode {
        case 122: return "F1"
        case 120: return "F2"
        case 99:  return "F3"
        case 118: return "F4"
        case 96:  return "F5"
        case 97:  return "F6"
        case 98:  return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        case 105: return "F13"
        case 107: return "F14"
        case 113: return "F15"
        case 106: return "F16"
        case 64:  return "F17"
        case 79:  return "F18"
        case 80:  return "F19"
        case 90:  return "F20"
        default:  return nil
        }
    }

    // Keys that type a control character, or one only a font could show. The
    // arrows and the keys around them carry the .function flag like F-keys do.
    private var specialKeyName: String? {
        switch keyCode {
        case 36:  return "⏎"
        case 48:  return "⇥"
        case 49:  return "⎵"
        case 51:  return "⌫"
        case 76:  return "⌤"
        case 115: return "↖"
        case 116: return "⇞"
        case 117: return "⌦"
        case 119: return "↘"
        case 121: return "⇟"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:  return nil
        }
    }

    // The same keys, whatever the modifiers' left/right side or the characters.
    func isSameCombo(as other: GlobalKeybindPreferences) -> Bool {
        keyCode == other.keyCode && carbonFlags == other.carbonFlags
    }

    var isValidGlobalShortcut: Bool {
        // Carbon's actual modifiers decide validity; Shift, Caps Lock and Fn
        // alone must not turn ordinary typing into a system-wide shortcut.
        let usableModifiers: UInt32 = (1 << 8) | (1 << 11) | (1 << 12)
        return carbonFlags & usableModifiers != 0 || functionKeyName != nil
    }

    var description: String {
        var stringBuilder = ""
        if self.function && functionKeyName == nil && specialKeyName == nil {
            stringBuilder += "Fn"
        }
        if self.control {
            stringBuilder += "⌃"
        }
        if self.option {
            stringBuilder += "⌥"
        }
        if self.command {
            stringBuilder += "⌘"
        }
        if self.shift {
            stringBuilder += "⇧"
        }
        if let name = specialKeyName ?? functionKeyName {
            stringBuilder += name
            return stringBuilder
        }

        // What the key types now; the recorded letter is from the layout in use then.
        if let characters = Self.currentCharacter(keyCode) ?? self.characters {
            let uppercased = characters.uppercased()
            // ß has no single capital: it would show as SS.
            stringBuilder += uppercased.count == characters.count ? uppercased : characters
        }
        
        return "\(stringBuilder)"
    }
}

enum KeyboardLayout {
    // What a key types without modifiers on the keyboard layout in use, or nil
    // if it types nothing readable. Main thread only, as Text Input Sources is.
    static func character(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return character(for: keyCode, layout: data)
    }

    static func character(for keyCode: UInt32, layout: Data) -> String? {
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let status = layout.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(paramErr) }
            // Asked what the key shows, it also gives a dead key's accent.
            return UCKeyTranslate(layout, UInt16(truncatingIfNeeded: keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  0, &deadKeys, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length)
        let unreadable = CharacterSet.controlCharacters.union(.whitespacesAndNewlines)
        return text.unicodeScalars.contains(where: unreadable.contains) ? nil : text
    }
}
