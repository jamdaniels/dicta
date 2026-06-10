import AVFoundation
import Testing
@testable import Dicta

@Suite struct AudioConverterTests {
    @Test func stereo48kConvertsToMono16k() throws {
        let sampleRate = 48_000.0
        let frames = AVAudioFrameCount(sampleRate)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames

        for channel in 0..<2 {
            let data = buffer.floatChannelData![channel]
            for frame in 0..<Int(frames) {
                data[frame] = sin(Float(frame) * 2 * .pi * 440 / Float(sampleRate))
            }
        }

        let samples = try DictaAudioConverter().convert(buffer: buffer)
        #expect(samples.count > 15_800)
        #expect(samples.count < 16_200)
        #expect((samples.map(abs).max() ?? 0) > 0.1)
    }
}
