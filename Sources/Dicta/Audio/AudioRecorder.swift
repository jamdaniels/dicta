import AVFoundation
import Accelerate
import AudioToolbox
import Foundation

struct AudioRecorderPolicy {
    let maxDuration: TimeInterval
    let sampleRate: Double

    init(maxDuration: TimeInterval = 300, sampleRate: Double = 16_000) {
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
        case noInputDevice
        case inputUnavailable
        case deviceSelectionFailed(OSStatus)
    }

    var onAutoStop: (@MainActor @Sendable () -> Void)?
    /// The engine stopped mid-recording and couldn't be restarted. stop()
    /// still hands over everything captured until then.
    var onInterrupted: (@MainActor @Sendable () -> Void)?

    // Recreated on every start so we always bind to the device that is
    // current *now* — a cached engine keeps a stale input if the default
    // device changed (or the selection changed) since app launch.
    private var engine: AVAudioEngine?
    private var configurationObserver: (any NSObjectProtocol)?
    private let converter = DictaAudioConverter()
    private let policy: AudioRecorderPolicy
    private let analyzer = SpectrumAnalyzer()

    /// Opening and closing the input device blocks for 100 ms or more, so it
    /// never happens on the main thread. The queue is serial and calls are
    /// enqueued synchronously, so a stop() or cancel() issued while start() is
    /// still in flight always runs after it. Guards `engine` and `isRunning`.
    private let controlQueue = DispatchQueue(label: "com.jamdaniels.dicta.recorder", qos: .userInteractive)

    // The tap callback runs on a realtime audio thread, start/stop on
    // `controlQueue` and the level getters on the main thread, so all sample
    // state is guarded by `lock`.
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

    /// Starts capturing from the microphone with the given UID, or from the
    /// default input if that one is gone or can't be selected. Reports the UID
    /// actually in use once audio is flowing.
    func start(
        preferredUID: String,
        completion: @escaping @MainActor @Sendable (Result<String, any Error>) -> Void
    ) {
        controlQueue.async { [self] in
            let result = Result { try startOnQueue(preferredUID: preferredUID) }
            Task { @MainActor in completion(result) }
        }
    }

    /// Stops capturing and hands over everything recorded since start().
    func stop(completion: @escaping @MainActor @Sendable ([Float]) -> Void) {
        controlQueue.async { [self] in
            let samples = stopOnQueue()
            Task { @MainActor in completion(samples) }
        }
    }

    func cancel() {
        controlQueue.async { [self] in _ = stopOnQueue() }
    }

    private func startOnQueue(preferredUID: String) throws -> String {
        let selection = MicrophoneSelectionPolicy.current()
        let uid = selection.repairedSelection(from: preferredUID)
        guard let deviceID = selection.selectedDeviceID(for: uid) else { throw RecorderError.noInputDevice }
        do {
            try startEngine(deviceID: deviceID)
            return uid
        } catch RecorderError.deviceSelectionFailed {
            guard let fallback = MicrophoneDevice.defaultInputDevice() else { throw RecorderError.noInputDevice }
            try startEngine(deviceID: fallback.id)
            return fallback.uid
        }
    }

    private func startEngine(deviceID: AudioDeviceID) throws {
        guard !isRunning else { return }
        lock.withLock {
            samples.reserveCapacity(policy.maxSamples)
            didAutoStop = false
            acceptingBuffers = true
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        try Self.setInputDevice(deviceID, on: input)
        try startCapturing(with: engine)
        // The change caused by selecting the device typically stops the engine
        // about 1 ms after start, but is only announced over 100 ms later.
        // Catch it here so the start of the dictation isn't lost.
        Thread.sleep(forTimeInterval: 0.005)
        try restartIfStopped(engine)
        self.engine = engine
        isRunning = true
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.controlQueue.async { self?.configurationDidChange() }
        }
    }

    private func configurationDidChange() {
        guard isRunning, let engine else { return }
        do {
            try restartIfStopped(engine)
        } catch {
            AppLog.recording.error("engine restart failed: \(String(describing: error), privacy: .public)")
            let callback = onInterrupted
            Task { @MainActor in callback?() }
        }
    }

    /// AVAudioEngine stops itself when the audio hardware configuration
    /// changes. Selecting a device triggers such a change, and it often lands
    /// just after the engine has started. Keeps the samples captured so far.
    private func restartIfStopped(_ engine: AVAudioEngine) throws {
        guard !engine.isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        try startCapturing(with: engine)
        AppLog.recording.notice("engine restarted after configuration change")
    }

    private func startCapturing(with engine: AVAudioEngine) throws {
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            AppLog.recording.error("input format invalid (rate=\(format.sampleRate, privacy: .public) ch=\(format.channelCount, privacy: .public))")
            throw RecorderError.inputUnavailable
        }
        AppLog.recording.info("recording from device=\(input.auAudioUnit.deviceID, privacy: .public) rate=\(format.sampleRate, privacy: .public) ch=\(format.channelCount, privacy: .public)")
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.append(buffer: buffer)
        }
        engine.prepare()
        try engine.start()
    }

    private func stopOnQueue() -> [Float] {
        guard isRunning else { return [] }
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        isRunning = false
        return lock.withLock {
            acceptingBuffers = false
            // The rate converter holds the last ~60 ms internally; drain it so
            // the end of the utterance isn't clipped.
            samples.append(contentsOf: converter.flush())
            // Leave nothing behind: the next recording shows its indicator
            // before audio flows and must not start with these levels.
            latestRMS = 0
            latestBands = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
            defer { samples = [] }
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
