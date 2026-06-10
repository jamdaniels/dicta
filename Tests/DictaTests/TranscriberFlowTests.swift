import Testing
@testable import Dicta

private struct MockTranscriber: Transcriber {
    let text: String

    func transcribe(samples: [Float]) async throws -> String {
        text
    }
}

@Suite struct TranscriberFlowTests {
    @Test func mockTranscriberStoresTranscriptText() async throws {
        let transcriber = MockTranscriber(text: "hello local world")
        let store = try HistoryStore(inMemory: true)
        let text = try await transcriber.transcribe(samples: [0, 0.1, 0.2])
        try store.insert(text: text, durationSec: 0.3)
        #expect(try store.fetchRecent().first?.text == "hello local world")
    }

    @Test func modelFailureStateCanRepresentRetryableFailure() {
        let state = ModelState.failed("offline")
        #expect(state == .failed("offline"))
    }
}
