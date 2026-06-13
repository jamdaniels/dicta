import Foundation

enum XAITextCleanerError: Error {
    case rejectedAPIKey
    case rateLimited
    case badRequest
    case serverError
    case network(Error)
    case invalidResponse
    case emptyResponse
}

struct XAITextCleaner: @unchecked Sendable {
    private struct Message: Encodable {
        let role: String
        let content: String
    }

    private struct RequestBody: Encodable {
        let model: String
        let messages: [Message]
        let temperature: Double
        let reasoningEffort: String
        let maxCompletionTokens: Int

        enum CodingKeys: String, CodingKey {
            case model
            case messages
            case temperature
            case reasoningEffort = "reasoning_effort"
            case maxCompletionTokens = "max_completion_tokens"
        }
    }

    private struct ResponseBody: Decodable {
        struct Choice: Decodable {
            struct ResponseMessage: Decodable {
                let content: String?
            }

            let message: ResponseMessage
        }

        let choices: [Choice]
    }

    private let apiKey: String
    private let endpoint: URL
    private let session: URLSession
    private let model: String

    init(
        apiKey: String,
        endpoint: URL = URL(string: "https://api.x.ai/v1/chat/completions")!,
        session: URLSession = .shared,
        model: String = "grok-4.3"
    ) {
        self.apiKey = apiKey
        self.endpoint = endpoint
        self.session = session
        self.model = model
    }

    func clean(_ transcript: String, level: TranscriptionCleanupLevel) async throws -> String {
        guard level != .none else { return transcript }
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let request = try Self.makeRequest(
            apiKey: apiKey,
            endpoint: endpoint,
            model: model,
            transcript: trimmed,
            level: level
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw XAITextCleanerError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw XAITextCleanerError.invalidResponse
        }

        switch http.statusCode {
        case 200..<300:
            let output = try JSONDecoder().decode(ResponseBody.self, from: data)
                .choices
                .first?
                .message
                .content?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !output.isEmpty else {
                throw XAITextCleanerError.emptyResponse
            }
            return output
        case 400:
            throw XAITextCleanerError.badRequest
        case 401, 403:
            throw XAITextCleanerError.rejectedAPIKey
        case 429:
            throw XAITextCleanerError.rateLimited
        case 500...599:
            throw XAITextCleanerError.serverError
        default:
            throw XAITextCleanerError.invalidResponse
        }
    }

    static func makeRequest(
        apiKey: String,
        endpoint: URL,
        model: String = "grok-4.3",
        transcript: String,
        level: TranscriptionCleanupLevel
    ) throws -> URLRequest {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let body = RequestBody(
            model: model,
            messages: [
                Message(role: "system", content: systemPrompt(for: level)),
                Message(role: "user", content: transcript)
            ],
            temperature: 0,
            reasoningEffort: "none",
            maxCompletionTokens: max(256, min(2_048, transcript.count / 2 + 128))
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private static func systemPrompt(for level: TranscriptionCleanupLevel) -> String {
        switch level {
        case .none:
            return "Return the transcript unchanged."
        case .light:
            return """
            You clean up short dictation transcripts.
            Return only the corrected transcript.
            Preserve the speaker's meaning, language, tone, and wording as much as possible.
            Remove filler words and verbal tics such as um, uh, er, ah, and like when they do not add meaning.
            Fix obvious punctuation, casing, spacing, repeated words, repeated false starts, and clear speech-to-text slips.
            Do not remove words when the speaker is explicitly talking about those words, such as discussing the word "like" itself.
            Do not add facts, answer the transcript, summarize it, or explain your edits.
            """
        case .readable:
            return """
            You rewrite short dictation transcripts into polished, readable text.
            Return only the revised transcript.
            Preserve the speaker's meaning, language, intent, and level of formality.
            Remove filler words, verbal tics, repeated words, false starts, and transcript artifacts.
            Correct grammar, punctuation, casing, and obvious speech-to-text mistakes from context.
            Rewrite awkward dictation into natural prose, but do not add facts, answer the transcript, summarize it, or explain your edits.
            """
        }
    }
}
