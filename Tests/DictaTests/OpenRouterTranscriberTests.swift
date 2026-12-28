import Foundation
import Testing
@testable import Dicta

// Serialized because the URLProtocol mock keeps its handler in a static.
@Suite(.serialized) struct OpenRouterTranscriberTests {
    private let endpoint = URL(string: "https://example.test/transcriptions")!

    @Test func requestCarriesKeyModelLanguageAndZeroRetention() {
        let request = makeRequest(OpenRouterTranscriptionConfig(languageCode: "de"))
        let body = bodyText(request)

        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(body.contains("name=\"model\"\r\n\r\nmicrosoft/mai-transcribe-2.5\r\n"))
        #expect(body.contains("name=\"language\"\r\n\r\nde\r\n"))
        #expect(body.contains("\"zdr\":true"))
        #expect(body.contains("name=\"file\"; filename=\"dicta.wav\""))
        #expect(!body.contains("test-key"))
    }

    @Test func automaticLanguageAndGrokOmitTheirFields() {
        let body = bodyText(makeRequest(OpenRouterTranscriptionConfig(model: .grokSTT, languageCode: nil)))

        #expect(body.contains("x-ai/grok-stt-2.0"))
        #expect(!body.contains("name=\"language\""))
        #expect(!body.contains("zdr"))
        // xAI rejects formatting without a language.
        #expect(body.contains(#"{"options":{"xai":{"filler_words":false,"format":false}}}"#))
    }

    @Test(arguments: [
        (OpenRouterModel.maiTranscribe, #"{"azure":{"enhancedMode":{"modelOptions":{"transcribeStyle":"verbatim"}}}}"#),
        (.grokSTT, #"{"xai":{"filler_words":true,"format":true}}"#),
        (.scribe, #"{"elevenlabs":{"no_verbatim":false,"tag_audio_events":false}}"#)
    ])
    func optionsUseTheNamesOfEachProvider(model: OpenRouterModel, expected: String) {
        let body = bodyText(makeRequest(OpenRouterTranscriptionConfig(
            model: model,
            removesFillerWords: false,
            customWords: ["Zephyrix", "Kasimir Dworzak"]
        )))

        #expect(body.contains("{\"options\":\(expected)"))
        #expect(body.contains("name=\"keyterms[]\"\r\n\r\nZephyrix\r\n"))
        #expect(body.contains("name=\"keyterms[]\"\r\n\r\nKasimir Dworzak\r\n"))
    }

    @Test(arguments: [
        (401, "rejectedAPIKey", 1),
        (402, "insufficientCredits", 1),
        (403, "rejectedAPIKey", 1),
        (404, "modelUnavailable", 1),
        (410, "badRequest", 1),
        (429, "rateLimited", 2),
        (502, "serverError", 2)
    ])
    func httpErrorsMapAndOnlyTransientOnesRetry(status: Int, expected: String, attempts: Int) async {
        let (error, count) = await failure { _ in (status, #"{"error":{}}"#) }
        #expect(error.map { String(describing: $0) } == expected)
        #expect(count == attempts)
    }

    @Test(arguments: [
        (URLError.Code.timedOut, 1),
        (.notConnectedToInternet, 1),
        (.networkConnectionLost, 2)
    ])
    func timeoutAndOfflineGoStraightToFallback(code: URLError.Code, attempts: Int) async {
        let (error, count) = await failure { _ in throw URLError(code) }
        guard case .network = error else {
            Issue.record("Expected network error, got \(String(describing: error))")
            return
        }
        #expect(count == attempts)
    }

    @Test func retryRecoversAndTrimsText() async throws {
        let transcriber = makeTranscriber { attempt in
            attempt == 1 ? (503, "{}") : (200, #"{"text":" hello MAI ","usage":{"seconds":1}}"#)
        }
        #expect(try await transcriber.transcribe(samples: [0, 0.1]).text == "hello MAI")
    }

    private func makeRequest(_ config: OpenRouterTranscriptionConfig) -> URLRequest {
        OpenRouterTranscriber.makeRequest(apiKey: "test-key", config: config, endpoint: endpoint, samples: [0, 0.1])
    }

    private func bodyText(_ request: URLRequest) -> String {
        String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    }

    private func makeTranscriber(
        reply: @escaping @Sendable (Int) throws -> (Int, String)
    ) -> OpenRouterTranscriber {
        OpenRouterURLProtocolMock.attempts = 0
        OpenRouterURLProtocolMock.reply = reply
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OpenRouterURLProtocolMock.self]
        return OpenRouterTranscriber(
            apiKey: "test-key",
            config: OpenRouterTranscriptionConfig(retryDelayNanoseconds: 0),
            endpoint: endpoint,
            session: URLSession(configuration: configuration)
        )
    }

    private func failure(
        reply: @escaping @Sendable (Int) throws -> (Int, String)
    ) async -> (OpenRouterTranscriberError?, Int) {
        let transcriber = makeTranscriber(reply: reply)
        do {
            _ = try await transcriber.transcribe(samples: [0])
            return (nil, OpenRouterURLProtocolMock.attempts)
        } catch {
            return (error as? OpenRouterTranscriberError, OpenRouterURLProtocolMock.attempts)
        }
    }
}

private final class OpenRouterURLProtocolMock: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var attempts = 0
    nonisolated(unsafe) static var reply: (@Sendable (Int) throws -> (Int, String))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.attempts += 1
        do {
            guard let (status, body) = try Self.reply?(Self.attempts) else { throw URLError(.badServerResponse) }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
