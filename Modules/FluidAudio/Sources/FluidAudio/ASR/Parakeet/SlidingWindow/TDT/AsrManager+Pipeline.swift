@preconcurrency import CoreML
import Foundation

extension AsrManager {

    /// How the model is told where the audio ends inside the padded input.
    ///
    /// The empty set is the normal path. The flags are recovery perturbations
    /// for a window the model decodes to nothing although it carries speech
    /// (#909): Parakeet TDT v3 has input cuts on which the joint never beats
    /// blank — the fp16 MLX port blanks on the same cuts, so this is the model,
    /// not quantization — and the output is on a knife edge with respect to the
    /// length inputs. Declaring the zero padding valid to the encoder
    /// (`encoderFull`), or to the preprocessor (`preprocessorFull`), or
    /// declaring the audio 0.2 s shorter with that tail silenced (`trimmedTail`),
    /// each flip cuts the others do not, while a good cut is never touched (the
    /// ladder runs only after an empty decode, and the decoder still stops at
    /// the real frames). Every suspicious window gets the whole ladder: a
    /// reduced ladder would lose for good a one-off cut that only a later
    /// policy flips, and nothing cheaper than the model itself tells speech
    /// from music or noise here, so non-speech audio pays up to five extra
    /// passes per window (measured on MUSAN music: see LongTranscription.md).
    struct InferenceLengthPolicy: OptionSet {
        let rawValue: Int
        static let encoderFull = InferenceLengthPolicy(rawValue: 1)
        static let preprocessorFull = InferenceLengthPolicy(rawValue: 2)
        static let trimmedTail = InferenceLengthPolicy(rawValue: 4)
    }

    /// Audio declared absent by `.trimmedTail` (0.2 s).
    static let trimmedTailSamples = ASRConstants.sampleRate / 5
    /// The recovery ladder, in the order it is tried. Trimming costs the final
    /// 0.2 s (covered by the next window's overlap everywhere but at the very
    /// end of a stream), so it comes last, alone and combined.
    static let emptyDecodeRecoveryPolicies: [InferenceLengthPolicy] = [
        .encoderFull, .preprocessorFull, .trimmedTail, [.trimmedTail, .encoderFull], [.trimmedTail, .preprocessorFull],
    ]

    /// Minimum audio behind an empty decode before recovery is attempted (2 s),
    /// and the RMS below which a window counts as silence (about −50 dBFS).
    static let emptyDecodeRecoveryMinimumSamples = 2 * ASRConstants.sampleRate
    static let emptyDecodeRecoveryMinimumRMS: Float = 0.003

    /// Mean token confidence a recovered hypothesis must reach to replace the
    /// empty decode, and the minimum token count. Genuine recoveries of the
    /// reproduced cuts score 0.89–0.93 over 33–62 tokens; the energy gate is a
    /// non-silence test, so a window of music or noise can reach the ladder,
    /// and what the perturbations coax out of it must not be accepted blindly.
    static let emptyDecodeRecoveryMinimumConfidence: Float = 0.7
    static let emptyDecodeRecoveryMinimumTokens = 2

    /// Whether a recovered hypothesis is credible enough to replace an empty
    /// decode: enough tokens, and a mean confidence a hallucination on noise
    /// does not reach. Pure.
    static func recoveryIsCredible(_ hypothesis: TdtHypothesis) -> Bool {
        let confidences = hypothesis.confidences
        guard hypothesis.tokens.count >= emptyDecodeRecoveryMinimumTokens, !confidences.isEmpty else {
            return false
        }
        return confidences.reduce(0, +) / Float(confidences.count) >= emptyDecodeRecoveryMinimumConfidence
    }

    /// Whether an empty decode of `samples` deserves a retry: enough audio,
    /// and not silence. Pure.
    static func shouldRecoverEmptyDecode(samples: [Float]) -> Bool {
        let length = samples.count
        guard length >= emptyDecodeRecoveryMinimumSamples else { return false }
        var energy: Double = 0
        samples.withUnsafeBufferPointer { buffer in
            for index in 0..<length { energy += Double(buffer[index] * buffer[index]) }
        }
        return (energy / Double(length)).squareRoot() >= Double(emptyDecodeRecoveryMinimumRMS)
    }

