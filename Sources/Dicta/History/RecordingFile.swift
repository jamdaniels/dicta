import AVFoundation

/// Saves and reads a dictation's audio next to the history database. AAC keeps speech
/// clear at roughly a tenth of the size of WAV.
enum RecordingFile {
    enum FormatError: Error {
        case unsupportedFormat
    }

    /// Writes 16 kHz mono samples and returns the new file's name.
    static func write(samples: [Float], to directory: URL) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = UUID().uuidString + ".m4a"
        let url = directory.appendingPathComponent(fileName)
        do {
            try encode(samples: samples, to: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return fileName
    }

    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(file.length)
        ) else { throw FormatError.unsupportedFormat }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw FormatError.unsupportedFormat }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    private static func encode(samples: [Float], to url: URL) throws {
        // Releasing the file on return is what finalizes it.
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ])
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(samples.count)
        ), let channel = buffer.floatChannelData?[0] else {
            throw FormatError.unsupportedFormat
        }
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel.update(from: base, count: source.count)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buffer)
    }
}
