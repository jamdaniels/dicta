import Foundation

/// Errors from transcribers that call a cloud API.
protocol CloudTranscriberError: Error {
    static var invalidResponse: Self { get }
    static var emptyTranscript: Self { get }
    static func network(_ error: Error) -> Self
    /// For a status outside 200..<300.
    init(httpStatus: Int)

    /// Short explanation shown to the user, without a trailing period.
    var userMessage: String { get }

    /// True for failures that last until the user does something (key missing
    /// or rejected, no credits, model no longer offered), as opposed to
    /// transient network/service problems.
    var needsUserAction: Bool { get }

    /// True when sending the same request again may work.
    var isRetryable: Bool { get }
}

/// What the cloud transcribers have in common: upload a WAV, get text back.
enum CloudTranscription {
    private struct Response: Decodable {
        let text: String
    }

    /// Sends a transcription request, retrying transient failures, and returns
    /// the trimmed, non-empty text.
    static func text<Failure: CloudTranscriberError>(
        for request: URLRequest,
        session: URLSession,
        maxRetryCount: Int,
        retryDelayNanoseconds: UInt64,
        failure: Failure.Type
    ) async throws -> String {
        var attempt = 0
        while true {
            do {
                let data = try await send(request, session: session, failure: failure)
                guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
                    throw Failure.invalidResponse
                }
                let text = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw Failure.emptyTranscript }
                return text
            } catch let error as Failure where error.isRetryable && attempt < maxRetryCount {
                attempt += 1
                AppLog.transcription.error("\(request.url?.host ?? "", privacy: .public) transcription attempt \(attempt, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                try await Task.sleep(nanoseconds: retryDelayNanoseconds)
            }
        }
    }

    /// Waiting out a second timeout, or retrying while offline, only delays
    /// the local fallback.
    static func isRetryable(networkError error: Error) -> Bool {
        let code = (error as? URLError)?.code
        return code != .timedOut && code != .notConnectedToInternet
    }

    static func send<Failure: CloudTranscriberError>(
        _ request: URLRequest,
        session: URLSession,
        failure: Failure.Type
    ) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Failure.network(error)
        }
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            AppLog.transcription.error("\(request.url?.host ?? "", privacy: .public) returned HTTP \(http.statusCode, privacy: .public)")
            throw Failure(httpStatus: http.statusCode)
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
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }
}
