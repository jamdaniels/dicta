import Carbon.HIToolbox
import CoreGraphics
import Testing
@testable import Dicta

@Suite struct PastePolicyTests {
    @Test func ordinaryFieldPastesAndRestores() {
        #expect(PastePolicy().decision(isSecureInputEnabled: false).action == .pasteAndRestore)
    }

    @Test func secureInputCopiesOnly() {
        #expect(PastePolicy().decision(isSecureInputEnabled: true).action == .copyOnlySecureInput)
    }

    @Test func restoreOnlyWhenClipboardStillContainsTranscript() {
        let policy = PastePolicy()
        #expect(policy.shouldRestorePasteboard(expectedChangeCount: 12, currentChangeCount: 12))
        #expect(!policy.shouldRestorePasteboard(expectedChangeCount: 12, currentChangeCount: 13))
    }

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

    private func isUserPaste(
        keyCode: Int = kVK_ANSI_V,
        flags: CGEventFlags,
        sourceUserData: Int64 = 0
    ) -> Bool {
        PastePolicy().isUserPaste(keyCode: UInt16(keyCode), flags: flags, sourceUserData: sourceUserData)
    }
}
