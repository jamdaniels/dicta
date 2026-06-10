import CoreGraphics
import Foundation

enum HotkeySpec: Codable, Equatable, Hashable {
    case fn
    case key(UInt16)
    case modifiedKey(modifiers: ModifierSet, keyCode: UInt16)

    struct ModifierSet: OptionSet, Codable, Equatable, Hashable {
        let rawValue: Int
        static let command = ModifierSet(rawValue: 1 << 0)
        static let option = ModifierSet(rawValue: 1 << 1)
        static let control = ModifierSet(rawValue: 1 << 2)
        static let shift = ModifierSet(rawValue: 1 << 3)

        var displayName: String {
            var parts: [String] = []
            if contains(.control) { parts.append("Control") }
            if contains(.option) { parts.append("Option") }
            if contains(.shift) { parts.append("Shift") }
            if contains(.command) { parts.append("Command") }
            return parts.joined(separator: "-")
        }
    }

    static let defaultHotkey: HotkeySpec = .fn
    static let escapeKeyCode: UInt16 = 53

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

    var displayName: String {
        switch self {
        case .fn:
            return "Fn / Globe"
        case let .key(code):
            return keyName(code)
        case let .modifiedKey(modifiers, code):
            return "\(modifiers.displayName)-\(keyName(code))"
        }
    }

    func matches(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        switch self {
        case .fn:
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

    private func keyName(_ code: UInt16) -> String {
        let names: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U",
            34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M", 49: "Space"
        ]
        return names[code] ?? "Key \(code)"
    }
}

enum HotkeySpecError: Error, Equatable {
    case escapeNotAssignable
}
