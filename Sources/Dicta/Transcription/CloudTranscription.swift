import Foundation

/// Errors from transcribers that call a cloud API.
struct CloudTranscriptionError: Error {
    enum Kind {
        case missingAPIKey
        case rejectedAPIKey
        case insufficientCredits
        case rateLimited
        case modelUnavailable
        case badRequest
        case serverError
        case network(any Error)
        case invalidResponse
        case emptyTranscript
    }

    let provider: TranscriptionProvider
    let kind: Kind

    init(_ provider: TranscriptionProvider, _ kind: Kind) {
        self.provider = provider
        self.kind = kind
    }

    init(_ provider: TranscriptionProvider, httpStatus: Int) {
        self.provider = provider
        switch (provider, httpStatus) {
        case (_, 401), (_, 403):
            kind = .rejectedAPIKey
        case (.openRouter, 402):
            kind = .insufficientCredits
        case (.openRouter, 404):
            kind = .modelUnavailable
        case (_, 429):
            kind = .rateLimited
        case (_, 408), (_, 500...599):
            kind = .serverError
        case (_, 400..<500):
            kind = .badRequest
        default:
            kind = .invalidResponse
        }
    }

    /// Short explanation shown to the user, without a trailing period.
    var userMessage: String {
        switch kind {
        case .missingAPIKey:
            return "Add an \(provider.displayName) API key in Settings"
        case .rejectedAPIKey:
            return "\(provider.displayName) API key was rejected"
        case .insufficientCredits:
            return "OpenRouter credits used up"
        case .rateLimited:
            return provider == .xai ? "xAI rate limit or quota reached" : "\(provider.displayName) rate limit reached"
        case .modelUnavailable:
            return "Model not available in your OpenRouter account"
        case .badRequest:
            return "\(provider.displayName) request was rejected"
        case .serverError:
            return "\(provider.displayName) transcription failed — try again"
        case .network:
            return "\(provider.displayName) transcription failed — check your connection"
        case .invalidResponse:
            return "\(provider.displayName) returned an invalid response"
        case .emptyTranscript:
            return "\(provider.displayName) returned no transcript"
        }
    }

    /// True for failures that last until the user does something (key missing
    /// or rejected, no credits, model no longer offered), as opposed to
    /// transient network/service problems.
    var needsUserAction: Bool {
        switch kind {
        case .missingAPIKey, .rejectedAPIKey, .insufficientCredits, .modelUnavailable, .badRequest:
            return true
        case .rateLimited, .serverError, .network, .invalidResponse, .emptyTranscript:
            return false
        }
    }

    /// True when sending the same request again may work.
    var isRetryable: Bool {
        switch kind {
        case .rateLimited, .serverError:
            return true
        case let .network(error):
            let code = (error as? URLError)?.code
            // Waiting out a second timeout, or retrying while offline, only delays
            // the local fallback.
            return code != .timedOut && code != .notConnectedToInternet
        case .missingAPIKey, .rejectedAPIKey, .insufficientCredits, .modelUnavailable, .badRequest, .invalidResponse, .emptyTranscript:
            return false
        }
    }
}

/// What the cloud transcribers have in common: upload a WAV, get text back.
enum CloudTranscription {
    private static let requestTimeout: TimeInterval = 20

    private struct Response: Decodable {
        let text: String
    }

    /// Sends a transcription request, retrying transient failures, and returns
    /// the trimmed, non-empty text.
    static func text(
        for request: URLRequest,
        session: URLSession,
        maxRetryCount: Int,
        retryDelayNanoseconds: UInt64,
        provider: TranscriptionProvider
    ) async throws -> String {
        var attempt = 0
        while true {
            do {
                let data = try await send(request, session: session, provider: provider)
                guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
                    throw CloudTranscriptionError(provider, .invalidResponse)
                }
                let text = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw CloudTranscriptionError(provider, .emptyTranscript) }
                return text
            } catch let error as CloudTranscriptionError where error.isRetryable && attempt < maxRetryCount {
                attempt += 1
                AppLog.transcription.error("\(request.url?.host ?? "", privacy: .public) transcription attempt \(attempt, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                try await Task.sleep(nanoseconds: retryDelayNanoseconds)
            }
        }
    }

    static func send(
        _ request: URLRequest,
        session: URLSession,
        provider: TranscriptionProvider
    ) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw CloudTranscriptionError(provider, .network(error))
        }
        guard let http = response as? HTTPURLResponse else {
            throw CloudTranscriptionError(provider, .invalidResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            AppLog.transcription.error("\(request.url?.host ?? "", privacy: .public) returned HTTP \(http.statusCode, privacy: .public)")
            throw CloudTranscriptionError(provider, httpStatus: http.statusCode)
        }
        return data
    }

    /// An authenticated multipart POST that uploads `samples` as a WAV file.
    static func uploadRequest(
        endpoint: URL,
        apiKey: String,
        fields: [(name: String, value: String)],
        samples: [Float]
    ) -> URLRequest {
        let boundary = "Dicta-\(UUID().uuidString)"
        var body = Data()
        for field in fields {
            body.appendUTF8("--\(boundary)\r\n")
            body.appendUTF8("Content-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n")
            body.appendUTF8("\(field.value)\r\n")
        }
        body.appendUTF8("--\(boundary)\r\n")
        body.appendUTF8("Content-Disposition: form-data; name=\"file\"; filename=\"dicta.wav\"\r\n")
        body.appendUTF8("Content-Type: audio/wav\r\n\r\n")
        body.append(WAVEncoder.encodeMonoPCM16(samples: samples))
        body.appendUTF8("\r\n--\(boundary)--\r\n")

        return postRequest(
            endpoint: endpoint,
            apiKey: apiKey,
            contentType: "multipart/form-data; boundary=\(boundary)",
            body: body
        )
    }

    /// An authenticated POST that expects JSON back.
    static func postRequest(endpoint: URL, apiKey: String, contentType: String, body: Data) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }
}
