import Foundation

protocol Transcriber: Sendable {
    func transcribe(samples: [Float]) async throws -> String
}

enum ModelState: Equatable {
    case notDownloaded
    case downloading(progress: Double?)
    case ready
    case failed(String)
}
