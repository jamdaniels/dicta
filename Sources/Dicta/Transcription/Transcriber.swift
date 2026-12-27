import Foundation

struct TranscriptionResult: Sendable, Equatable {
    var text: String
    var rawText: String?
    /// Something about the text the user should know, shown after inserting it.
    var notice: String?
}

protocol Transcriber: Sendable {
    /// The text comes back trimmed.
    func transcribe(samples: [Float]) async throws -> TranscriptionResult
}

/// A transcriber whose model is downloaded once and then runs on this Mac.
protocol LocalTranscriber: Transcriber {
    func isModelDownloaded() async -> Bool
    /// Loads the downloaded model into memory; must happen before transcribing.
    func load() async throws
    func unload() async
    func deleteModelFiles() async
    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws
}

enum ModelState: Equatable {
    case notDownloaded
    case downloading(progress: Double?)
    case ready
    case failed(String)
}
