import Testing
@testable import Dicta

@Suite struct TranscriptionFallbackPolicyTests {
    @Test func failsWithoutALocalModel() {
        var policy = TranscriptionFallbackPolicy()
        #expect(policy.decision(for: XAITranscriberError.serverError, from: .xai, isLocalModelDownloaded: false) == .fail)
        #expect(policy.decision(for: XAITranscriberError.rejectedAPIKey, from: .xai, isLocalModelDownloaded: false) == .fail)
    }

    private static let lastingProblems: [any Error] = [
        XAITranscriberError.missingAPIKey,
        XAITranscriberError.rejectedAPIKey,
        XAITranscriberError.badRequest,
        OpenRouterTranscriberError.rejectedAPIKey,
        OpenRouterTranscriberError.badRequest,
        OpenRouterTranscriberError.insufficientCredits,
        APIKeyStore.StoreError.invalidStoredData,
    ]

    @Test(arguments: lastingProblems)
    func announcesLastingProblemsOnce(error: any Error) {
        var policy = TranscriptionFallbackPolicy()
        let first = policy.decision(for: error, from: .xai, isLocalModelDownloaded: true)
        #expect(first == .fallbackToLocal(notice: AppState.friendlyMessage(for: error)))
        #expect(policy.decision(for: error, from: .xai, isLocalModelDownloaded: true) == .fallbackToLocal(notice: nil))

        policy.reset(.xai)
        #expect(policy.decision(for: error, from: .xai, isLocalModelDownloaded: true) == first)
    }

    @Test(arguments: [XAITranscriberError.rateLimited, .serverError, .emptyTranscript])
    func staysQuietAboutTransientProblems(error: XAITranscriberError) {
        var policy = TranscriptionFallbackPolicy()
        #expect(policy.decision(for: error, from: .xai, isLocalModelDownloaded: true) == .fallbackToLocal(notice: nil))
    }
}
