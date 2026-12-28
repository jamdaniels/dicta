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

/// Whether the selected provider can transcribe.
enum ModelState: Equatable {
    case notDownloaded
    case missingAPIKey
    case downloading(progress: Double)
    /// Starting a download, or loading the model.
    case preparing
    case ready
    case failed(String)

    /// Nothing changes until the user does something in Settings.
    var needsUserAction: Bool {
        switch self {
        case .notDownloaded, .missingAPIKey, .failed: return true
        case .downloading, .preparing, .ready: return false
        }
    }
}
