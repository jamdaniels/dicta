import Foundation

struct TranscriptionResult: Sendable, Equatable {
    var text: String
    var rawText: String?
}

protocol Transcriber: Sendable {
    /// The text comes back trimmed.
    func transcribe(samples: [Float]) async throws -> TranscriptionResult
}

/// A transcriber whose model is downloaded once and then runs on this Mac.
protocol LocalTranscriber: Transcriber {
    /// Loads the model ahead of the first dictation.
    func prepare() async
    func isModelDownloaded() async -> Bool
    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws
}

enum ModelState: Equatable {
    case notDownloaded
    case downloading(progress: Double?)
    case ready
    case failed(String)
}
