import Testing
@testable import Dicta

@Suite struct TranscriptionFallbackPolicyTests {
    @Test func failsWithoutALocalModel() {
        var policy = TranscriptionFallbackPolicy()
        #expect(policy.decision(for: CloudTranscriptionError(.xai, .serverError), from: .xai, isLocalModelDownloaded: false) == .fail)
        #expect(policy.decision(for: CloudTranscriptionError(.xai, .rejectedAPIKey), from: .xai, isLocalModelDownloaded: false) == .fail)
    }

    private static let lastingProblems: [any Error] = [
        CloudTranscriptionError(.xai, .missingAPIKey),
        CloudTranscriptionError(.xai, .rejectedAPIKey),
        CloudTranscriptionError(.xai, .badRequest),
        CloudTranscriptionError(.openRouter, .rejectedAPIKey),
        CloudTranscriptionError(.openRouter, .badRequest),
        CloudTranscriptionError(.openRouter, .insufficientCredits),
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

    @Test(arguments: [
        CloudTranscriptionError(.xai, .rateLimited),
        CloudTranscriptionError(.xai, .serverError),
        CloudTranscriptionError(.xai, .emptyTranscript),
    ])
    func staysQuietAboutTransientProblems(error: CloudTranscriptionError) {
        var policy = TranscriptionFallbackPolicy()
        #expect(policy.decision(for: error, from: .xai, isLocalModelDownloaded: true) == .fallbackToLocal(notice: nil))
    }
}
