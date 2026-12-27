import Foundation
import FluidAudio

actor FluidAudioTranscriber: LocalTranscriber {
    private static let files = ModelFiles.parakeet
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
        Self.files.exist(in: Self.files.directory)
    }

    /// `loadLocal` rather than `load`, which downloads again when loading fails
    /// and would hold up a dictation for minutes.
    func load() async throws {
        guard manager == nil else { return }
        try Self.files.verify(in: Self.files.directory)
        let manager = AsrManager()
        try await manager.loadModels(try AsrModels.loadLocal(from: Self.files.directory, version: .v3))
        self.manager = manager
    }

    func unload() async {
        await manager?.cleanup()
        manager = nil
    }

    func deleteModelFiles() {
        Self.files.delete()
    }

    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await Self.files.download(
            variant: ParakeetEncoderPrecision.int8.rawValue,
            additionalNames: [ModelNames.ASR.vocabularyFile],
            progress: progress
        )
    }
}