    /// Decode one window of at most `ASRConstants.maxModelSamples` samples, each time with fresh
    /// decoder state.
    func decodeWindow(
        _ samples: [Float],
        isLastChunk: Bool,
        flushPendingTokens: Bool,
        globalFrameOffset: Int,
        language: Language?,
        emitTokensAfterGlobalFrame: Int?
    ) async throws -> TdtHypothesis {
        func infer(_ policy: InferenceLengthPolicy) async throws -> TdtHypothesis {
            try await runInference(
                samples, lengthPolicy: policy, isLastChunk: isLastChunk, flushPendingTokens: flushPendingTokens,
                globalFrameOffset: globalFrameOffset, language: language,
                emitTokensAfterGlobalFrame: emitTokensAfterGlobalFrame)
        }
        let result = try await infer([])
        guard result.isWholeWindowBlank, Self.shouldRecoverEmptyDecode(samples: samples) else { return result }

        for policy in Self.emptyDecodeRecoveryPolicies {
            let retry = try await infer(policy)
            guard Self.recoveryIsCredible(retry) else { continue }
            return retry
        }
        return result
    }

    private func runInference(
        _ samples: [Float],
        lengthPolicy: InferenceLengthPolicy,
        isLastChunk: Bool,
        flushPendingTokens: Bool,
        globalFrameOffset: Int,
        language: Language?,
        emitTokensAfterGlobalFrame: Int?
    ) async throws -> TdtHypothesis {
        // `.trimmedTail`: declare the audio 0.2 s shorter on a frame boundary and
        // silence the trimmed samples too — the declared length alone leaves
        // their mel frames in the input, and the cut does not flip.
        let trimmedLength =
            max(Self.emptyDecodeRecoveryMinimumSamples, samples.count - Self.trimmedTailSamples)
            / ASRConstants.samplesPerEncoderFrame * ASRConstants.samplesPerEncoderFrame
        let effectiveLength = lengthPolicy.contains(.trimmedTail) ? trimmedLength : samples.count
        let declaredLength = lengthPolicy.contains(.preprocessorFull) ? ASRConstants.maxModelSamples : effectiveLength

        // The window's audio, then zeros up to the model's fixed input.
        let audioArray = try MLMultiArray(shape: [1, NSNumber(value: ASRConstants.maxModelSamples)], dataType: .float32)
        let audio = audioArray.dataPointer.bindMemory(to: Float.self, capacity: ASRConstants.maxModelSamples)
        let kept = min(effectiveLength, samples.count)
        samples.withUnsafeBufferPointer { audio.update(from: $0.baseAddress!, count: kept) }
        (audio + kept).update(repeating: 0, count: ASRConstants.maxModelSamples - kept)
        let audioLength = try MLMultiArray(shape: [1], dataType: .int32)
        audioLength[0] = NSNumber(value: declaredLength)

        try Task.checkCancellation()
        var encoderInput = try await models.preprocessor.prediction(
            from: MLDictionaryFeatureProvider(dictionary: ["audio_signal": audioArray, "audio_length": audioLength]),
            options: predictionOptions
        )
        if lengthPolicy.contains(.encoderFull) {
            encoderInput = try Self.declaringFullMelLength(encoderInput)
        }
        try Task.checkCancellation()
        let encoded = try await models.encoder.prediction(from: encoderInput, options: predictionOptions)
        guard let encoderOutput = encoded.featureValue(for: "encoder")?.multiArrayValue,
            let encoderLength = encoded.featureValue(for: "encoder_length")?.multiArrayValue
        else { throw ASRError.processingFailed("Invalid encoder output") }

        return try TdtDecoderV3().decodeWithTimings(
            encoderOutput: encoderOutput,
            encoderSequenceLength: encoderLength[0].intValue,
            actualAudioFrames: ASRConstants.calculateEncoderFrames(from: effectiveLength),
            models: models,
            isLastChunk: isLastChunk,
            flushPendingTokens: flushPendingTokens,
            globalFrameOffset: globalFrameOffset,
            language: language,
            punctuationTokenIds: punctuationTokenIds,
            emitTokensAfterGlobalFrame: emitTokensAfterGlobalFrame
        )
    }

    /// The encoder input with `mel_length` set to the padded mel frame count,
    /// so the encoder treats the zero padding as valid audio (the
    /// `.encoderFull` recovery policy).
    static func declaringFullMelLength(_ input: MLFeatureProvider) throws -> MLFeatureProvider {
        guard let mel = input.featureValue(for: "mel")?.multiArrayValue,
            let melLength = input.featureValue(for: "mel_length")?.multiArrayValue, mel.shape.count == 3
        else { throw ASRError.processingFailed("Invalid preprocessor output") }
        let full = try MLMultiArray(shape: melLength.shape, dataType: melLength.dataType)
        full[0] = NSNumber(value: mel.shape[2].intValue)
        var features: [String: MLFeatureValue] = [:]
        for name in input.featureNames {
            features[name] = input.featureValue(for: name)
        }
        features["mel_length"] = MLFeatureValue(multiArray: full)
        return try MLDictionaryFeatureProvider(dictionary: features)
    }
}
