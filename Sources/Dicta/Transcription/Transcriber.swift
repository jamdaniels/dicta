import Foundation

protocol Transcriber: Sendable {
    func transcribe(samples: [Float]) async throws -> String
    func prepare() async
    func isModelDownloaded() async -> Bool
    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws
}

extension Transcriber {
    func prepare() async {}
    func isModelDownloaded() async -> Bool { true }
    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws {}
}

enum ModelState: Equatable {
    case notDownloaded
    case downloading(progress: Double?)
    case ready
    case failed(String)
}
