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

struct MultipartField: Equatable {
    let name: String
    let value: String
}

struct MultipartFile {
    let fieldName: String
    let fileName: String
    let mimeType: String
    let data: Data
}

struct MultipartBody {
    let boundary: String
    let data: Data
}

enum MultipartFormData {
    static func build(
        fields: [MultipartField],
        file: MultipartFile,
        boundary: String = "Dicta-\(UUID().uuidString)"
    ) -> MultipartBody {
        var data = Data()
        for field in fields {
            data.appendUTF8("--\(boundary)\r\n")
            data.appendUTF8("Content-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n")
            data.appendUTF8("\(field.value)\r\n")
        }
        data.appendUTF8("--\(boundary)\r\n")
        data.appendUTF8("Content-Disposition: form-data; name=\"\(file.fieldName)\"; filename=\"\(file.fileName)\"\r\n")
        data.appendUTF8("Content-Type: \(file.mimeType)\r\n\r\n")
        data.append(file.data)
        data.appendUTF8("\r\n--\(boundary)--\r\n")
        return MultipartBody(boundary: boundary, data: data)
    }

    /// An authenticated POST that uploads `samples` as a WAV file.
    static func wavUploadRequest(
        endpoint: URL,
        apiKey: String,
        fields: [MultipartField],
        samples: [Float]
    ) -> URLRequest {
        let file = MultipartFile(
            fieldName: "file",
            fileName: "dicta.wav",
            mimeType: "audio/wav",
            data: WAVEncoder.encodeMonoPCM16(samples: samples)
        )
        let multipart = build(fields: fields, file: file)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("multipart/form-data; boundary=\(multipart.boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = multipart.data
        return request
    }
}

struct XAITranscriber: Transcriber, @unchecked Sendable {
    private struct Response: Decodable {
        let text: String
    }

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

    func transcribe(samples: [Float]) async throws -> String {
        try await transcribeResult(samples: samples).text
    }

    func transcribeResult(samples: [Float]) async throws -> TranscriptionResult {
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

        for attempt in 0...config.maxRetryCount {
            do {
                return try await performTranscriptionRequest(request)
            } catch let error as XAITranscriberError where error.isRetryable && attempt < config.maxRetryCount {
                AppLog.transcription.error("xAI transcription attempt \(attempt + 1, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                if config.retryDelayNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: config.retryDelayNanoseconds)
                }
            }
        }

        throw XAITranscriberError.invalidResponse
    }

    private func performTranscriptionRequest(_ request: URLRequest) async throws -> TranscriptionResult {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw XAITranscriberError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw XAITranscriberError.invalidResponse
        }

        switch http.statusCode {
        case 200..<300:
            let text: String
            do {
                text = try JSONDecoder().decode(Response.self, from: data)
                    .text
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                throw XAITranscriberError.invalidResponse
            }
            guard !text.isEmpty else {
                throw XAITranscriberError.emptyTranscript
            }
            return await cleanedResultOrOriginal(text)
        case 400:
            throw XAITranscriberError.badRequest
        case 401, 403:
            throw XAITranscriberError.rejectedAPIKey
        case 429:
            throw XAITranscriberError.rateLimited
        case 500...599:
            throw XAITranscriberError.serverError
        default:
            throw XAITranscriberError.invalidResponse
        }
    }

    static func makeRequest(
        apiKey: String,
        config: XAITranscriptionConfig,
        endpoint: URL,
        samples: [Float]
    ) -> URLRequest {
        let fields = [
            MultipartField(name: "format", value: config.formatText ? "true" : "false"),
            MultipartField(name: "language", value: config.languageCode),
            MultipartField(name: "filler_words", value: "false")
        ]
        return MultipartFormData.wavUploadRequest(endpoint: endpoint, apiKey: apiKey, fields: fields, samples: samples)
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
}

private extension XAITranscriberError {
    var isRetryable: Bool {
        switch self {
        case .network, .rateLimited, .serverError, .invalidResponse:
            return true
        case .missingAPIKey, .rejectedAPIKey, .badRequest, .emptyTranscript:
            return false
        }
    }
}

private extension Data {
    mutating func appendUTF8(_ value: String) {
        append(contentsOf: value.utf8)
    }
}
