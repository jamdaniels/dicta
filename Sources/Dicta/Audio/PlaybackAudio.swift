import Accelerate
import AVFoundation

/// A saved dictation prepared for listening. Files keep the microphone's
/// original level, which is what the model heard. From a laptop on the desk
/// that is far too quiet and dull to listen to, so playback evens it out.
struct PlaybackAudio: Sendable {
    /// WAV data for AVAudioPlayer.
    let data: Data
    /// Loudness over the whole recording in `levelCount` steps, from 0 to 1.
    let levels: [Float]

    static let levelCount = 600
    private static let sampleRate = 16_000.0
    /// Loudness of speech after `enhance`, as RMS (-20 dBFS).
    private static let targetRMS: Float = 0.1
    /// 36 dB. Keeps a recording without speech from turning into loud noise.
    private static let maxGain: Float = 63

    static func load(_ url: URL) async throws -> PlaybackAudio {
        // Moving quickly through History cancels the recordings passed by.
        try Task.checkCancellation()
        let recording = try RecordingFile.read(url)
        try Task.checkCancellation()
        let samples = enhance(recording)
        try Task.checkCancellation()
        return PlaybackAudio(data: WAVEncoder.encodeMonoPCM16(samples: samples), levels: levels(of: samples))
    }

    static func enhance(_ samples: [Float]) -> [Float] {
        guard var filter = vDSP.Biquad(
            coefficients: highPass(frequency: 90) + highShelf(frequency: 1_800, gain: 8),
            channelCount: 1,
            sectionCount: 2,
            ofType: Float.self
        ) else { return samples }
        let filtered = filter.apply(input: samples)
        let speech = speechRMS(filtered)
        guard speech > 0 else { return filtered }
        return vDSP.multiply(min(targetRMS / speech, maxGain), filtered).map(limit)
    }

    /// Average level of the parts with speech, so pauses don't count,
    /// and neither do knocks and key presses louder than that.
    private static func speechRMS(_ samples: [Float]) -> Float {
        let windows = rms(samples, windows: max(1, samples.count / 800))
        let loud = windows.sorted()[min(windows.count - 1, windows.count * 95 / 100)]
        return vDSP.rootMeanSquare(windows.filter { $0 >= loud * 0.18 && $0 <= loud })
    }

    /// Rounds off peaks above 0.6 so they never clip.
    private static func limit(_ sample: Float) -> Float {
        let magnitude = abs(sample)
        guard magnitude > 0.6 else { return sample }
        return copysign(0.6 + 0.38 * tanh((magnitude - 0.6) / 0.38), sample)
    }

    private static func levels(of samples: [Float]) -> [Float] {
        let windows = rms(samples, windows: levelCount)
        let loudest = max(vDSP.maximum(windows), .leastNormalMagnitude)
        return vDSP.divide(windows, loudest)
    }

    private static func rms(_ samples: [Float], windows: Int) -> [Float] {
        (0..<windows).map { index in
            let range = samples.count * index / windows..<samples.count * (index + 1) / windows
            return range.isEmpty ? 0 : vDSP.rootMeanSquare(samples[range])
        }
    }

    // Filter coefficients from the Audio EQ Cookbook, as b0, b1, b2, a1, a2.

    private static func highPass(frequency: Double) -> [Double] {
        let w = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w) / 2.0.squareRoot()
        let a0 = 1 + alpha
        return [(1 + cos(w)) / 2, -(1 + cos(w)), (1 + cos(w)) / 2, -2 * cos(w), 1 - alpha].map { $0 / a0 }
    }

    private static func highShelf(frequency: Double, gain: Double) -> [Double] {
        let w = 2 * Double.pi * frequency / sampleRate
        let a = pow(10, gain / 40)
        let beta = 2 * a.squareRoot() * sin(w) / 2.0.squareRoot()
        let a0 = (a + 1) - (a - 1) * cos(w) + beta
        return [
            a * ((a + 1) + (a - 1) * cos(w) + beta),
            -2 * a * ((a - 1) + (a + 1) * cos(w)),
            a * ((a + 1) + (a - 1) * cos(w) - beta),
            2 * ((a - 1) - (a + 1) * cos(w)),
            (a + 1) - (a - 1) * cos(w) - beta,
        ].map { $0 / a0 }
    }
}
