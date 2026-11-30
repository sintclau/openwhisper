import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A key plus Carbon modifier mask (`cmdKey`, `optionKey`, …), stored as "keyCode:modifiers".
struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }

    init?(stored: String) {
        let parts = stored.split(separator: ":").compactMap { UInt32($0) }
        guard parts.count == 2 else { return nil }
        self.init(keyCode: parts[0], modifiers: parts[1])
    }

    var stored: String { "\(keyCode):\(modifiers)" }

    /// Global hot keys need a modifier, except function keys.
    var isValid: Bool { modifiers != 0 || Self.functionKeys[keyCode] != nil }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m = 0
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.shift) { m |= shiftKey }
        if flags.contains(.command) { m |= cmdKey }
        return UInt32(m)
    }

    /// e.g. "⌃⌥Space".
    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyName
    }

    private var keyName: String {
        if let n = Self.functionKeys[keyCode] { return "F\(n)" }
        return Self.named[keyCode]?.name ?? Self.character(for: keyCode) ?? "#\(keyCode)"
    }

    /// For `.keyboardShortcut` on native menu items.
    var keyEquivalent: KeyEquivalent? {
        if let n = Self.functionKeys[keyCode], let scalar = Unicode.Scalar(UInt32(NSF1FunctionKey) + UInt32(n - 1)) {
            return KeyEquivalent(Character(scalar))
        }
        if let key = Self.named[keyCode]?.key { return key }
        return Self.character(for: keyCode)?.lowercased().first.map { KeyEquivalent($0) }
    }

    var eventModifiers: SwiftUI.EventModifiers {
        var m: SwiftUI.EventModifiers = []
        if modifiers & UInt32(controlKey) != 0 { m.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { m.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { m.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { m.insert(.command) }
        return m
    }

    private static let named: [UInt32: (name: String, key: KeyEquivalent)] = [
        UInt32(kVK_Space): ("Space", .space), UInt32(kVK_Return): ("↩", .return), UInt32(kVK_Tab): ("⇥", .tab),
        UInt32(kVK_LeftArrow): ("←", .leftArrow), UInt32(kVK_RightArrow): ("→", .rightArrow),
        UInt32(kVK_UpArrow): ("↑", .upArrow), UInt32(kVK_DownArrow): ("↓", .downArrow),
        UInt32(kVK_Home): ("↖", .home), UInt32(kVK_End): ("↘", .end),
        UInt32(kVK_PageUp): ("⇞", .pageUp), UInt32(kVK_PageDown): ("⇟", .pageDown),
    ]

    private static let functionKeys: [UInt32: Int] = Dictionary(uniqueKeysWithValues: [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ].enumerated().map { (UInt32($1), $0 + 1) })

    /// Character a key produces on the current (ASCII-capable) layout.
    private static func character(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) {
            UCKeyTranslate($0, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// Global shortcuts the user can configure.
enum HotkeyAction: Int, CaseIterable, Identifiable {
    case dictation = 1, captions, meeting
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .dictation: return "Pornește / oprește dictarea"
        case .captions: return "Subtitrare live"
        case .meeting: return "Pornește / oprește înregistrarea ședinței"
        }
    }

    var keyPath: ReferenceWritableKeyPath<AppSettings, Shortcut?> {
        switch self {
        case .dictation: return \.dictationShortcut
        case .captions: return \.captionsShortcut
        case .meeting: return \.meetingShortcut
        }
    }
}

/// Modifier key held for push-to-talk.
enum PushToTalkKey: String, CaseIterable, Identifiable {
    case rightOption, rightCommand, rightControl, rightShift, fn, off
    var id: String { rawValue }

    var title: String {
        switch self {
        case .rightOption: return "Option dreapta (⌥)"
        case .rightCommand: return "Command dreapta (⌘)"
        case .rightControl: return "Control dreapta (⌃)"
        case .rightShift: return "Shift dreapta (⇧)"
        case .fn: return "Fn (Globe)"
        case .off: return "Dezactivat"
        }
    }

    /// Short name for hints like "Ține apăsat ⌥ dreapta…".
    var shortName: String {
        switch self {
        case .rightOption: return "⌥ dreapta"
        case .rightCommand: return "⌘ dreapta"
        case .rightControl: return "⌃ dreapta"
        case .rightShift: return "⇧ dreapta"
        case .fn: return "Fn"
        case .off: return ""
        }
    }

    var keyCode: UInt16 {
        switch self {
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        case .rightShift: return 60
        case .fn: return 63
        case .off: return .max
        }
    }

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .rightOption: return .option
        case .rightCommand: return .command
        case .rightControl: return .control
        case .rightShift: return .shift
        case .fn: return .function
        case .off: return []
        }
    }
}

extension View {
    /// Shows a configurable shortcut on a native menu item (nothing when unset).
    @ViewBuilder func menuShortcut(_ shortcut: Shortcut?) -> some View {
        if let shortcut, let key = shortcut.keyEquivalent { keyboardShortcut(key, modifiers: shortcut.eventModifiers) } else { self }
    }
}
