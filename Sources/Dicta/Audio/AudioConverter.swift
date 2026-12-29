@preconcurrency import AVFoundation

final class DictaAudioConverter {
    enum ConverterError: Error {
        case unsupportedFormat
        case conversionFailed
    }

    private var cachedConverter: AVAudioConverter?
    private var cachedInputFormat: AVAudioFormat?
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)

    func convert(buffer: AVAudioPCMBuffer) throws -> [Float] {
        guard let targetFormat else {
            throw ConverterError.unsupportedFormat
        }
        var drained: [Float] = []
        let converter: AVAudioConverter
        if let cachedConverter, cachedInputFormat == buffer.format {
            converter = cachedConverter
        } else {
            guard let fresh = AVAudioConverter(from: buffer.format, to: targetFormat) else {
                throw ConverterError.unsupportedFormat
            }
            // Always the first channel; the default map is silent beyond stereo.
            fresh.channelMap = [0]
            if cachedConverter != nil {
                drained = flush()
            }
            cachedConverter = fresh
            cachedInputFormat = buffer.format
            converter = fresh
        }

        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            throw ConverterError.unsupportedFormat
        }

        final class InputState: @unchecked Sendable {
            var didProvideInput = false
        }
        let inputState = InputState()
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if inputState.didProvideInput {
                // .noDataNow (not .endOfStream): the converter is reused for the
                // next buffer, and ending the stream finalizes a sample-rate
                // converter so later calls yield no output.
                outStatus.pointee = .noDataNow
                return nil
            }
            inputState.didProvideInput = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, let channel = output.floatChannelData?[0] else {
            throw error ?? ConverterError.conversionFailed
        }
        let converted = Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
        return drained.isEmpty ? converted : drained + converted
    }

    /// Drains the samples the rate converter is still holding internally
    /// (~50–70 ms). Call once when the stream ends; the converter is reset
    /// afterwards and will be recreated for the next stream.
    func flush() -> [Float] {
        guard let converter = cachedConverter, let targetFormat else { return [] }
        cachedConverter = nil
        cachedInputFormat = nil
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 8192) else { return [] }
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            outStatus.pointee = .endOfStream
            return nil
        }
        guard status != .error, error == nil, let channel = output.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }
}
