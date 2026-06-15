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
        #expect(data.count == 48)
        #expect(int16(at: 44, in: data) == 0)
        #expect(int16(at: 46, in: data) == Int16.max)
    }

    @Test func multipartPlacesFileLastAndDoesNotEmbedAuth() {
        let body = MultipartFormData.build(
            fields: [
                MultipartField(name: "format", value: "true"),
                MultipartField(name: "language", value: "en")
            ],
            file: MultipartFile(
                fieldName: "file",
                fileName: "dicta.wav",
                mimeType: "audio/wav",
                data: Data("abc".utf8)
            ),
            boundary: "test-boundary"
        )
        let text = String(data: body.data, encoding: .utf8) ?? ""
        let formatRange = text.range(of: "name=\"format\"")
        let languageRange = text.range(of: "name=\"language\"")
        let fileRange = text.range(of: "name=\"file\"; filename=\"dicta.wav\"")

        #expect(formatRange != nil)
        #expect(languageRange != nil)
        #expect(fileRange != nil)
        #expect(formatRange!.lowerBound < fileRange!.lowerBound)
        #expect(languageRange!.lowerBound < fileRange!.lowerBound)
        #expect(!text.contains("Authorization"))
    }

    @Test func requestBuilderAddsHeadersAndMultipartBody() {
        let request = XAITranscriber.makeRequest(
            apiKey: "test-key",
            config: XAITranscriptionConfig(languageCode: "en", formatText: true),
            endpoint: URL(string: "https://example.test/stt")!,
            samples: [0, 0.1, 0.2]
        )
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)

        #expect(request.url?.absoluteString == "https://example.test/stt")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.contains("multipart/form-data; boundary=") == true)
        #expect(body.contains("name=\"format\"\r\n\r\ntrue"))
        #expect(body.contains("name=\"language\"\r\n\r\nen"))
        #expect(body.contains("name=\"filler_words\"\r\n\r\nfalse"))
        if let fileRange = body.range(of: "name=\"file\""), let languageRange = body.range(of: "name=\"language\"") {
            #expect(fileRange.lowerBound > languageRange.lowerBound)
        } else {
            Issue.record("Expected multipart language and file fields")
        }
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

    @Test func successfulResponseReturnsTrimmedTextAndSendsExpectedRequest() async throws {
        let session = makeSession { request in
            #expect(request.url?.absoluteString == "https://example.test/stt")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
            #expect(request.value(forHTTPHeaderField: "Content-Type")?.contains("multipart/form-data; boundary=") == true)
            return response(status: 200, body: #"{"text":" hello xAI "}"#)
        }
        let transcriber = XAITranscriber(
            apiKey: "test-key",
            config: XAITranscriptionConfig(retryDelayNanoseconds: 0),
            endpoint: URL(string: "https://example.test/stt")!,
            session: session
        )

        let text = try await transcriber.transcribe(samples: [0, 0.1, 0.2])

        #expect(text == "hello xAI")
    }

    @Test func transientFailuresAreRetriedBeforeSuccess() async throws {
        let log = RequestLog()
        let session = makeSession { request in
            log.append(request.url?.path ?? "")
            if log.paths.count < 3 {
                return response(status: 500, body: #"{"error":"temporary"}"#, url: request.url)
            }
            return response(status: 200, body: #"{"text":" recovered transcript "}"#, url: request.url)
        }
        let transcriber = XAITranscriber(
            apiKey: "test-key",
            config: XAITranscriptionConfig(maxRetryCount: 2, retryDelayNanoseconds: 0),
            endpoint: URL(string: "https://example.test/stt")!,
            session: session
        )

        let text = try await transcriber.transcribe(samples: [0, 0.1])

        #expect(text == "recovered transcript")
        #expect(log.paths == ["/stt", "/stt", "/stt"])
    }

    @Test func cleanupNoneDoesNotCallChatEndpoint() async throws {
        let log = RequestLog()
        let session = makeSession { request in
            log.append(request.url?.path ?? "")
            return response(status: 200, body: #"{"text":" raw transcript "}"#, url: request.url)
        }
        let transcriber = XAITranscriber(
            apiKey: "test-key",
            config: XAITranscriptionConfig(cleanupLevel: .none),
            endpoint: URL(string: "https://example.test/stt")!,
            cleanupEndpoint: URL(string: "https://example.test/chat/completions")!,
            session: session
        )

        let result = try await transcriber.transcribeResult(samples: [0, 0.1])

        #expect(result.text == "raw transcript")
        #expect(result.rawText == nil)
        #expect(log.paths == ["/stt"])
    }

    @Test func cleanupLightCallsChatEndpointAndReturnsCleanedText() async throws {
        let log = RequestLog()
        let session = makeSession { request in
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
        let transcriber = XAITranscriber(
            apiKey: "test-key",
            config: XAITranscriptionConfig(cleanupLevel: .light),
            endpoint: URL(string: "https://example.test/stt")!,
            cleanupEndpoint: URL(string: "https://example.test/chat/completions")!,
            session: session
        )

        let result = try await transcriber.transcribeResult(samples: [0, 0.1])

        #expect(result.text == "Hello, world.")
        #expect(result.rawText == "hello comma world")
        #expect(log.paths == ["/stt", "/chat/completions"])
    }

    @Test func cleanupFailureFallsBackToTranscript() async throws {
        let log = RequestLog()
        let session = makeSession { request in
            log.append(request.url?.path ?? "")
            if request.url?.path == "/chat/completions" {
                return response(status: 500, body: #"{"error":"temporary"}"#, url: request.url)
            }
            return response(status: 200, body: #"{"text":"raw transcript"}"#, url: request.url)
        }
        let transcriber = XAITranscriber(
            apiKey: "test-key",
            config: XAITranscriptionConfig(cleanupLevel: .readable),
            endpoint: URL(string: "https://example.test/stt")!,
            cleanupEndpoint: URL(string: "https://example.test/chat/completions")!,
            session: session
        )

        let result = try await transcriber.transcribeResult(samples: [0, 0.1])

        #expect(result.text == "raw transcript")
        #expect(result.rawText == nil)
        #expect(log.paths == ["/stt", "/chat/completions"])
    }

    @Test func missingAPIKeyFailsBeforeRequest() async throws {
        URLProtocolMock.handler = { _ in
            Issue.record("Request should not be made without an API key")
            return response(status: 200, body: #"{"text":"unexpected"}"#)
        }
        let transcriber = XAITranscriber(
            apiKey: " ",
            endpoint: URL(string: "https://example.test/stt")!,
            session: makeSession()
        )

        do {
            _ = try await transcriber.transcribe(samples: [0])
            Issue.record("Expected missingAPIKey")
        } catch XAITranscriberError.missingAPIKey {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func httpErrorsMapToTypedFailures() async throws {
        try await expectStatus(401, throws: XAITranscriberError.rejectedAPIKey)
        try await expectStatus(403, throws: XAITranscriberError.rejectedAPIKey)
        try await expectStatus(429, throws: XAITranscriberError.rateLimited)
        try await expectStatus(500, throws: XAITranscriberError.serverError)
    }

    @Test func networkErrorMapsToTypedFailure() async throws {
        let session = makeSession { _ in
            throw URLError(.notConnectedToInternet)
        }
        let transcriber = XAITranscriber(
            apiKey: "test-key",
            config: XAITranscriptionConfig(retryDelayNanoseconds: 0),
            endpoint: URL(string: "https://example.test/stt")!,
            session: session
        )

        do {
            _ = try await transcriber.transcribe(samples: [0])
            Issue.record("Expected network error")
        } catch XAITranscriberError.network {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func emptyTextFails() async throws {
        let session = makeSession { _ in
            response(status: 200, body: #"{"text":"   "}"#)
        }
        let transcriber = XAITranscriber(
            apiKey: "test-key",
            config: XAITranscriptionConfig(retryDelayNanoseconds: 0),
            endpoint: URL(string: "https://example.test/stt")!,
            session: session
        )

        do {
            _ = try await transcriber.transcribe(samples: [0])
            Issue.record("Expected emptyTranscript")
        } catch XAITranscriberError.emptyTranscript {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    private func expectStatus(_ status: Int, throws expected: XAITranscriberError) async throws {
        let session = makeSession { _ in
            response(status: status, body: #"{"error":"nope"}"#)
        }
        let transcriber = XAITranscriber(
            apiKey: "test-key",
            config: XAITranscriptionConfig(retryDelayNanoseconds: 0),
            endpoint: URL(string: "https://example.test/stt")!,
            session: session
        )

        do {
            _ = try await transcriber.transcribe(samples: [0])
            Issue.record("Expected \(expected)")
        } catch let error as XAITranscriberError {
            #expect(String(describing: error) == String(describing: expected))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    private func makeSession(
        handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))? = nil
    ) -> URLSession {
        URLProtocolMock.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolMock.self]
        return URLSession(configuration: configuration)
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
