import Testing
@testable import Dicta

@Suite struct AudioRecorderPolicyTests {
    @Test func autoStopAtFiveMinutes() {
        let policy = AudioRecorderPolicy()
        #expect(policy.maxSamples == 5 * 60 * 16_000)
        #expect(!policy.shouldAutoStop(sampleCount: policy.maxSamples - 1))
        #expect(policy.shouldAutoStop(sampleCount: policy.maxSamples))
    }
}
