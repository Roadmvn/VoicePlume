import Foundation

public protocol AudioSampleSource: Sendable {
    var sampleCount: Int { get }
    /// Copies up to `count` samples from `offset`, and leaves the rest of `destination` untouched past the end.
    func copySamples(
        into destination: UnsafeMutablePointer<Float>,
        offset: Int,
        count: Int
    ) throws
}

/// A 16-bit mono WAV file read in place: no conversion, no temporary copy, and no more memory for a
/// longer recording.
public struct DiskBackedAudioSampleSource: AudioSampleSource {
    private let mappedData: Data
    private let dataOffset: Int
    public let sampleCount: Int

    /// - Parameter url: 16-bit PCM, one channel, 16 kHz. Anything else throws `AudioSourceError.unsupportedFormat`.
    public init(wav url: URL) throws {
        mappedData = try Data(contentsOf: url, options: .alwaysMapped)
        guard let layout = PcmWavLayout.parse(mappedData, sampleRate: 16_000) else {
            throw AudioSourceError.unsupportedFormat
        }
        dataOffset = layout.dataOffset
        sampleCount = layout.sampleCount
    }

    public func copySamples(
        into destination: UnsafeMutablePointer<Float>,
        offset: Int,
        count: Int
    ) throws {
        let available = min(sampleCount - offset, count)
        guard offset >= 0, available > 0 else { return }
        mappedData.withUnsafeBytes { rawBuffer in
            // The data chunk may sit at an odd byte offset relative to the
            // page; load each sample unaligned.
            let base = rawBuffer.baseAddress!.advanced(by: dataOffset + offset * 2)
            let scale = Float(1) / 32768
            for index in 0..<available {
                let sample = base.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)
                destination[index] = Float(Int16(littleEndian: sample)) * scale
            }
        }
    }
}

public enum AudioSourceError: Error {
    case unsupportedFormat
}

/// The layout of a RIFF/WAVE file whose samples can be read in place: 16-bit
/// PCM, one channel, at the given sample rate. Anything else (other rates,
/// stereo, float, compressed, non-wav) returns nil.
struct PcmWavLayout: Equatable {
    let dataOffset: Int
    let sampleCount: Int

    static func parse(_ data: Data, sampleRate: Int) -> PcmWavLayout? {
        return data.withUnsafeBytes { raw -> PcmWavLayout? in
            guard raw.count >= 12, tag(raw, 0) == "RIFF", tag(raw, 8) == "WAVE" else { return nil }
            var formatOK = false
            var cursor = 12
            while cursor + 8 <= raw.count {
                let chunk = tag(raw, cursor)
                let size = Int(raw.loadUnaligned(fromByteOffset: cursor + 4, as: UInt32.self).littleEndian)
                let body = cursor + 8
                if chunk == "fmt " {
                    guard body + 16 <= raw.count else { return nil }
                    let formatTag = raw.loadUnaligned(fromByteOffset: body, as: UInt16.self).littleEndian
                    let channels = raw.loadUnaligned(fromByteOffset: body + 2, as: UInt16.self).littleEndian
                    let rate = raw.loadUnaligned(fromByteOffset: body + 4, as: UInt32.self).littleEndian
                    let bits = raw.loadUnaligned(fromByteOffset: body + 14, as: UInt16.self).littleEndian
                    // 1 = PCM; 0xFFFE = WAVE_FORMAT_EXTENSIBLE, whose sub-format GUID starts with the PCM tag.
                    var pcm = formatTag == 1
                    if formatTag == 0xFFFE, size >= 40, body + 26 <= raw.count {
                        pcm = raw.loadUnaligned(fromByteOffset: body + 24, as: UInt16.self).littleEndian == 1
                    }
                    formatOK = pcm && channels == 1 && Int(rate) == sampleRate && bits == 16
                } else if chunk == "data" {
                    guard formatOK else { return nil }
                    let available = min(size, raw.count - body)
                    return PcmWavLayout(dataOffset: body, sampleCount: available / 2)
                }
                cursor = body + size + (size & 1)
            }
            return nil
        }
    }

    private static func tag(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> String {
        guard offset + 4 <= raw.count else { return "" }
        return String(decoding: raw[offset..<offset + 4], as: UTF8.self)
    }
}
