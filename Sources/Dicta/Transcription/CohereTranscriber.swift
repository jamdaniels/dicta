import Foundation
import FluidAudio

/// Runs Cohere Transcribe 2 Nano on the Neural Engine through FluidAudio.
actor CohereTranscriber: LocalTranscriber {
    /// Languages the model supports, by ISO-639-1 code.
    static let languages = CohereAsrConfig.Language.allCases.map { (code: $0.rawValue, name: $0.englishName) }

    private static let repo = CohereAsrConfig.Model.transcribe2Nano.repo
    /// "base" leaves out the word timestamp files, which dictation doesn't need.
    private static let variant = "base"
    private static let requiredFiles = ModelNames.CohereTranscribe.requiredModelsNanoWithWordTimestamps.subtracting([
        ModelNames.CohereTranscribe.alignmentHeadCompiledFile,
        ModelNames.CohereTranscribe.alignmentTokenizer,
    ])
    private static var modelDirectory: URL {
        MLModelConfigurationUtils.defaultModelsDirectory(for: repo)
    }

    private let pipeline = CoherePipeline()
    private var language: CohereAsrConfig.Language?
    /// Kept once it finishes; cleared only when loading fails.
    private var loadTask: Task<CoherePipeline.LoadedModels, Error>?

    /// Unknown or empty codes mean automatic detection.
    func setLanguage(code: String) {
        language = CohereAsrConfig.Language(rawValue: code)
    }

    func transcribe(samples: [Float]) async throws -> TranscriptionResult {
        let language = language
        let models = try await loadModels()
        let result = try await pipeline.transcribeLong(
            audio: samples,
            models: models,
            language: language,
            transcriptMode: .clean,
            // Past 35 s, FluidAudio's default overlapping windows can repeat a
            // passage where they are joined, so cut at pauses instead. Its own
            // default already does that, tuned, for Japanese and Chinese.
            chunking: language?.writesWithoutSpaces == true ? .automatic : .pauseAligned(maxSeconds: CohereAsrConfig.maxAudioSeconds),
            // Same text, about 30% faster past 35 s; a third adds little.
            maxConcurrency: 2
        )
        if result.cappedWindows > 0 {
            AppLog.model.error("Cohere output was cut off in \(result.cappedWindows, privacy: .public) window(s)")
        }
        return TranscriptionResult(text: result.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func prepare() async {
        _ = try? await loadModels()
    }

    func isModelDownloaded() async -> Bool {
        // FluidAudio only gives a file its final name once it is complete, but
        // an interrupted download can leave a partly filled bundle.
        let paths = Self.requiredFiles.flatMap { file in
            file.hasSuffix(".mlmodelc")
                ? ["coremldata.bin", "model.mil", "weights/weight.bin"].map { "\(file)/\($0)" }
                : [file]
        }
        return paths.allSatisfy {
            FileManager.default.fileExists(atPath: Self.modelDirectory.appendingPathComponent($0).path)
        }
    }

    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await loadModels(progress: progress)
    }

    private func loadModels(
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> CoherePipeline.LoadedModels {
        if let loadTask { return try await loadTask.value }
        let task = Task<CoherePipeline.LoadedModels, Error> {
            try await ModelHub.loadWithRecovery(
                Self.repo,
                directory: MLModelConfigurationUtils.defaultModelsDirectory(),
                requiredFiles: Self.requiredFiles,
                variant: Self.variant,
                // FluidAudio reports the download as the first half of the progress.
                progressHandler: { progress?(min(1, $0.fractionCompleted * 2)) }
            ) {
                try await CoherePipeline.loadModels(
                    encoderDir: Self.modelDirectory,
                    decoderDir: Self.modelDirectory,
                    vocabDir: Self.modelDirectory,
                    model: .transcribe2Nano,
                    wordTimestamps: false
                )
            }
        }
        loadTask = task
        do {
            let models = try await task.value
            AppLog.model.info("Cohere ASR model ready")
            return models
        } catch {
            loadTask = nil
            AppLog.model.error("Cohere model load failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
}
