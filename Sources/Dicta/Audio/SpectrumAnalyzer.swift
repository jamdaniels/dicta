import Accelerate
import Foundation

/// Splits 16 kHz mono audio into a handful of speech-range frequency bands,
/// returning normalized levels suitable for driving a visualizer.
final class SpectrumAnalyzer {
    static let bandCount = 7

    private static let fftSize = 512
    private static let log2n = vDSP_Length(9)
    // Band edges in FFT bins (bin width = 16000 / 512 = 31.25 Hz), log-spaced
    // over roughly 95 Hz – 4 kHz: voice fundamentals in the low bands, formants
    // through the middle, sibilants at the top.
    private static let bandEdges: [Int] = [3, 5, 8, 13, 21, 38, 70, 128]

    // Adaptive gain so quiet microphones still drive the full visual range:
    // rises quickly toward the loudest recent band, decays slowly between
    // utterances, and never drops below a floor that would blow room noise
    // up to full scale. Only touched while AudioRecorder holds its lock.
    private static let peakFloor: Float = 0.004
    private var adaptivePeak: Float = SpectrumAnalyzer.peakFloor

    private let fftSetup: FFTSetup?
    private let window: [Float]

    init() {
        fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.fftSize, isHalfWindow: false)
    }

    deinit {
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    func bandLevels(for samples: [Float]) -> [Float] {
        guard let fftSetup, !samples.isEmpty else {
            return [Float](repeating: 0, count: Self.bandCount)
        }

        var input = [Float](repeating: 0, count: Self.fftSize)
        let recent = samples.suffix(Self.fftSize)
        input.replaceSubrange(0..<recent.count, with: recent)
        vDSP.multiply(input, window, result: &input)

        let halfSize = Self.fftSize / 2
        var real = [Float](repeating: 0, count: halfSize)
        var imag = [Float](repeating: 0, count: halfSize)
        var magnitudes = [Float](repeating: 0, count: halfSize)

        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                input.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(halfSize))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(halfSize))
            }
        }

        let amplitudes = (0..<Self.bandCount).map { band -> Float in
            let lo = Self.bandEdges[band]
            let hi = Self.bandEdges[band + 1]
            var mean: Float = 0
            magnitudes.withUnsafeBufferPointer { ptr in
                vDSP_meanv(ptr.baseAddress! + lo, 1, &mean, vDSP_Length(hi - lo))
            }
            return mean / Float(Self.fftSize)
        }

        if let loudest = amplitudes.max(), loudest > adaptivePeak {
            adaptivePeak += (loudest - adaptivePeak) * 0.5
        } else {
            adaptivePeak = max(Self.peakFloor, adaptivePeak * 0.99)
        }
        return amplitudes.map(normalize)
    }

    /// Maps a raw band amplitude to [0, 1] relative to the adaptive peak, with
    /// a soft knee and a noise gate so silence collapses to zero instead of
    /// jittering.
    private func normalize(_ amplitude: Float) -> Float {
        let gated = max(0, amplitude - 0.0006)
        let level = pow(min(1, gated / adaptivePeak), 0.55)
        return level < 0.04 ? 0 : level
    }
}
