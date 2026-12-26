import Foundation
import FluidAudio

actor FluidAudioTranscriber: LocalTranscriber {
    private static let directory = AsrModels.defaultCacheDirectory(for: .v3)
    private var manager: AsrManager?

    func transcribe(samples: [Float]) async throws -> TranscriptionResult {
        guard let manager else { throw LocalModels.ModelError.loadFailed }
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

    func isModelDownloaded() async -> Bool {
        AsrModels.modelsExist(at: Self.directory, version: .v3)
    }

    /// `loadLocal` rather than `load`, which downloads again when loading fails
    /// and would hold up a dictation for minutes.
    func load() async throws {
        guard manager == nil else { return }
        let manager = AsrManager()
        try await manager.loadModels(try AsrModels.loadLocal(from: Self.directory, version: .v3))
        self.manager = manager
    }

    func unload() async {
        await manager?.cleanup()
        manager = nil
    }

    func deleteModelFiles() {
        ModelHub.clearCache(for: .parakeetV3, directory: MLModelConfigurationUtils.defaultModelsDirectory())
    }

    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await ModelHub.download(
            .parakeetV3,
            to: MLModelConfigurationUtils.defaultModelsDirectory(),
            variant: ParakeetEncoderPrecision.int8.rawValue,
            additionalModelNames: [ModelNames.ASR.vocabularyFile],
            // FluidAudio reports the download as the first half of the progress.
            progressHandler: { progress(min(1, $0.fractionCompleted * 2)) }
        )
    }
}
