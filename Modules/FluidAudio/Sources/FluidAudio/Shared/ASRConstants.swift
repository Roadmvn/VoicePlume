import Foundation

/// Constants for ASR audio processing and frame calculations
enum ASRConstants {
    /// Audio sample rate expected by ASR models
    static let sampleRate: Int = 16_000

    /// Maximum audio samples supported by CoreML encoder (15 s)
    static let maxModelSamples: Int = 240_000

    /// Shortest recording accepted (0.3 s).
    static let minimumRequiredSamples = 4_800

    /// Mel-spectrogram hop size in samples (10ms at 16kHz)
    static let melHopSize: Int = 160

    /// Encoder subsampling factor (8x downsampling from mel frames to encoder frames)
    static let encoderSubsampling: Int = 8

    /// Size of encoder hidden representation for Parakeet-TDT models
    static let encoderHiddenSize: Int = 1024

    /// Size of decoder hidden state for Parakeet-TDT models
    static let decoderHiddenSize: Int = 640

    /// Samples per encoder frame (melHopSize * encoderSubsampling)
    /// Each encoder frame represents ~80ms of audio at 16kHz
    static let samplesPerEncoderFrame: Int = melHopSize * encoderSubsampling  // 1280

    /// Duration of one encoder frame in seconds (80ms)
    static let secondsPerEncoderFrame: Double = Double(samplesPerEncoderFrame) / Double(sampleRate)  // 0.08

    /// Sentence-final punctuation pieces resolved by text: ASCII `.` `?` `!`
    /// plus the ideographic full stop and full-width marks the Japanese
    /// vocabulary uses (`。` is token 1 there; `?` `!` stay ASCII in it).
    static let sentenceFinalPunctuation: Set<String> = [".", "?", "!", "。", "？", "！"]

    /// Resolve the sentence-final punctuation token ids (`.` `?` `!`) from a
    /// loaded vocabulary. A piece matches with or without a leading word
    /// boundary (`▁` or the space it is normalized to).
    static func punctuationTokenIds(in vocabulary: [Int: String]) -> Set<Int> {
        var ids: Set<Int> = []
        for (id, piece) in vocabulary {
            var core = Substring(piece)
            if core.hasPrefix(sentencePieceWordBoundary) {
                core = core.dropFirst(sentencePieceWordBoundary.count)
            } else if core.hasPrefix(" ") {
                core = core.dropFirst()
            }
            if sentenceFinalPunctuation.contains(String(core)) {
                ids.insert(id)
            }
        }
        return ids
    }

    /// SentencePiece word-boundary marker (U+2581 LOWER ONE EIGHTH BLOCK).
    /// Prefixes tokens that begin a new word in BPE/Unigram tokenization.
    static let sentencePieceWordBoundary: String = "▁"

    /// SentencePiece unknown piece (id 0 in the Parakeet vocabularies). Never part of a transcript.
    static let sentencePieceUnknownToken: String = "<unk>"

    /// Calculate encoder frames from audio samples using proper ceiling division
    /// - Parameter samples: Number of audio samples
    /// - Returns: Number of encoder frames
    static func calculateEncoderFrames(from samples: Int) -> Int {
        return Int(ceil(Double(samples) / Double(samplesPerEncoderFrame)))
    }
}

/// Whether a piece starts a new word: SentencePiece marks it with `▁`, or the space it is normalized to.
func isWordBoundary(_ token: String) -> Bool {
    token.hasPrefix(ASRConstants.sentencePieceWordBoundary) || token.hasPrefix(" ")
}

/// The piece without its leading `▁` or space.
func stripWordBoundaryPrefix(_ token: String) -> String {
    isWordBoundary(token) ? String(token.dropFirst()) : token
}
