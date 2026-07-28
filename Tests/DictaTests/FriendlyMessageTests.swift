import Foundation
import Testing
@testable import Dicta

@Suite struct FriendlyMessageTests {
    @Test func xaiErrorsMapToActionableMessages() {
        #expect(AppState.friendlyMessage(for: XAITranscriberError.missingAPIKey) == "Add an xAI API key in Settings")
        #expect(AppState.friendlyMessage(for: XAITranscriberError.rejectedAPIKey) == "xAI API key was rejected")
        #expect(AppState.friendlyMessage(for: XAITranscriberError.rateLimited) == "xAI rate limit or quota reached")
        #expect(AppState.friendlyMessage(for: XAITranscriberError.emptyTranscript) == "xAI returned no transcript")
    }

    @Test func urlErrorsMentionTheConnection() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        #expect(AppState.friendlyMessage(for: error) == "Model download failed — check your connection")
    }

    @Test func unknownErrorsGetAGenericMessage() {
        struct Mystery: Error {}
        #expect(AppState.friendlyMessage(for: Mystery()) == "Transcription failed")
    }
}
