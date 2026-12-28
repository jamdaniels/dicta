import Foundation
import Testing
@testable import Dicta

@Suite(.serialized) struct XAITranscriberTests {
    @Test func pcm16EncodingClampsAndUsesLittleEndian() {
        let data = PCM16Encoder.encode(samples: [-2, -0.5, 0, 0.5, 2])

        #expect(data.count == 10)
        #expect(int16(at: 0, in: data) == Int16.min)
        #expect(int16(at: 2, in: data) == -16_384)
        #expect(int16(at: 4, in: data) == 0)
        #expect(int16(at: 6, in: data) == 16_384)
        #expect(int16(at: 8, in: data) == Int16.max)
    }

    @Test func wavEncodingIncludesPCMHeaderAndSamples() {
        let data = WAVEncoder.encodeMonoPCM16(samples: [0, 1], sampleRate: 16_000)

        #expect(String(data: data.prefix(4), encoding: .ascii) == "RIFF")
        #expect(String(data: data[8..<12], encoding: .ascii) == "WAVE")
        #expect(String(data: data[36..<40], encoding: .ascii) == "data")
        #expect(data[24..<28].elementsEqual([0x80, 0x3E, 0, 0])) // 16 kHz
        #expect(data.count == 48)
        #expect(int16(at: 44, in: data) == 0)
        #expect(int16(at: 46, in: data) == Int16.max)
    }

    @Test func requestBuilderAddsHeadersAndMultipartBody() {
        let request = XAITranscriber.makeRequest(
            apiKey: "test-key",
            config: XAITranscriptionConfig(languageCode: "de", formatText: false),
            endpoint: URL(string: "https://example.test/stt")!,
            samples: [0, 0.1, 0.2]
        )
        let data = request.httpBody ?? Data()
        let body = String(decoding: data, as: UTF8.self)
        let contentType = request.value(forHTTPHeaderField: "Content-Type") ?? ""
        let boundary = contentType.replacingOccurrences(of: "multipart/form-data; boundary=", with: "")
        var ending = WAVEncoder.encodeMonoPCM16(samples: [0, 0.1, 0.2], sampleRate: 16_000)
        ending.appendUTF8("\r\n--\(boundary)--\r\n")

        #expect(request.url?.absoluteString == "https://example.test/stt")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(contentType.hasPrefix("multipart/form-data; boundary="))
        #expect(body.hasPrefix("--\(boundary)\r\n"))
        #expect(data.suffix(ending.count) == ending)
        #expect(body.contains("name=\"format\"\r\n\r\nfalse"))
        #expect(body.contains("name=\"language\"\r\n\r\nde"))
        #expect(body.contains("name=\"filler_words\"\r\n\r\nfalse"))
        #expect(!body.contains("test-key"))
        if let fileRange = body.range(of: "name=\"file\""), let languageRange = body.range(of: "name=\"language\"") {
            #expect(fileRange.lowerBound > languageRange.lowerBound)
        } else {
            Issue.record("Expected multipart language and file fields")
        }
    }

    @Test func optionsReachTheRequest() {
        func body(_ config: XAITranscriptionConfig) -> String {
            let request = XAITranscriber.makeRequest(
                apiKey: "test-key",
                config: config,
                endpoint: URL(string: "https://example.test/stt")!,
                samples: [0]
            )
            return String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        }

        let custom = body(XAITranscriptionConfig(removesFillerWords: false, customWords: ["Zephyrix", "Dicta"]))
        #expect(custom.contains("name=\"filler_words\"\r\n\r\ntrue"))
        #expect(custom.contains("name=\"format\"\r\n\r\ntrue"))
        #expect(custom.components(separatedBy: "name=\"keyterm\"").count == 3)

        // xAI rejects formatting without a language.
        let automatic = body(XAITranscriptionConfig(languageCode: nil))
        #expect(automatic.contains("name=\"format\"\r\n\r\nfalse"))
        #expect(!automatic.contains("name=\"language\""))
    }

