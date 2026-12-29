@preconcurrency import AVFoundation
import AudioToolbox
import Foundation

/// Reads one input device directly through CoreAudio's device API.
///
/// Deliberately not AVAudioEngine: its input node opens a hidden aggregate of
/// the default devices before another one can be selected, and sometimes leaves
/// device listeners behind. A later engine then fails to select the microphone
/// ("listener was already added") or hangs in `inputNode` for minutes.
/// This is rare and doesn't reproduce on demand, so passing tests don't prove
/// it is gone. AVCaptureSession uses the same audio unit internally.
final class MicrophoneCapture: @unchecked Sendable {
    enum CaptureError: Error {
        case invalidFormat
        case startFailed(OSStatus)
    }

    let format: AVAudioFormat
    private let deviceID: AudioDeviceID
    private let onBuffer: @Sendable (AVAudioPCMBuffer) -> Void
    private var procID: AudioDeviceIOProcID?

    /// CoreAudio calls the IO block on this queue. Guards the state below.
    private let ioQueue = DispatchQueue(label: "com.jamdaniels.dicta.microphone", qos: .userInteractive)
    private var pending: AVAudioPCMBuffer?
    private var lastDelivery: ContinuousClock.Instant?
    private let started = ContinuousClock.now

    /// Starts capturing right away. `onBuffer` receives about 100 ms at a time.
    init(deviceID: AudioDeviceID, onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        guard let format = Self.inputFormat(of: deviceID) else { throw CaptureError.invalidFormat }
        self.format = format
        self.deviceID = deviceID
        self.onBuffer = onBuffer

        var status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, ioQueue) { [weak self] _, input, _, _, _ in
            self?.consume(input.pointee.mBuffers)
        }
        if status == noErr { status = AudioDeviceStart(deviceID, procID) }
        guard status == noErr else {
            destroyProc()
            throw CaptureError.startFailed(status)
        }
    }

    deinit { destroyProc() }

    /// Hands over what is still buffered; nothing is delivered afterwards.
    func stop() {
        destroyProc()
        ioQueue.sync { deliverPending() }
    }

    /// The device switched its format, as Bluetooth headsets do when their
    /// microphone opens, so buffers no longer match `format`.
    var isFormatOutdated: Bool {
        Self.inputFormat(of: deviceID) != format
    }

    var hasDeliveredAudio: Bool {
        ioQueue.sync { lastDelivery != nil }
    }

    var timeSinceLastAudio: Duration {
        ioQueue.sync { ContinuousClock.now - (lastDelivery ?? started) }
    }

    private func destroyProc() {
        guard let procID else { return }
        AudioDeviceStop(deviceID, procID)
        AudioDeviceDestroyIOProcID(deviceID, procID)
        self.procID = nil
    }

    private func consume(_ source: AudioBuffer) {
        lastDelivery = .now
        guard let data = source.mData, source.mNumberChannels == format.channelCount else { return }
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        let frameCount = AVAudioFrameCount(Int(source.mDataByteSize) / bytesPerFrame)
        guard frameCount > 0 else { return }
        if let pending, pending.frameCapacity - pending.frameLength < frameCount { deliverPending() }
        guard let buffer = pending ?? AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: max(AVAudioFrameCount(format.sampleRate / 10), frameCount)
        ), let target = buffer.mutableAudioBufferList.pointee.mBuffers.mData else { return }
        pending = buffer
        memcpy(target + Int(buffer.frameLength) * bytesPerFrame, data, Int(frameCount) * bytesPerFrame)
        buffer.frameLength += frameCount
    }

    private func deliverPending() {
        guard let buffer = pending else { return }
        pending = nil
        onBuffer(buffer)
    }

    private static func inputFormat(of deviceID: AudioDeviceID) -> AVAudioFormat? {
        var address = AudioObjectPropertyAddress(kAudioDevicePropertyStreamFormat, scope: kAudioObjectPropertyScopeInput)
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &description) == noErr,
              description.mSampleRate > 0, description.mChannelsPerFrame > 0, description.mBytesPerFrame > 0
        else { return nil }
        // AVAudioFormat requires a layout for more than two channels.
        let layout = description.mChannelsPerFrame > 2
            ? AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | description.mChannelsPerFrame)
            : nil
        return AVAudioFormat(streamDescription: &description, channelLayout: layout)
    }
}
