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

    /// Device-specific CGEventFlags bits (NX_DEVICE*KEYMASK) per modifier key
    /// code, so left and right variants of the same modifier are
    /// distinguishable in flagsChanged events.
    static let modifierKeyFlagBits: [UInt16: UInt64] = [
        54: 0x0010, // right command
        55: 0x0008, // left command
        56: 0x0002, // left shift
        58: 0x0020, // left option
        59: 0x0001, // left control
        60: 0x0004, // right shift
        61: 0x0040, // right option
        62: 0x2000  // right control
    ]

    static func modifierKeyName(_ code: UInt16) -> String {
        switch code {
        case 54: return "Right ⌘"
        case 55: return "Left ⌘"
        case 56: return "Left ⇧"
        case 58: return "Left ⌥"
        case 59: return "Left ⌃"
        case 60: return "Right ⇧"
        case 61: return "Right ⌥"
        case 62: return "Right ⌃"
        default: return "Modifier \(code)"
        }
    }

    init(singleKey keyCode: UInt16) throws {
        guard keyCode != Self.escapeKeyCode else { throw HotkeySpecError.escapeNotAssignable }
        self = .key(keyCode)
    }

    init(modifiers: ModifierSet, keyCode: UInt16) throws {
        guard keyCode != Self.escapeKeyCode else { throw HotkeySpecError.escapeNotAssignable }
        guard !modifiers.isEmpty else {
            self = .key(keyCode)
            return
        }
        self = .modifiedKey(modifiers: modifiers, keyCode: keyCode)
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

    /// Whether the hotkey's key is down right now, independent of the event tap.
    var isPhysicallyDown: Bool {
        let code: UInt16
        switch self {
        case .fn: code = Self.fnKeyCode
        case let .modifierKey(key), let .key(key), let .modifiedKey(_, key): code = key
        }
        return CGEventSource.keyState(.hidSystemState, key: code)
    }

    var displayName: String {
        switch self {
        case .fn:
            return "Fn / Globe"
        case let .modifierKey(code):
            return Self.modifierKeyName(code)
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
            return keyCode == code && modifierSet(from: flags).isEmpty
        case let .modifiedKey(modifiers, code):
            return keyCode == code && modifierSet(from: flags) == modifiers
        }
    }

    private func modifierSet(from flags: CGEventFlags) -> ModifierSet {
        var modifiers: ModifierSet = []
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        return modifiers
    }

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U",
        34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M", 49: "Space",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "5", 23: "6", 26: "7", 28: "8", 25: "9", 29: "0",
        24: "=", 27: "-", 30: "]", 33: "[", 39: "'", 41: ";", 42: "\\", 43: ",", 44: "/", 47: ".", 50: "`",
        36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    private func keyName(_ code: UInt16) -> String {
        Self.keyNames[code] ?? "Key \(code)"
    }
}

enum HotkeySpecError: Error, Equatable {
    case escapeNotAssignable
}