    @Test func textCleanerRequestUsesGrokWithoutDeprecatedSearchOrReasoning() throws {
        let request = try XAITextCleaner.makeRequest(
            apiKey: " test-key\n",
            endpoint: URL(string: "https://example.test/chat/completions")!,
            transcript: "hello comma world",
            level: .light
        )
        let json = try jsonObject(from: request.httpBody ?? Data())

        #expect(request.url?.absoluteString == "https://example.test/chat/completions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(json["model"] as? String == "grok-4.3")
        #expect(json["temperature"] as? Double == 0)
        #expect(json["reasoning_effort"] as? String == "none")
        #expect(json["search_parameters"] == nil)
        #expect(json["tools"] == nil)
        let messages = json["messages"] as? [[String: String]]
        #expect(messages?.last?["content"] == "hello comma world")
        #expect(messages?.first?["content"]?.contains("Remove filler words") == true)
        #expect(messages?.first?["content"]?.contains("Return only the corrected transcript") == true)
    }

    @Test func transientFailuresAreRetriedBeforeSuccess() async throws {
        let log = RequestLog()
        let transcriber = makeTranscriber(XAITranscriptionConfig(maxRetryCount: 2, retryDelayNanoseconds: 0)) { request in
            log.append(request.url?.path ?? "")
            if log.paths.count < 3 {
                return response(status: 500, body: #"{"error":"temporary"}"#, url: request.url)
            }
            return response(status: 200, body: #"{"text":" recovered transcript "}"#, url: request.url)
        }

        let text = try await transcriber.transcribe(samples: [0, 0.1]).text

        #expect(text == "recovered transcript")
        #expect(log.paths == ["/stt", "/stt", "/stt"])
    }

    @Test func cleanupNoneDoesNotCallChatEndpoint() async throws {
        let log = RequestLog()
        let transcriber = makeTranscriber(XAITranscriptionConfig(cleanupLevel: .none)) { request in
            log.append(request.url?.path ?? "")
            return response(status: 200, body: #"{"text":" raw transcript "}"#, url: request.url)
        }

        let result = try await transcriber.transcribe(samples: [0, 0.1])

        #expect(result.text == "raw transcript")
        #expect(result.rawText == nil)
        #expect(log.paths == ["/stt"])
    }

    @Test func cleanupLightCallsChatEndpointAndReturnsCleanedText() async throws {
        let log = RequestLog()
        let transcriber = makeTranscriber(XAITranscriptionConfig(cleanupLevel: .light)) { request in
            log.append(request.url?.path ?? "")
            if request.url?.path == "/chat/completions" {
                let json = try jsonObject(from: bodyData(from: request))
                #expect(json["model"] as? String == "grok-4.3")
                let messages = json["messages"] as? [[String: String]]
                #expect(messages?.last?["content"] == "hello comma world")
                return response(
                    status: 200,
                    body: #"{"choices":[{"message":{"content":"Hello, world."}}]}"#,
                    url: request.url
                )
            }
            return response(status: 200, body: #"{"text":"hello comma world"}"#, url: request.url)
        }

        let result = try await transcriber.transcribe(samples: [0, 0.1])

        #expect(result.text == "Hello, world.")
        #expect(result.rawText == "hello comma world")
        #expect(log.paths == ["/stt", "/chat/completions"])
    }

    @Test func cleanupFailureFallsBackToTranscript() async throws {
        let log = RequestLog()
        let transcriber = makeTranscriber(XAITranscriptionConfig(cleanupLevel: .readable)) { request in
            log.append(request.url?.path ?? "")
            if request.url?.path == "/chat/completions" {
                return response(status: 500, body: #"{"error":"temporary"}"#, url: request.url)
            }
            return response(status: 200, body: #"{"text":"raw transcript"}"#, url: request.url)
        }

        let result = try await transcriber.transcribe(samples: [0, 0.1])

        #expect(result.text == "raw transcript")
        #expect(result.rawText == nil)
        #expect(result.notice != nil)
        #expect(log.paths == ["/stt", "/chat/completions"])
    }

    @Test func cutOffCleanupFallsBackToTranscript() async throws {
        let transcriber = makeTranscriber(XAITranscriptionConfig(cleanupLevel: .light)) { request in
            let body = request.url?.path == "/chat/completions"
                ? #"{"choices":[{"message":{"content":"The first"},"finish_reason":"length"}]}"#
                : #"{"text":"the first and second half"}"#
            return response(status: 200, body: body, url: request.url)
        }

        let result = try await transcriber.transcribe(samples: [0, 0.1])

        #expect(result.text == "the first and second half")
        #expect(result.notice != nil)
    }

    @Test func missingAPIKeyFailsBeforeRequest() async {
        let error = await failure(apiKey: " ") { _ in
            Issue.record("Request should not be made without an API key")
            return response(status: 200, body: #"{"text":"unexpected"}"#)
        }
        guard case .missingAPIKey = error else {
            Issue.record("Expected missingAPIKey, got \(String(describing: error))")
            return
        }
    }

    @Test(arguments: [
        (401, "rejectedAPIKey"),
        (403, "rejectedAPIKey"),
        (410, "badRequest"),
        (429, "rateLimited"),
        (500, "serverError")
    ])
    func httpErrorsMapToTypedFailures(status: Int, expected: String) async {
        let error = await failure { _ in response(status: status, body: #"{"error":"nope"}"#) }
        #expect(error.map { String(describing: $0) } == expected)
    }

    @Test func networkErrorMapsToTypedFailure() async {
        let error = await failure { _ in throw URLError(.notConnectedToInternet) }
        guard case .network = error else {
            Issue.record("Expected network error, got \(String(describing: error))")
            return
        }
    }

    @Test func givesUpAfterOneTimeout() async {
        let log = RequestLog()
        let error = await failure { request in
            log.append("\(request.timeoutInterval)")
            throw URLError(.timedOut)
        }
        guard case .network = error else {
            Issue.record("Expected network error, got \(String(describing: error))")
            return
        }
        #expect(log.paths == ["20.0"])
    }

    @Test func emptyTextFails() async {
        let error = await failure { _ in response(status: 200, body: #"{"text":"   "}"#) }
        guard case .emptyTranscript = error else {
            Issue.record("Expected emptyTranscript, got \(String(describing: error))")
            return
        }
    }

    private func failure(
        apiKey: String = "test-key",
        handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    ) async -> XAITranscriberError? {
        let transcriber = makeTranscriber(XAITranscriptionConfig(retryDelayNanoseconds: 0), apiKey: apiKey, handler: handler)
        do {
            _ = try await transcriber.transcribe(samples: [0])
            return nil
        } catch {
            return error as? XAITranscriberError
        }
    }

    private func makeTranscriber(
        _ config: XAITranscriptionConfig,
        apiKey: String = "test-key",
        handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    ) -> XAITranscriber {
        URLProtocolMock.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolMock.self]
        return XAITranscriber(
            apiKey: apiKey,
            config: config,
            endpoint: URL(string: "https://example.test/stt")!,
            cleanupEndpoint: URL(string: "https://example.test/chat/completions")!,
            session: URLSession(configuration: configuration)
        )
    }

    private func response(status: Int, body: String) -> (HTTPURLResponse, Data) {
        response(status: status, body: body, url: URL(string: "https://example.test/stt")!)
    }

    private func response(status: Int, body: String, url: URL?) -> (HTTPURLResponse, Data) {
        (
            HTTPURLResponse(
                url: url ?? URL(string: "https://example.test/stt")!,
                statusCode: status,
                httpVersion: nil,
                headerFields: nil
            )!,
            Data(body.utf8)
        )
    }

    private func int16(at offset: Int, in data: Data) -> Int16 {
        let low = UInt16(data[offset])
        let high = UInt16(data[offset + 1]) << 8
        return Int16(bitPattern: high | low)
    }

    private func jsonObject(from data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func bodyData(from request: URLRequest) -> Data {
        if let httpBody = request.httpBody {
            return httpBody
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 {
                break
            }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}

private final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var paths: [String] {
        lock.withLock { storage }
    }

    func append(_ path: String) {
        lock.withLock {
            storage.append(path)
        }
    }
}

private final class URLProtocolMock: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
