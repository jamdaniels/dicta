import AVFoundation
import Foundation

struct AudioRecorderPolicy {
    let maxDuration: TimeInterval
    let sampleRate: Double

    init(maxDuration: TimeInterval = 240, sampleRate: Double = 16_000) {
        self.maxDuration = maxDuration
        self.sampleRate = sampleRate
    }

    var maxSamples: Int {
        Int(maxDuration * sampleRate)
    }

    func shouldAutoStop(sampleCount: Int) -> Bool {
        sampleCount >= maxSamples
    }
}

final class AudioRecorder: ObservableObject {
    @Published private(set) var rmsLevel: Float = 0

    var onAutoStop: (@MainActor @Sendable () -> Void)?

    private let engine = AVAudioEngine()
    private let converter = DictaAudioConverter()
    private let policy: AudioRecorderPolicy
    private(set) var samples: [Float] = []
    private var isRunning = false

    init(policy: AudioRecorderPolicy = AudioRecorderPolicy()) {
        self.policy = policy
    }

    func start() throws {
        guard !isRunning else { return }
        samples.removeAll(keepingCapacity: true)
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.append(buffer: buffer)
        }
        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() -> [Float] {
        guard isRunning else { return samples }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        return samples
    }

    func cancel() {
        _ = stop()
        samples.removeAll()
    }

    private func append(buffer: AVAudioPCMBuffer) {
        do {
            let converted = try converter.convert(buffer: buffer)
            samples.append(contentsOf: converted)
            rmsLevel = Self.rms(converted)
            if policy.shouldAutoStop(sampleCount: samples.count) {
                let callback = onAutoStop
                Task { @MainActor in callback?() }
            }
        } catch {
            AppLog.recording.error("Audio conversion failed: \(String(describing: error), privacy: .public)")
        }
    }

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(Float(0)) { $0 + ($1 * $1) }
        return sqrt(sum / Float(samples.count))
    }
}
