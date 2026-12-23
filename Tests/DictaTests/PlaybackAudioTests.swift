import Accelerate
import Foundation
import Testing
@testable import Dicta

@Suite struct PlaybackAudioTests {
    @Test func quietSpeechBecomesAudibleWithoutClipping() {
        // A quiet tone with a pause and one loud knock.
        var samples = (0..<32_000).map { Float(sin(Double($0) * 2 * .pi * 300 / 16_000)) * 0.01 }
        for index in 16_000..<24_000 { samples[index] = 0 }
        samples[1_000] = 0.9

        let enhanced = PlaybackAudio.enhance(samples)
        #expect(enhanced.count == samples.count)
        #expect(vDSP.maximumMagnitude(enhanced) < 1)
        #expect(vDSP.rootMeanSquare(enhanced[4_000..<16_000]) > 0.05)
        #expect(vDSP.maximumMagnitude(enhanced[17_000..<24_000]) < 0.001)
    }

    @Test func silenceStaysSilent() {
        #expect(vDSP.maximumMagnitude(PlaybackAudio.enhance([Float](repeating: 0, count: 16_000))) == 0)
    }
}
