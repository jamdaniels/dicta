import Foundation

struct XAITranscriptionConfig: Sendable {
    /// Nil lets the model detect the language.
    var languageCode: String? = "en"
    /// Only has an effect in the languages Grok can format.
    var formatText = true
    var removesFillerWords = true
    var customWords: [String] = []
    var cleanupLevel: TranscriptionCleanupLevel = .none
    var maxRetryCount = 2
    var retryDelayNanoseconds: UInt64 = 300_000_000
}

struct XAITranscriber: Transcriber {
    private let apiKey: String
    private let config: XAITranscriptionConfig
    private let endpoint: URL
    private let cleanupEndpoint: URL
    private let session: URLSession

    init(
        apiKey: String,
        config: XAITranscriptionConfig = XAITranscriptionConfig(),
        endpoint: URL = URL(string: "https://api.x.ai/v1/stt")!,
        cleanupEndpoint: URL = URL(string: "https://api.x.ai/v1/chat/completions")!,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey
        self.config = config
        self.endpoint = endpoint
        self.cleanupEndpoint = cleanupEndpoint
        self.session = session
    }

    func transcribe(samples: [Float]) async throws -> TranscriptionResult {
        guard !apiKey.isEmpty else {
            throw CloudTranscriptionError(.xai, .missingAPIKey)
        }

        let request = Self.makeRequest(
            apiKey: apiKey,
            config: config,
            endpoint: endpoint,
            samples: samples
        )

        let text = try await CloudTranscription.text(
            for: request,
            session: session,
            maxRetryCount: config.maxRetryCount,
            retryDelayNanoseconds: config.retryDelayNanoseconds,
            provider: .xai
        )
        return await cleanedResultOrOriginal(text)
    }

    static func makeRequest(
        apiKey: String,
        config: XAITranscriptionConfig,
        endpoint: URL,
        samples: [Float]
    ) -> URLRequest {
        // xAI rejects formatting without a language.
        let formats = config.formatText && CloudLanguages.grokFormatsNumbers(in: config.languageCode)
        var fields = [
            (name: "format", value: formats ? "true" : "false"),
            (name: "filler_words", value: config.removesFillerWords ? "false" : "true")
        ]
        if let languageCode = config.languageCode {
            fields.append((name: "language", value: languageCode))
        }
        fields += config.customWords.map { (name: "keyterm", value: $0) }
        return CloudTranscription.uploadRequest(
            endpoint: endpoint,
            apiKey: apiKey,
            fields: fields,
            samples: samples
        )
    }

    private func cleanedResultOrOriginal(_ text: String) async -> TranscriptionResult {
        guard config.cleanupLevel != .none else {
            return TranscriptionResult(text: text)
        }
        do {
            let cleaner = XAITextCleaner(
                apiKey: apiKey,
                endpoint: cleanupEndpoint,
                session: session
            )
            return TranscriptionResult(
                text: try await cleaner.clean(text, level: config.cleanupLevel),
                rawText: text
            )
        } catch {
            AppLog.transcription.error("xAI cleanup failed: \(String(describing: error), privacy: .public)")
            return TranscriptionResult(text: text, notice: "Cleanup failed, original text used")
        }
    }
}
