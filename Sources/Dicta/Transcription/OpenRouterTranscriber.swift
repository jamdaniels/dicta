import Foundation

struct OpenRouterTranscriptionConfig: Sendable {
    var model: OpenRouterModel = .maiTranscribe
    /// ISO-639-1 code, or nil to let the model detect the language.
    var languageCode: String? = "en"
    /// Only Grok has this option.
    var formatText = true
    var removesFillerWords = true
    var customWords: [String] = []
    var maxRetryCount = 1
    var retryDelayNanoseconds: UInt64 = 300_000_000
}

struct OpenRouterTranscriber: Transcriber {
    private let apiKey: String
    private let config: OpenRouterTranscriptionConfig
    private let endpoint: URL
    private let session: URLSession

    init(
        apiKey: String,
        config: OpenRouterTranscriptionConfig = OpenRouterTranscriptionConfig(),
        endpoint: URL = URL(string: "https://openrouter.ai/api/v1/audio/transcriptions")!,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey
        self.config = config
        self.endpoint = endpoint
        self.session = session
    }

    func transcribe(samples: [Float]) async throws -> TranscriptionResult {
        guard !apiKey.isEmpty else {
            throw CloudTranscriptionError(.openRouter, .missingAPIKey)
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
            provider: .openRouter
        )
        return TranscriptionResult(text: text)
    }

    static func makeRequest(
        apiKey: String,
        config: OpenRouterTranscriptionConfig,
        endpoint: URL,
        samples: [Float]
    ) -> URLRequest {
        var fields = [(name: "model", value: config.model.rawValue)]
        if let languageCode = config.languageCode {
            fields.append((name: "language", value: languageCode))
        }
        fields += config.customWords.map { (name: "keyterms[]", value: $0) }
        fields.append((name: "provider", value: providerField(config)))
        return CloudTranscription.uploadRequest(
            endpoint: endpoint,
            apiKey: apiKey,
            fields: fields,
            samples: samples
        )
    }

    /// Options without a field of their own at OpenRouter go to the model's
    /// provider under that provider's names.
    private static func providerField(_ config: OpenRouterTranscriptionConfig) -> String {
        let options: [String: Any]
        switch config.model {
        case .maiTranscribe:
            let style = config.removesFillerWords ? "clean" : "verbatim"
            options = ["azure": ["enhancedMode": ["modelOptions": ["transcribeStyle": style]]]]
        case .grokSTT:
            options = ["xai": [
                "format": config.formatText && CloudLanguages.grokFormatsNumbers(in: config.languageCode),
                "filler_words": !config.removesFillerWords
            ]]
        case .scribe:
            // Don't add numbers_format: Scribe then ignores no_verbatim.
            options = ["elevenlabs": ["no_verbatim": config.removesFillerWords, "tag_audio_events": false]]
        }
        var provider: [String: Any] = ["options": options]
        if config.model.supportsZeroDataRetention { provider["zdr"] = true }
        let data = try? JSONSerialization.data(withJSONObject: provider, options: .sortedKeys)
        return String(decoding: data ?? Data("{}".utf8), as: UTF8.self)
    }
}
