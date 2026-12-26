import Carbon.HIToolbox
import CoreGraphics

/// Finds keys by what they type with Command held. Key codes are physical
/// positions, so on layouts such as Dvorak the V is on another key.
enum KeyboardLayout {
    /// The key for Command-V in the current layout. Main thread only.
    static func pasteKeyCode() -> UInt16 {
        let standard = UInt16(kVK_ANSI_V)
        guard let layout = currentLayoutData() else { return standard }
        return pasteKeyCode(in: layout)
    }

    static func pasteKeyCode(in layout: Data) -> UInt16 {
        let standard = UInt16(kVK_ANSI_V)
        return ([standard] + Array(0..<128)).first { character(for: $0, in: layout) == "v" } ?? standard
    }

    private static func currentLayoutData() -> Data? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    }

    private static func character(for keyCode: UInt16, in layout: Data) -> String? {
        layout.withUnsafeBytes { bytes in
            guard let base = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                base,
                keyCode,
                UInt16(kUCKeyActionDown),
                UInt32(cmdKey >> 8),
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
            return status == noErr ? String(utf16CodeUnits: characters, count: length).lowercased() : nil
        }
    }
}
