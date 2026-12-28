import Foundation

struct OpenRouterTranscriptionConfig: Sendable, Equatable {
    var model: OpenRouterModel = .maiTranscribe
    /// ISO-639-1 code, or nil to let the model detect the language.
    var languageCode: String? = "en"
    /// Only Grok has this option.
    var formatText = true
    var removesFillerWords = true
    var customWords: [String] = []
    var timeout: TimeInterval = 20
    var maxRetryCount = 1
    var retryDelayNanoseconds: UInt64 = 300_000_000
}

enum OpenRouterTranscriberError: Error {
    case missingAPIKey
    case rejectedAPIKey
    case insufficientCredits
    case rateLimited
    case modelUnavailable
    case badRequest
    case serverError
    case network(Error)
    case invalidResponse
    case emptyTranscript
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
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw OpenRouterTranscriberError.missingAPIKey
        }

        let request = Self.makeRequest(
            apiKey: trimmedKey,
            config: config,
            endpoint: endpoint,
            samples: samples
        )

        let text = try await CloudTranscription.text(
            for: request,
            session: session,
            maxRetryCount: config.maxRetryCount,
            retryDelayNanoseconds: config.retryDelayNanoseconds,
            failure: OpenRouterTranscriberError.self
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
        var request = CloudTranscription.uploadRequest(
            endpoint: endpoint,
            apiKey: apiKey,
            fields: fields,
            samples: samples
        )
        request.timeoutInterval = config.timeout
        return request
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

extension OpenRouterTranscriberError: CloudTranscriberError {
    init(httpStatus: Int) {
        switch httpStatus {
        case 401, 403:
            self = .rejectedAPIKey
        case 402:
            self = .insufficientCredits
        case 429:
            self = .rateLimited
        case 404:
            self = .modelUnavailable
        case 408, 500...599:
            self = .serverError
        case 400..<500:
            self = .badRequest
        default:
            self = .invalidResponse
        }
    }

    var userMessage: String {
        switch self {
        case .missingAPIKey:
            return "Add an OpenRouter API key in Settings"
        case .rejectedAPIKey:
            return "OpenRouter API key was rejected"
        case .insufficientCredits:
            return "OpenRouter credits used up"
        case .rateLimited:
            return "OpenRouter rate limit reached"
        case .modelUnavailable:
            return "Model not available in your OpenRouter account"
        case .badRequest:
            return "OpenRouter request was rejected"
        case .serverError:
            return "OpenRouter transcription failed — try again"
        case .network:
            return "OpenRouter transcription failed — check your connection"
        case .invalidResponse:
            return "OpenRouter returned an invalid response"
        case .emptyTranscript:
            return "OpenRouter returned no transcript"
        }
    }

    var needsUserAction: Bool {
        switch self {
        case .missingAPIKey, .rejectedAPIKey, .insufficientCredits, .modelUnavailable, .badRequest:
            return true
        case .rateLimited, .serverError, .network, .invalidResponse, .emptyTranscript:
            return false
        }
    }

    var isRetryable: Bool {
        switch self {
        case .rateLimited, .serverError:
            return true
        case let .network(error):
            return CloudTranscription.isRetryable(networkError: error)
        case .missingAPIKey, .rejectedAPIKey, .insufficientCredits, .modelUnavailable, .badRequest, .invalidResponse, .emptyTranscript:
            return false
        }
    }
}
