import Foundation

enum PCM16Encoder {
    static func encode(samples: [Float]) -> Data {
        samples.map { sample in
            let scaled = sample <= -1 ? Int16.min : Int16((max(-1, min(1, sample)) * Float(Int16.max)).rounded())
            return scaled.littleEndian
        }.withUnsafeBytes { Data($0) }
    }
}

enum WAVEncoder {
    static func encodeMonoPCM16(samples: [Float], sampleRate: Int = 16_000) -> Data {
        let pcm = PCM16Encoder.encode(samples: samples)
        let byteRate = sampleRate * 2
        let blockAlign: UInt16 = 2
        let bitsPerSample: UInt16 = 16

        var data = Data()
        data.reserveCapacity(44 + pcm.count)
        data.appendUTF8("RIFF")
        data.appendLittleEndian(UInt32(36 + pcm.count))
        data.appendUTF8("WAVE")
        data.appendUTF8("fmt ")
        data.appendLittleEndian(UInt32(16))
        data.appendLittleEndian(UInt16(1))
        data.appendLittleEndian(UInt16(1))
        data.appendLittleEndian(UInt32(sampleRate))
        data.appendLittleEndian(UInt32(byteRate))
        data.appendLittleEndian(blockAlign)
        data.appendLittleEndian(bitsPerSample)
        data.appendUTF8("data")
        data.appendLittleEndian(UInt32(pcm.count))
        data.append(pcm)
        return data
    }
}

extension Data {
    mutating func appendUTF8(_ value: String) {
        append(contentsOf: value.utf8)
    }

    fileprivate mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { bytes in
            append(contentsOf: bytes)
        }
    }
}
