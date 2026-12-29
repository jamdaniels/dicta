import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Testing
@testable import Dicta

@MainActor @Suite struct PastePolicyTests {
    @Test func recognizesUserPasteShortcuts() {
        #expect(isUserPaste(flags: .maskCommand))
        #expect(isUserPaste(flags: [.maskCommand, .maskShift]))
        #expect(isUserPaste(flags: [.maskCommand, .maskAlternate, .maskShift]))
    }

    @Test func ignoresOtherKeysAndDictasOwnPaste() {
        #expect(!isUserPaste(flags: []))
        #expect(!isUserPaste(flags: [.maskCommand, .maskControl]))
        #expect(!isUserPaste(keyCode: kVK_ANSI_C, flags: .maskCommand))
        #expect(!isUserPaste(flags: .maskCommand, sourceUserData: PastePolicy.synthesizedPasteMarker))
    }

    /// On a private pasteboard, not the user's clipboard.
    @Test func recognizesPasswordsOnTheClipboard() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setText("hello")
        #expect(!PasteboardSnapshot.capture(from: pasteboard).isConcealed)
        pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        #expect(PasteboardSnapshot.capture(from: pasteboard).isConcealed)
    }

    @Test func reportsTextThatWasOnlyCopied() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let service = PasteService(pasteboard: pasteboard, isSecureInputEnabled: { true })
        #expect(!service.insert("hello"))
        #expect(pasteboard.string(forType: .string) == "hello")
    }

    @Test func putsTheUsersClipboardBack() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setText("mine")
        var pasted: [String?] = []
        let service = PasteService(pasteboard: pasteboard, isSecureInputEnabled: { false }) {
            pasted.append(pasteboard.string(forType: .string))
        }
        #expect(service.insert("first"))
        #expect(service.insert("second"))
        #expect(pasted == ["first", "second"])
        service.restorePendingContents()
        #expect(pasteboard.string(forType: .string) == "mine")
    }

    @Test func leavesNewerClipboardContentsAlone() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setText("mine")
        let service = PasteService(pasteboard: pasteboard, isSecureInputEnabled: { false }, pressPaste: {})
        #expect(service.insert("transcript"))
        pasteboard.setText("newer")
        service.restorePendingContents()
        #expect(pasteboard.string(forType: .string) == "newer")
    }

    @Test func findsTheVKeyOfTheLayout() throws {
        #expect(KeyboardLayout.pasteKeyCode(in: try layout("com.apple.keylayout.US")) == UInt16(kVK_ANSI_V))
        #expect(KeyboardLayout.pasteKeyCode(in: try layout("com.apple.keylayout.Dvorak")) == UInt16(kVK_ANSI_Period))
        #expect(KeyboardLayout.pasteKeyCode(in: try layout("com.apple.keylayout.DVORAK-QWERTYCMD")) == UInt16(kVK_ANSI_V))
    }

    @Test func labelsKeysUsingTheLayout() throws {
        let us = try layout("com.apple.keylayout.US")
        let german = try layout("com.apple.keylayout.German")
        #expect(KeyboardLayout.keyLabel(for: UInt16(kVK_ANSI_Z), in: us) == "Z")
        #expect(KeyboardLayout.keyLabel(for: UInt16(kVK_ANSI_Z), in: german) == "Y")
        #expect(KeyboardLayout.keyLabel(for: UInt16(kVK_ANSI_Y), in: german) == "Z")
    }

    private func layout(_ id: String) throws -> Data {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
        let property = try #require(TISGetInputSourceProperty(try #require(sources?.first), kTISPropertyUnicodeKeyLayoutData))
        return Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    }

    private func isUserPaste(
        keyCode: Int = kVK_ANSI_V,
        flags: CGEventFlags,
        sourceUserData: Int64 = 0
    ) -> Bool {
        PastePolicy.isUserPaste(keyCode: UInt16(keyCode), pasteKeyCode: UInt16(kVK_ANSI_V), flags: flags, sourceUserData: sourceUserData)
    }
}
