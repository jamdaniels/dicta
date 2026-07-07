import Foundation

/// Decides what to do when the cloud (xAI) transcriber fails mid-dictation.
/// Falling back to the local model is only acceptable when the model is
/// already on disk — kicking off a multi-hundred-megabyte download inside a
/// dictation would hang the "transcribing" pill for minutes.
struct TranscriptionFallbackPolicy {
    enum Decision: Equatable {
        /// Transcribe with the on-device model. `surfaceKeyIssue` is true when
        /// the failure was an API-key problem the user needs to know about
        /// even though this dictation still succeeds.
        case fallbackToLocal(surfaceKeyIssue: Bool)
        /// Surface the xAI error to the user; the local model can't take over
        /// without downloading first.
        case fail
    }

    func decision(isAuthFailure: Bool, isLocalModelDownloaded: Bool) -> Decision {
        guard isLocalModelDownloaded else { return .fail }
        return .fallbackToLocal(surfaceKeyIssue: isAuthFailure)
    }
}
