import AVFoundation
import Accelerate
import CoreAudio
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
        case inputStalled
    }

    var onAutoStop: (@MainActor @Sendable () -> Void)?
    /// The microphone stopped mid-recording and couldn't be restarted. stop()
    /// still hands over everything captured until then.
    var onInterrupted: (@MainActor @Sendable () -> Void)?

    private var capture: MicrophoneCapture?
    private var healthTimer: (any DispatchSourceTimer)?
    private let converter = DictaAudioConverter()
    private let policy: AudioRecorderPolicy
    private let analyzer = SpectrumAnalyzer()

    /// Opening and closing the input device blocks for 100 ms or more, so it
    /// never happens on the main thread. The queue is serial and calls are
    /// enqueued synchronously, so a stop() or cancel() issued while start() is
    /// still in flight always runs after it. Guards `capture` and `healthTimer`.
    private let controlQueue = DispatchQueue(label: "com.jamdaniels.dicta.recorder", qos: .userInteractive)

    // Buffers arrive on the capture's IO queue, start/stop run on
    // `controlQueue` and the level getters on the main thread, so all sample
    // state is guarded by `lock`.
    // It also guards `converter`, which convert() and flush() both mutate.
    private let lock = NSLock()
    private var samples: [Float] = []
    private var latestRMS: Float = 0
    private var latestBands = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private var didAutoStop = false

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
    /// default input if that one is gone or can't be opened. Reports the UID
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
        guard let device = MicrophoneSelectionPolicy.current().device(for: preferredUID) else { throw RecorderError.noInputDevice }
        do {
            try startRecording(from: device.id)
            return device.uid
        } catch {
            AppLog.recording.error("opening device=\(device.id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            guard let fallback = MicrophoneDevice.defaultInputDevice(), fallback.id != device.id else { throw error }
            try startRecording(from: fallback.id)
            return fallback.uid
        }
    }

    private func startRecording(from deviceID: AudioDeviceID) throws {
        guard capture == nil else { return }
        lock.withLock {
            samples.reserveCapacity(policy.maxSamples)
            didAutoStop = false
        }
        capture = try openCapture(deviceID: deviceID)
        let timer = DispatchSource.makeTimerSource(queue: controlQueue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.checkHealth(deviceID: deviceID) }
        timer.resume()
        healthTimer = timer
    }

    private func openCapture(deviceID: AudioDeviceID) throws -> MicrophoneCapture {
        let capture = try MicrophoneCapture(deviceID: deviceID) { [weak self] in self?.append(buffer: $0) }
        AppLog.recording.info("recording from device=\(deviceID, privacy: .public) rate=\(capture.format.sampleRate, privacy: .public) ch=\(capture.format.channelCount, privacy: .public)")
        return capture
    }

    /// Reopens the microphone when it changed its format or went quiet, keeping
    /// the samples captured so far. Gives up if it is gone or never delivers.
    private func checkHealth(deviceID: AudioDeviceID) {
        guard let capture else { return }
        let isStalled = capture.timeSinceLastAudio > .seconds(3)
        guard isStalled || capture.isFormatOutdated else { return }
        do {
            if isStalled, !capture.hasDeliveredAudio { throw RecorderError.inputStalled }
            capture.stop()
            self.capture = try openCapture(deviceID: deviceID)
            AppLog.recording.notice("microphone reopened stalled=\(isStalled, privacy: .public)")
        } catch {
            AppLog.recording.error("microphone lost: \(String(describing: error), privacy: .public)")
            healthTimer?.cancel()
            healthTimer = nil
            let callback = onInterrupted
            Task { @MainActor in callback?() }
        }
    }

    private func stopOnQueue() -> [Float] {
        guard let capture else { return [] }
        healthTimer?.cancel()
        healthTimer = nil
        capture.stop()
        self.capture = nil
        return lock.withLock {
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

    private func append(buffer: AVAudioPCMBuffer) {
        do {
            let shouldAutoStop: Bool = try lock.withLock {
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

    /// A recording whose loudest moment stays below this contains no speech.
    static let silencePeak: Float = 0.001

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return vDSP.rootMeanSquare(samples)
    }

    static func peakMagnitude(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return vDSP.maximumMagnitude(samples)
    }
}
