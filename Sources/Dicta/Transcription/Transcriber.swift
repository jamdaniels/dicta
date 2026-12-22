import Foundation

struct TranscriptionResult: Sendable, Equatable {
    var text: String
    var rawText: String?

    func trimmingCharacters(in set: CharacterSet) -> TranscriptionResult {
        TranscriptionResult(
            text: text.trimmingCharacters(in: set),
            rawText: rawText?.trimmingCharacters(in: set)
        )
    }
}

protocol Transcriber: Sendable {
    func transcribe(samples: [Float]) async throws -> String
    func transcribeResult(samples: [Float]) async throws -> TranscriptionResult
    func prepare() async
    func isModelDownloaded() async -> Bool
    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws
}

extension Transcriber {
    func transcribeResult(samples: [Float]) async throws -> TranscriptionResult {
        TranscriptionResult(text: try await transcribe(samples: samples))
    }

    func prepare() async {}
    func isModelDownloaded() async -> Bool { true }
    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws {}
}

/// Errors from transcribers that call a cloud API.
protocol CloudTranscriberError: Error {
    /// Short explanation shown to the user, without a trailing period.
    var userMessage: String { get }

    /// True for failures the user must fix (key missing or rejected, no
    /// credits), as opposed to transient network/service problems.
    var isAuthFailure: Bool { get }
}

enum ModelState: Equatable {
    case notDownloaded
    case downloading(progress: Double?)
    case ready
    case failed(String)
}
