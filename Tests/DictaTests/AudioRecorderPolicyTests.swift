import Testing
@testable import Dicta

@Suite struct AudioRecorderPolicyTests {
    @Test func autoStopAtFourMinutes() {
        let policy = AudioRecorderPolicy()
        #expect(!policy.shouldAutoStop(sampleCount: policy.maxSamples - 1))
        #expect(policy.shouldAutoStop(sampleCount: policy.maxSamples))
    }
}
