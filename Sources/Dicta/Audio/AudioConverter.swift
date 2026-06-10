@preconcurrency import AVFoundation

final class DictaAudioConverter {
    enum ConverterError: Error {
        case unsupportedFormat
        case conversionFailed
    }

    func convert(buffer: AVAudioPCMBuffer) throws -> [Float] {
        guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false) else {
            throw ConverterError.unsupportedFormat
        }
        guard let converter = AVAudioConverter(from: buffer.format, to: targetFormat) else {
            throw ConverterError.unsupportedFormat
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
                outStatus.pointee = .endOfStream
                return nil
            }
            inputState.didProvideInput = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, let channel = output.floatChannelData?[0] else {
            throw error ?? ConverterError.conversionFailed
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }
}
