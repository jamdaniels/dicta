import Foundation
import FluidAudio

/// Runs Cohere Transcribe 2 Nano on the Neural Engine through FluidAudio.
actor CohereTranscriber: LocalTranscriber {
    /// Languages the model supports, by ISO-639-1 code.
    static let languages = CohereAsrConfig.Language.allCases.map { (code: $0.rawValue, name: $0.englishName) }

    private let files: ModelFiles
    private let pipeline = CoherePipeline()
    private var language: CohereAsrConfig.Language?
    private var transcriptMode = CohereAsrConfig.TranscriptMode.clean
    private var models: CoherePipeline.LoadedModels?

    init(files: ModelFiles = .cohere) {
        self.files = files
    }

    /// Unknown or empty codes mean automatic detection.
    func configure(languageCode: String, removesFillerWords: Bool) {
        language = CohereAsrConfig.Language(rawValue: languageCode)
        transcriptMode = removesFillerWords ? .clean : .verbatim
    }

    func transcribe(samples: [Float]) async throws -> TranscriptionResult {
        let language = language
        guard let models else { throw LocalModels.ModelError.loadFailed }
        let result = try await pipeline.transcribeLong(
            audio: samples,
            models: models,
            language: language,
            transcriptMode: transcriptMode,
            // Past 35 s, FluidAudio's default overlapping windows can repeat a
            // passage where they are joined, so cut at pauses instead. Its own
            // default already does that, tuned, for Japanese and Chinese.
            chunking: language?.writesWithoutSpaces == true ? .automatic : .pauseAligned(maxSeconds: CohereAsrConfig.maxAudioSeconds),
            // Same text, about 30% faster past 35 s; a third adds little.
            maxConcurrency: 2
        )
        return Self.result(text: result.text, cappedWindows: result.cappedWindows)
    }

    /// A capped window lost its end.
    static func result(text: String, cappedWindows: Int) -> TranscriptionResult {
        if cappedWindows > 0 {
            AppLog.model.error("Cohere output was cut off in \(cappedWindows, privacy: .public) window(s)")
        }
        return TranscriptionResult(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            notice: cappedWindows > 0 ? "Some words may be missing" : nil
        )
    }

    func isModelDownloaded() async -> Bool {
        files.exist(in: files.directory)
    }

    func load() async throws {
        guard models == nil else { return }
        let directory = files.directory
        try files.verify(in: directory)
        models = try await CoherePipeline.loadModels(
            encoderDir: directory,
            decoderDir: directory,
            vocabDir: directory,
            model: .transcribe2Nano,
            wordTimestamps: false
        )
    }

    func unload() {
        models = nil
    }

    func deleteModelFiles() {
        files.delete()
    }

    func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws {
        // "base" leaves out the word timestamp files, which dictation doesn't need.
        try await files.download(variant: "base", progress: progress)
    }
}
