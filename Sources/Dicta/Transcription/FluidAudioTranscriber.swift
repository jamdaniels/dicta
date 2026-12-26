import Foundation
import FluidAudio

actor FluidAudioTranscriber: LocalTranscriber {
    /// Kept once it finishes; cleared only when loading fails.
    private var loadTask: Task<AsrManager, Error>?

    func transcribe(samples: [Float]) async throws -> TranscriptionResult {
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
        return TranscriptionResult(text: result.text.trimmingCharacters(in: .whitespacesAndNewlines))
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

    private func loadManager(progress: (@Sendable (Double) -> Void)? = nil) async throws -> AsrManager {
        if let loadTask { return try await loadTask.value }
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
            AppLog.model.info("v3 ASR model ready")
            return manager
        } catch {
            loadTask = nil
            AppLog.model.error("model load failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
}
