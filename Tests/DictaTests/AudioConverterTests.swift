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

        let converter = DictaAudioConverter()
        var samples = try converter.convert(buffer: buffer)
        samples += converter.flush()
        #expect(samples.count > 15_800)
        #expect(samples.count < 16_200)
        #expect((samples.map(abs).max() ?? 0) > 0.1)

        // The next recording uses the same converter.
        #expect(try converter.convert(buffer: buffer).count > 15_000)
    }

    // Streaming regression: the converter is reused across buffers, so a
    // second convert call must still produce audio (signalling endOfStream
    // after the first call used to finalize the rate converter).
    @Test func sequentialBuffersKeepProducingAudio() throws {
        let sampleRate = 32_000.0
        let frames = AVAudioFrameCount(2048)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let converter = DictaAudioConverter()

        for iteration in 0..<5 {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            let data = buffer.floatChannelData![0]
            for frame in 0..<Int(frames) {
                data[frame] = sin(Float(frame) * 2 * .pi * 440 / Float(sampleRate)) * 0.5
            }

            let samples = try converter.convert(buffer: buffer)
            #expect(samples.count > 900, "iteration \(iteration) produced too few samples")
            #expect((samples.map(abs).max() ?? 0) > 0.1, "iteration \(iteration) produced silence")
        }
    }

    @Test func formatChangeDrainsPreviousConverter() throws {
        func makeBuffer(sampleRate: Double, frames: AVAudioFrameCount) -> AVAudioPCMBuffer {
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            let data = buffer.floatChannelData![0]
            for frame in 0..<Int(frames) {
                data[frame] = sin(Float(frame) * 2 * .pi * 440 / Float(sampleRate)) * 0.5
            }
            return buffer
        }

        let converter = DictaAudioConverter()
        let first = try converter.convert(buffer: makeBuffer(sampleRate: 48_000, frames: 24_000))
        let second = try converter.convert(buffer: makeBuffer(sampleRate: 44_100, frames: 22_050))
        let tail = converter.flush()
        let total = first.count + second.count + tail.count
        // 0.5 s at 48 kHz + 0.5 s at 44.1 kHz = 1.0 s = 16,000 samples at 16 kHz.
        #expect(abs(total - 16_000) < 100)
    }
}
