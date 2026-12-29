import Testing
@testable import Dicta

@Suite struct ModelStateTests {
    @Test func unreadableKeyIsNotReportedAsMissing() {
        #expect(AppState.APIKeyStatus().modelState == .missingAPIKey)
        #expect(AppState.APIKeyStatus(error: "Could not read").modelState == .failed("Could not read"))
        // A failed change leaves the saved key in use.
        #expect(AppState.APIKeyStatus(isSaved: true, error: "Could not save").modelState == .ready)
    }
}
