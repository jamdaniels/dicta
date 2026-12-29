import CoreGraphics
import Foundation

enum HotkeySpec: Codable, Equatable, Hashable {
    case fn
    case key(UInt16)
    case modifiedKey(modifiers: ModifierSet, keyCode: UInt16)
    /// A single modifier key used alone (e.g. Right Control), identified by
    /// its key code. Pressed/released state is observed via flagsChanged.
    case modifierKey(UInt16)

    struct ModifierSet: OptionSet, Codable, Equatable, Hashable {
        let rawValue: Int
        static let command = ModifierSet(rawValue: 1 << 0)
        static let option = ModifierSet(rawValue: 1 << 1)
        static let control = ModifierSet(rawValue: 1 << 2)
        static let shift = ModifierSet(rawValue: 1 << 3)

        var displayName: String {
            var parts: [String] = []
            if contains(.control) { parts.append("⌃") }
            if contains(.option) { parts.append("⌥") }
            if contains(.shift) { parts.append("⇧") }
            if contains(.command) { parts.append("⌘") }
            return parts.joined()
        }
    }

    static let defaultHotkey: HotkeySpec = .fn
    static let maximumCount = 2
    static let escapeKeyCode: UInt16 = 53
    static let fnKeyCode: UInt16 = 63

    /// Keeps persisted bindings usable even if an older build or a manually
    /// edited defaults value contains duplicates, too many entries, or none.
    static func normalized(_ specs: [HotkeySpec]) -> [HotkeySpec] {
        var seen = Set<HotkeySpec>()
        let unique = specs.filter { seen.insert($0).inserted }
        let limited = Array(unique.prefix(maximumCount))
        return limited.isEmpty ? [.defaultHotkey] : limited
    }

    /// Names and CGEventFlags bits per modifier key code. Except for Fn they are
    /// the device-specific ones (NX_DEVICE*KEYMASK), so left and right variants
    /// of the same modifier are distinguishable in flagsChanged events.
    private static let modifierKeys: [UInt16: (name: String, flagBit: UInt64)] = [
        54: ("Right ⌘", 0x0010),
        55: ("Left ⌘", 0x0008),
        56: ("Left ⇧", 0x0002),
        58: ("Left ⌥", 0x0020),
        59: ("Left ⌃", 0x0001),
        60: ("Right ⇧", 0x0004),
        61: ("Right ⌥", 0x0040),
        62: ("Right ⌃", 0x2000),
        fnKeyCode: ("Fn / Globe", CGEventFlags.maskSecondaryFn.rawValue),
    ]

    /// Whether the modifier key with this code is down, or nil if it isn't one.
    static func isModifierKeyDown(_ code: UInt16, flags: CGEventFlags) -> Bool? {
        modifierKeys[code].map { flags.rawValue & $0.flagBit != 0 }
    }

    private static let functionKeyCodes: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]

    /// Whether another modifier than the hotkey's own is held. Then it is part
    /// of a shortcut, not a dictation.
    static func isOtherModifierDown(than code: UInt16, flags: CGEventFlags) -> Bool {
        modifierKeys.contains { $0.key != code && flags.rawValue & $0.value.flagBit != 0 }
    }

    /// Nil for Escape, which always cancels, and for keys that type text or
    /// belong to apps: except for function keys, one needs Control, Option, or
    /// Command with another modifier.
    init?(modifiers: ModifierSet, keyCode: UInt16) {
        guard keyCode != Self.escapeKeyCode else { return nil }
        guard Self.functionKeyCodes.contains(keyCode)
            || !modifiers.isSubset(of: .shift) && modifiers != .command else { return nil }
        self = modifiers.isEmpty ? .key(keyCode) : .modifiedKey(modifiers: modifiers, keyCode: keyCode)
    }

    /// The key code for keyDown-based hotkeys; nil for modifier-only hotkeys
    /// (Fn or a single modifier key), which are observed via flagsChanged.
    var keyCode: UInt16? {
        switch self {
        case .fn, .modifierKey:
            return nil
        case let .key(code), let .modifiedKey(_, code):
            return code
        }
    }

    /// The key code of a modifier-only hotkey; nil for the others.
    var modifierKeyCode: UInt16? {
        switch self {
        case .fn: return Self.fnKeyCode
        case let .modifierKey(code): return code
        case .key, .modifiedKey: return nil
        }
    }

    /// Whether the hotkey's key is down right now, independent of the event tap.
    var isPhysicallyDown: Bool {
        guard let code = keyCode ?? modifierKeyCode else { return false }
        return CGEventSource.keyState(.hidSystemState, key: code)
    }

    var displayName: String {
        switch self {
        case .fn:
            return "Fn / Globe"
        case let .modifierKey(code):
            return Self.modifierKeys[code]?.name ?? "Modifier \(code)"
        case let .key(code):
            return keyName(code)
        case let .modifiedKey(modifiers, code):
            return "\(modifiers.displayName)\(keyName(code))"
        }
    }

    func matches(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        switch self {
        case .fn, .modifierKey:
            return false
        case let .key(code):
            return keyCode == code && ModifierSet(flags).isEmpty
        case let .modifiedKey(modifiers, code):
            return keyCode == code && ModifierSet(flags) == modifiers
        }
    }

    private static let specialKeyNames: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    private static let fallbackKeyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U",
        34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "5", 23: "6", 26: "7", 28: "8", 25: "9", 29: "0",
        24: "=", 27: "-", 30: "]", 33: "[", 39: "'", 41: ";", 42: "\\", 43: ",", 44: "/", 47: ".", 50: "`",
    ]

    private func keyName(_ code: UInt16) -> String {
        if let special = Self.specialKeyNames[code] { return special }
        if let label = KeyboardLayout.keyLabel(for: code) { return label }
        return Self.fallbackKeyNames[code] ?? "Key \(code)"
    }
}

extension HotkeySpec.ModifierSet {
    init(_ flags: CGEventFlags) {
        self = []
        if flags.contains(.maskCommand) { insert(.command) }
        if flags.contains(.maskAlternate) { insert(.option) }
        if flags.contains(.maskControl) { insert(.control) }
        if flags.contains(.maskShift) { insert(.shift) }
    }
}
