import Foundation
import FluidAudio

actor FluidAudioTranscriber: Transcriber {
    private var manager: AsrManager?
    private(set) var modelState: ModelState = .notDownloaded

    func transcribe(samples: [Float]) async throws -> String {
        let manager = try await loadManager()
        var decoderState = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &decoderState)
        return result.text
    }

    func retry() async {
        modelState = .notDownloaded
        manager = nil
    }

    private func loadManager() async throws -> AsrManager {
        if let manager { return manager }
        do {
            modelState = .downloading(progress: nil)
            let models = try await AsrModels.downloadAndLoad(version: .v3)
            let manager = AsrManager()
            try await manager.loadModels(models)
            self.manager = manager
            modelState = .ready
            AppLog.model.info("v3 ASR model ready")
            return manager
        } catch {
            modelState = .failed(String(describing: error))
            AppLog.model.error("model load failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
}
