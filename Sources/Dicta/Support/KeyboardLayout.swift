import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Translates physical key codes using the active keyboard layout (for example,
/// Dvorak moves V and German swaps Y and Z).
enum KeyboardLayout {
    /// The key for Command-V in the current layout. Main thread only.
    static func pasteKeyCode() -> UInt16 {
        let standard = UInt16(kVK_ANSI_V)
        guard let layout = currentLayoutData() else { return standard }
        return pasteKeyCode(in: layout)
    }

    static func pasteKeyCode(in layout: Data) -> UInt16 {
        let standard = UInt16(kVK_ANSI_V)
        return ([standard] + Array(0..<128)).first {
            character(for: $0, modifiers: UInt32(cmdKey >> 8), in: layout)?.lowercased() == "v"
        } ?? standard
    }

    /// Display label for a printable key in the current layout. Main thread only.
    static func keyLabel(for keyCode: UInt16) -> String? {
        guard Thread.isMainThread, let layout = currentLayoutData() else { return nil }
        return keyLabel(for: keyCode, in: layout)
    }

    static func keyLabel(for keyCode: UInt16, in layout: Data) -> String? {
        guard let raw = character(for: keyCode, modifiers: 0, in: layout) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.allSatisfy({ CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return trimmed.localizedUppercase
    }

    private static func currentLayoutData() -> Data? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    }

    private static func character(for keyCode: UInt16, modifiers: UInt32, in layout: Data) -> String? {
        layout.withUnsafeBytes { bytes in
            guard let base = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                base,
                keyCode,
                UInt16(kUCKeyActionDown),
                modifiers,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
            return status == noErr ? String(utf16CodeUnits: characters, count: length) : nil
        }
    }
}
