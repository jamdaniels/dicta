import Foundation
import FluidAudio

actor FluidAudioTranscriber: Transcriber {
    private var manager: AsrManager?
    private var loadTask: Task<AsrManager, Error>?
    private(set) var modelState: ModelState = .notDownloaded

    func transcribe(samples: [Float]) async throws -> String {
        let manager = try await loadManager()
        // The model rejects clips shorter than its minimum duration; pad with
        // trailing silence so quick utterances still transcribe.
        var padded = samples
        let minimumSamples = ASRConstants.minimumRequiredSamples(forSampleRate: 16_000)
        if padded.count < minimumSamples {
            padded.append(contentsOf: repeatElement(0, count: minimumSamples - padded.count))
        }
        var decoderState = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(padded, decoderState: &decoderState)
        return result.text
    }

    func prepare() async {
        _ = try? await loadManager()
    }

    func isModelDownloaded() async -> Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v3), version: .v3)
    }

    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await loadManager(progress: progress)
    }

    func retry() async {
        loadTask?.cancel()
        loadTask = nil
        manager = nil
        modelState = .notDownloaded
    }

    private func loadManager(progress: (@Sendable (Double) -> Void)? = nil) async throws -> AsrManager {
        if let manager { return manager }
        if let loadTask { return try await loadTask.value }
        modelState = .downloading(progress: nil)
        let task = Task<AsrManager, Error> {
            let models = try await AsrModels.downloadAndLoad(version: .v3) { snapshot in
                progress?(snapshot.fractionCompleted)
            }
            let manager = AsrManager()
            try await manager.loadModels(models)
            return manager
        }
        loadTask = task
        do {
            let manager = try await task.value
            self.manager = manager
            modelState = .ready
            AppLog.model.info("v3 ASR model ready")
            return manager
        } catch {
            loadTask = nil
            modelState = .failed(String(describing: error))
            AppLog.model.error("model load failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
}
