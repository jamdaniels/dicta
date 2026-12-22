import Foundation

struct OpenRouterTranscriptionConfig: Sendable, Equatable {
    var model: OpenRouterModel = .maiTranscribe
    /// ISO-639-1 code, or nil to let the model detect the language.
    var languageCode: String? = "en"
    var timeout: TimeInterval = 20
    var maxRetryCount = 1
    var retryDelayNanoseconds: UInt64 = 300_000_000
}

enum OpenRouterTranscriberError: Error {
    case missingAPIKey
    case rejectedAPIKey
    case insufficientCredits
    case rateLimited
    case badRequest
    case serverError
    case network(Error)
    case invalidResponse
    case emptyTranscript
}

struct OpenRouterTranscriber: Transcriber {
    private struct Response: Decodable {
        let text: String
    }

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

    func transcribe(samples: [Float]) async throws -> String {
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

        var attempt = 0
        while true {
            do {
                return try await perform(request)
            } catch let error as OpenRouterTranscriberError where error.isRetryable && attempt < config.maxRetryCount {
                attempt += 1
                AppLog.transcription.error("OpenRouter transcription attempt \(attempt, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                try await Task.sleep(nanoseconds: config.retryDelayNanoseconds)
            }
        }
    }

    private func perform(_ request: URLRequest) async throws -> String {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw OpenRouterTranscriberError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterTranscriberError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            AppLog.transcription.error("OpenRouter returned HTTP \(http.statusCode, privacy: .public)")
            throw OpenRouterTranscriberError(httpStatus: http.statusCode)
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw OpenRouterTranscriberError.invalidResponse
        }
        let text = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw OpenRouterTranscriberError.emptyTranscript
        }
        return text
    }

    static func makeRequest(
        apiKey: String,
        config: OpenRouterTranscriptionConfig,
        endpoint: URL,
        samples: [Float]
    ) -> URLRequest {
        var fields = [MultipartField(name: "model", value: config.model.rawValue)]
        if let languageCode = config.languageCode {
            fields.append(MultipartField(name: "language", value: languageCode))
        }
        if config.model.supportsZeroDataRetention {
            fields.append(MultipartField(name: "provider", value: #"{"zdr":true}"#))
        }
        var request = MultipartFormData.wavUploadRequest(
            endpoint: endpoint,
            apiKey: apiKey,
            fields: fields,
            samples: samples
        )
        request.timeoutInterval = config.timeout
        return request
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
        case 400, 404, 413:
            self = .badRequest
        case 500...599:
            self = .serverError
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

    var isAuthFailure: Bool {
        switch self {
        case .missingAPIKey, .rejectedAPIKey, .insufficientCredits:
            return true
        case .rateLimited, .badRequest, .serverError, .network, .invalidResponse, .emptyTranscript:
            return false
        }
    }

    fileprivate var isRetryable: Bool {
        switch self {
        case .rateLimited, .serverError:
            return true
        case let .network(error):
            // Waiting out a second timeout, or retrying while offline, only
            // delays the local fallback.
            let code = (error as? URLError)?.code
            return code != .timedOut && code != .notConnectedToInternet
        case .missingAPIKey, .rejectedAPIKey, .insufficientCredits, .badRequest, .invalidResponse, .emptyTranscript:
            return false
        }
    }
}
