import Foundation

/// Decides what to do when a cloud transcriber fails mid-dictation.
/// Falling back to the local model is only acceptable when the model is
/// already on disk — kicking off a multi-hundred-megabyte download inside a
/// dictation would hang the "transcribing" pill for minutes.
struct TranscriptionFallbackPolicy {
    enum Decision: Equatable {
        /// Transcribe with the on-device model. `notice` is a problem that
        /// won't go away by itself, so the user needs to know about it even
        /// though this dictation still succeeds.
        case fallbackToLocal(notice: String?)
        /// Surface the cloud error to the user; the local model can't take over
        /// without downloading first.
        case fail
    }

    /// The problem the user was last told about, so that it isn't repeated
    /// with every dictation.
    private var announced: [TranscriptionProvider: String] = [:]

    mutating func decision(
        for error: any Error,
        from provider: TranscriptionProvider,
        isLocalModelDownloaded: Bool
    ) -> Decision {
        guard isLocalModelDownloaded else { return .fail }
        guard let problem = Self.lastingProblem(error), announced[provider] != problem else {
            return .fallbackToLocal(notice: nil)
        }
        announced[provider] = problem
        return .fallbackToLocal(notice: problem)
    }

    /// The provider works again or has a new key, so a later problem is news.
    mutating func reset(_ provider: TranscriptionProvider) {
        announced[provider] = nil
    }

    private static func lastingProblem(_ error: any Error) -> String? {
        if error is APIKeyStore.StoreError { return APIKeyStore.unreadableMessage }
        guard let error = error as? any CloudTranscriberError, error.needsUserAction else { return nil }
        return error.userMessage
    }
}
