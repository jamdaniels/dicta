import Foundation
import Testing
@testable import Dicta

@Suite struct ModelStateTests {
    @Test func unreadableKeyIsNotReportedAsMissing() {
        #expect(AppState.APIKeyStatus().modelState == .missingAPIKey)
        #expect(AppState.APIKeyStatus(error: "Could not read").modelState == .failed("Could not read"))
        // A failed change leaves the saved key in use.
        #expect(AppState.APIKeyStatus(isSaved: true, error: "Could not save").modelState == .ready)
    }

    @Test func modelErrorsNameTheirCause() {
        #expect(AppState.friendlyMessage(for: LocalModels.ModelError.downloadFailed).contains("download failed"))
        #expect(AppState.friendlyMessage(for: LocalModels.ModelError.loadFailed).contains("couldn't be loaded"))
    }
}
