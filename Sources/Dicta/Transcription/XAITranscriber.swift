import Foundation

struct XAITranscriptionConfig: Sendable, Equatable {
    var languageCode = "en"
    var formatText = true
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
}

struct XAITranscriber: Transcriber, @unchecked Sendable {
    private struct Response: Decodable {
        let text: String
    }

    private let apiKey: String
    private let config: XAITranscriptionConfig
    private let endpoint: URL
    private let session: URLSession

    init(
        apiKey: String,
        config: XAITranscriptionConfig = XAITranscriptionConfig(),
        endpoint: URL = URL(string: "https://api.x.ai/v1/stt")!,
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
            throw XAITranscriberError.missingAPIKey
        }

        let request = Self.makeRequest(
            apiKey: trimmedKey,
            config: config,
            endpoint: endpoint,
            samples: samples
        )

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
            let text = try JSONDecoder().decode(Response.self, from: data)
                .text
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                throw XAITranscriberError.emptyTranscript
            }
            return text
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
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let fields = [
            MultipartField(name: "format", value: config.formatText ? "true" : "false"),
            MultipartField(name: "language", value: config.languageCode),
            MultipartField(name: "filler_words", value: "false")
        ]
        let file = MultipartFile(
            fieldName: "file",
            fileName: "dicta.wav",
            mimeType: "audio/wav",
            data: WAVEncoder.encodeMonoPCM16(samples: samples)
        )
        let multipart = MultipartFormData.build(fields: fields, file: file)
        request.setValue("multipart/form-data; boundary=\(multipart.boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = multipart.data
        return request
    }
}

private extension Data {
    mutating func appendUTF8(_ value: String) {
        append(contentsOf: value.utf8)
    }
}
