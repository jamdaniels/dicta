import Foundation

struct XAITranscriptionConfig: Sendable, Equatable {
    var languageCode = "en"
    var formatText = true
    var cleanupLevel: TranscriptionCleanupLevel = .none
    var maxRetryCount = 2
    var retryDelayNanoseconds: UInt64 = 300_000_000
}

enum XAITranscriberError: Error {
    case missingAPIKey
    case rejectedAPIKey
    case rateLimited
    case badRequest
    case serverError
    case network(Error)
    case invalidResponse
    case emptyTranscript
}

struct XAITranscriber: Transcriber, @unchecked Sendable {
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
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw XAITranscriberError.missingAPIKey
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
            failure: XAITranscriberError.self
        )
        return await cleanedResultOrOriginal(text)
    }

    static func makeRequest(
        apiKey: String,
        config: XAITranscriptionConfig,
        endpoint: URL,
        samples: [Float]
    ) -> URLRequest {
        let fields = [
            (name: "format", value: config.formatText ? "true" : "false"),
            (name: "language", value: config.languageCode),
            (name: "filler_words", value: "false")
        ]
        return CloudTranscription.uploadRequest(endpoint: endpoint, apiKey: apiKey, fields: fields, samples: samples)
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
            return TranscriptionResult(text: text)
        }
    }
}

extension XAITranscriberError: CloudTranscriberError {
    init(httpStatus: Int) {
        switch httpStatus {
        case 400:
            self = .badRequest
        case 401, 403:
            self = .rejectedAPIKey
        case 429:
            self = .rateLimited
        case 500...599:
            self = .serverError
        default:
            self = .invalidResponse
        }
    }

    var userMessage: String {
        switch self {
        case .missingAPIKey:
            return "Add an xAI API key in Settings"
        case .rejectedAPIKey:
            return "xAI API key was rejected"
        case .rateLimited:
            return "xAI rate limit or quota reached"
        case .badRequest:
            return "xAI request was rejected"
        case .serverError:
            return "xAI transcription failed — try again"
        case .network:
            return "xAI transcription failed — check your connection"
        case .invalidResponse:
            return "xAI returned an invalid response"
        case .emptyTranscript:
            return "xAI returned no transcript"
        }
    }

    var isAuthFailure: Bool {
        switch self {
        case .missingAPIKey, .rejectedAPIKey:
            return true
        case .rateLimited, .badRequest, .serverError, .network, .invalidResponse, .emptyTranscript:
            return false
        }
    }

    var isRetryable: Bool {
        switch self {
        case .network, .rateLimited, .serverError, .invalidResponse:
            return true
        case .missingAPIKey, .rejectedAPIKey, .badRequest, .emptyTranscript:
            return false
        }
    }
}
