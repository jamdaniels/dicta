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
}
