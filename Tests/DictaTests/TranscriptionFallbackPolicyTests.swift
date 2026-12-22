import Testing
@testable import Dicta

@Suite struct TranscriptionFallbackPolicyTests {
    private let policy = TranscriptionFallbackPolicy()

    @Test func transientFailureWithModelDownloadedFallsBack() {
        #expect(
            policy.decision(isAuthFailure: false, isLocalModelDownloaded: true)
                == .fallbackToLocal(surfaceKeyIssue: false)
        )
    }

    @Test func authFailureWithModelDownloadedFallsBackAndSurfacesKeyIssue() {
        #expect(
            policy.decision(isAuthFailure: true, isLocalModelDownloaded: true)
                == .fallbackToLocal(surfaceKeyIssue: true)
        )
    }

    @Test func transientFailureWithoutModelFails() {
        #expect(
            policy.decision(isAuthFailure: false, isLocalModelDownloaded: false) == .fail
        )
    }

    @Test func authFailureWithoutModelFails() {
        #expect(
            policy.decision(isAuthFailure: true, isLocalModelDownloaded: false) == .fail
        )
    }

    @Test func authFailureMapping() {
        #expect(XAITranscriberError.missingAPIKey.isAuthFailure)
        #expect(XAITranscriberError.rejectedAPIKey.isAuthFailure)
        #expect(!XAITranscriberError.rateLimited.isAuthFailure)
        #expect(!XAITranscriberError.serverError.isAuthFailure)
        #expect(!XAITranscriberError.emptyTranscript.isAuthFailure)
        #expect(OpenRouterTranscriberError.insufficientCredits.isAuthFailure)
        #expect(!OpenRouterTranscriberError.serverError.isAuthFailure)
    }
}
