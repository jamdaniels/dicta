import Testing
@testable import Dicta

@Suite struct PastePolicyTests {
    @Test func ordinaryFieldPastesAndRestores() {
        #expect(PastePolicy().decision(isSecureInputEnabled: false).action == .pasteAndRestore)
    }

    @Test func secureInputCopiesOnly() {
        #expect(PastePolicy().decision(isSecureInputEnabled: true).action == .copyOnlySecureInput)
    }
}
