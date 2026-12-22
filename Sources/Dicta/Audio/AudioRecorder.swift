import AVFoundation
import Accelerate
import AudioToolbox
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

final class AudioRecorder: @unchecked Sendable {
    enum RecorderError: Error {
        case inputUnavailable
        case deviceSelectionFailed(OSStatus)
    }

    var onAutoStop: (@MainActor @Sendable () -> Void)?

    // Recreated on every start so we always bind to the device that is
    // current *now* — a cached engine keeps a stale input if the default
    // device changed (or the selection changed) since app launch.
    private var engine: AVAudioEngine?
    private let converter = DictaAudioConverter()
    private let policy: AudioRecorderPolicy
    private let analyzer = SpectrumAnalyzer()

    // The tap callback runs on a realtime audio thread while start/stop/rmsLevel
    // are called from the main thread, so all sample state is guarded by `lock`.
    // It also guards `converter`, which convert() and flush() both mutate.
    private let lock = NSLock()
    /// False after stop(), which doesn't wait for a tap callback still in
    /// flight: a late buffer is dropped instead of landing after the tail.
    private var acceptingBuffers = false
    private var samples: [Float] = []
    private var latestRMS: Float = 0
    private var latestBands = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private var didAutoStop = false
    private var isRunning = false

    init(policy: AudioRecorderPolicy = AudioRecorderPolicy()) {
        self.policy = policy
    }

    var rmsLevel: Float {
        lock.withLock { latestRMS }
    }

    /// Per-frequency-band levels in [0, 1] for the most recent audio, low to high.
    var bandLevels: [Float] {
        lock.withLock { latestBands }
    }

    /// Starts capturing. Pass a CoreAudio device ID to record from a specific
    /// input, or nil for the system default input.
    func start(deviceID: AudioDeviceID? = nil) throws {
        guard !isRunning else { return }
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
            samples.reserveCapacity(policy.maxSamples)
            latestRMS = 0
            latestBands = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
            didAutoStop = false
            acceptingBuffers = true
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if let deviceID {
            try Self.setInputDevice(deviceID, on: input)
        }
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            AppLog.recording.error("input format invalid (rate=\(format.sampleRate, privacy: .public) ch=\(format.channelCount, privacy: .public))")
            throw RecorderError.inputUnavailable
        }
        AppLog.recording.info("recording from device=\(deviceID.map(String.init) ?? "default", privacy: .public) rate=\(format.sampleRate, privacy: .public) ch=\(format.channelCount, privacy: .public)")
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.append(buffer: buffer)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        isRunning = true
    }

    func stop() -> [Float] {
        guard isRunning else { return lock.withLock { samples } }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        isRunning = false
        return lock.withLock {
            acceptingBuffers = false
            // The rate converter holds the last ~60 ms internally; drain it so
            // the end of the utterance isn't clipped.
            samples.append(contentsOf: converter.flush())
            return samples
        }
    }

    private static func setInputDevice(_ deviceID: AudioDeviceID, on input: AVAudioInputNode) throws {
        guard let audioUnit = input.audioUnit else { throw RecorderError.inputUnavailable }
        var device = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &device,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            AppLog.recording.error("input device selection failed status=\(status, privacy: .public) device=\(deviceID, privacy: .public)")
            throw RecorderError.deviceSelectionFailed(status)
        }
    }

    func cancel() {
        _ = stop()
        lock.withLock { samples.removeAll() }
    }

    private func append(buffer: AVAudioPCMBuffer) {
        do {
            let shouldAutoStop: Bool = try lock.withLock {
                guard acceptingBuffers else { return false }
                let converted = try converter.convert(buffer: buffer)
                let bands = analyzer.bandLevels(for: converted)
                samples.append(contentsOf: converted)
                latestRMS = Self.rms(converted)
                latestBands = bands
                if policy.shouldAutoStop(sampleCount: samples.count), !didAutoStop {
                    didAutoStop = true
                    return true
                }
                return false
            }
            if shouldAutoStop {
                let callback = onAutoStop
                Task { @MainActor in callback?() }
            }
        } catch {
            AppLog.recording.error("Audio conversion failed: \(String(describing: error), privacy: .public)")
        }
    }

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return vDSP.rootMeanSquare(samples)
    }

    static func peakMagnitude(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return vDSP.maximumMagnitude(samples)
    }
}
