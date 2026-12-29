/// Token-and-Duration Transducer (TDT) Decoder
///
/// This decoder implements NVIDIA's TDT algorithm from the Parakeet model family.
/// TDT extends the RNN-T (Recurrent Neural Network Transducer) by adding duration prediction,
/// allowing the model to "jump" multiple audio frames at once, significantly improving speed.
///
/// Key concepts:
/// - **Token prediction**: What character/subword to emit
/// - **Duration prediction**: How many audio frames to skip before next prediction
/// - **Blank tokens**: Special tokens (ID=8192) indicating no speech/silence
/// - **Inner loop**: Optimized processing of consecutive blank tokens
///
/// Algorithm flow:
/// 1. Process audio frame through encoder (done before this decoder)
/// 2. Combine encoder frame + decoder state in joint network
/// 3. Predict token AND duration (frames to skip)
/// 4. If blank token: enter inner loop to skip silence quickly WITHOUT updating decoder
/// 5. If non-blank: emit token, update decoder LSTM, advance by duration
/// 6. Repeat until all audio frames processed
///
/// Performance optimizations:
/// - ANE (Apple Neural Engine) aligned memory for 2-3x speedup
/// - Zero-copy array operations where possible
/// - Cached decoder outputs to avoid redundant computation
/// - SIMD operations for argmax using Accelerate framework
/// - **Intentional decoder state reuse for blanks** (key optimization)

import CoreML
import Foundation

struct TdtDecoderV3 {

    private let modelInference = TdtModelInference()

    // English-exclusive whole-word token IDs used by applyEnglishBlocklist.
    // Space-prefixed SentencePiece tokens that are essentially impossible in French prose.
    static let englishBlocklistIds: Set<Int> = [
        506, 1502,  // ' the', ' The'
        575, 1976,  // ' and', ' And'
        2530,  // ' they'
        1180, 3247,  // ' you', ' You'
        1868,  // ' with'
        1050, 7603,  // ' that', ' That'
        1974, 5831,  // ' this', ' This'
        1647,  // ' have'
        3109,  // ' from'
        924, 4020,  // ' was', ' Was'
        4250,  // ' were'
        1714,  // ' are'
        4908,  // ' been'
        4223,  // ' would'
        6167,  // ' could'
        2783,  // ' will'
        4396,  // ' their'
        3357,  // ' there'
        4611,  // ' when'
        3470,  // ' what'
        6843,  // ' where'
        4333,  // ' which'
        4980,  // ' who'
        1491,  // ' not'
        3592, 2681,  // ' But', ' but'
        1960,  // ' So'. Modifié pour ce projet : 547, ' so', retiré, voir MODIFICATIONS.
        2336,  // ' It'
        750, 1842,  // ' we', ' We'
        3285,  // ' our'
        3629,  // ' your'
        1103,  // ' my'
        4384,  // ' him'
        1535,  // ' her'
        4421,  // ' them'
        5726,  // ' these'
    ]

    /// Execute TDT decoding and return tokens with emission timestamps
    ///
    /// This is the main entry point for the decoder. It processes encoder frames sequentially,
    /// predicting tokens and their durations, while maintaining decoder LSTM state.
    ///
    /// - Parameters:
    ///   - encoderOutput: 3D tensor [batch=1, hidden_dim=1024, time_frames] from encoder
    ///   - encoderSequenceLength: Number of valid frames in encoderOutput (rest is padding)
    ///   - actualAudioFrames: Number of frames the window's audio covers
    ///   - globalFrameOffset: Encoder frame of the recording where the window starts
    ///   - emitTokensAfterGlobalFrame: Tokens before this frame are decoded but not emitted
    ///
    /// - Note: Frame indices can be converted to time: frame_index * 0.08 = time_in_seconds
    func decodeWithTimings(
        encoderOutput: MLMultiArray,
        encoderSequenceLength: Int,
        actualAudioFrames: Int,
        models: AsrModels,
        isLastChunk: Bool,
        flushPendingTokens: Bool,
        globalFrameOffset: Int,
        language: Language?,
        punctuationTokenIds: Set<Int>,
        emitTokensAfterGlobalFrame: Int?
    ) throws -> TdtHypothesis {
        var hypothesis = TdtHypothesis()
        // Early exit for very short audio (< 160ms)
        guard encoderSequenceLength > 1 else { return hypothesis }
        // Use the minimum of encoder sequence length and actual audio frames to avoid processing padding
        let effectiveSequenceLength = min(encoderSequenceLength, actualAudioFrames)
        guard effectiveSequenceLength > 0 else { return hypothesis }
        let lastTimestep = effectiveSequenceLength - 1

        let vocabulary = models.vocabulary
        let blankId = TdtConfig.blankId
        // Script-filtering consumes top-K; skip the extraction when the caller
        // didn't provide a language, so joint runs don't pay for K-length
        // array allocations they'll never use.
        let needsTopK = language != nil

        // Build a stride-aware view so we can access encoder frames without extra copies
        let encoderFrames = try EncoderFrameView(encoderOutput: encoderOutput, validLength: encoderSequenceLength)

        let reusableTargetArray = try MLMultiArray(shape: [1, 1] as [NSNumber], dataType: .int32)
        let reusableTargetLengthArray = try MLMultiArray(shape: [1] as [NSNumber], dataType: .int32)
        reusableTargetLengthArray[0] = NSNumber(value: 1)

        // Preallocate joint input tensors and a reusable provider to avoid per-step allocations.
        let encoderHidden = ASRConstants.encoderHiddenSize
        let reusableEncoderStep = try ANEMemoryUtils.createAlignedArray(
            shape: [1, NSNumber(value: encoderHidden), 1])
        let reusableDecoderStep = try ANEMemoryUtils.createAlignedArray(
            shape: [1, NSNumber(value: ASRConstants.decoderHiddenSize), 1])
        let jointInput = ReusableJointInputProvider(encoderStep: reusableEncoderStep, decoderStep: reusableDecoderStep)
        // Cache frequently used stride for copying encoder frames
        let encDestStride = reusableEncoderStep.strides.map { $0.intValue }[1]
        let encDestPtr = reusableEncoderStep.dataPointer.bindMemory(to: Float.self, capacity: encoderHidden)

        // Preallocate small output backings for joint outputs (token_id, token_prob, duration)
        // Joint model scalar outputs are shaped [1 x 1 x 1] in the model description
        let tokenIdBacking = try MLMultiArray(shape: [1, 1, 1] as [NSNumber], dataType: .int32)
        let tokenProbBacking = try MLMultiArray(shape: [1, 1, 1] as [NSNumber], dataType: .float32)
        let durationBacking = try MLMultiArray(shape: [1, 1, 1] as [NSNumber], dataType: .int32)
        let topKBackings = try TdtModelInference.topKOutputBackings(for: models.joint)

        /// Run the joint network on one encoder frame and the prepared decoder step.
        func decide(at timeIndex: Int) throws -> TdtJointDecision {
            try modelInference.runJointPrepared(
                encoderFrames: encoderFrames,
                timeIndex: timeIndex,
                model: models.joint,
                encoderDestPtr: encDestPtr,
                encoderDestStride: encDestStride,
                inputProvider: jointInput,
                tokenIdBacking: tokenIdBacking,
                tokenProbBacking: tokenProbBacking,
                durationBacking: durationBacking,
                topKBackings: topKBackings,
                needsTopK: needsTopK
            )
        }

        /// The token, its probability and its duration once the language rules are applied.
        func filteredDecision(at timeIndex: Int) throws -> (label: Int, score: Float, duration: Int) {
            let decision = try decide(at: timeIndex)
            var label = decision.token
            var score = TdtDurationMapping.clampProbability(decision.probability)
            if let language, let topKIds = decision.topKIds, let topKLogits = decision.topKLogits {
                Self.tokenLanguageFilter(
                    label: &label, score: &score, topKIds: topKIds, topKLogits: topKLogits, language: language,
                    vocabulary: vocabulary, blankId: blankId)
                if Self.englishBlocklistApplies(to: language) {
                    Self.applyEnglishBlocklist(
                        label: &label, score: &score, topKIds: topKIds, topKLogits: topKLogits,
                        vocabulary: vocabulary, blankId: blankId)
                }
            }
            return (label, score, try TdtDurationMapping.mapDurationBin(decision.durationBin))
        }

        /// Feed a token to the decoder LSTM and prepare its projection for the joint network.
        /// Only non-blank tokens update the decoder - this is key!
        var state = try TdtDecoderState()
        func updateDecoder(with token: Int) throws {
            let step = try modelInference.runDecoder(
                token: token,
                state: state,
                model: models.decoder,
                targetArray: reusableTargetArray,
                targetLengthArray: reusableTargetLengthArray
            )
            state = step.newState
            guard let projection = step.output.featureValue(for: "decoder")?.multiArrayValue else {
                throw ASRError.processingFailed("Invalid decoder output")
            }
            try modelInference.normalizeDecoderProjection(projection, into: reusableDecoderStep)
        }

        func emit(_ token: Int, at timestamp: Int, score: Float, duration: Int) {
            if Self.shouldEmitToken(
                emissionTimestamp: timestamp, emitTokensAfterGlobalFrame: emitTokensAfterGlobalFrame)
            {
                hypothesis.tokens.append(token)
                hypothesis.timestamps.append(timestamp)
                hypothesis.confidences.append(score)
                hypothesis.durations.append(duration)
            } else {
                hypothesis.suppressedCount += 1
            }
        }

        // Prime the decoder with the Start-of-Sequence token, which initializes
        // the LSTM's language model context. In RNN-T/TDT, blank serves as SOS.
        try updateDecoder(with: blankId)

        // Current position in encoder frames (advances by duration)
        var timeIndices = 0
        var safeTimeIndices = 0
        var activeMask = true

        // Variables for preventing infinite token emission at same timestamp
        // This handles edge cases where model gets stuck predicting many tokens
        // without advancing through audio (force-blank mechanism)
        var lastEmissionTimestamp = -1
        var emissionsAtThisTimestamp = 0
        let maxSymbolsPerStep = TdtConfig.maxSymbolsPerStep
        var tokensProcessedThisChunk = 0  // Track tokens per chunk to prevent runaway decoding

        // ===== MAIN DECODING LOOP =====
        // Process each encoder frame until we've consumed all audio
        while activeMask {
            try Task.checkCancellation()

            // Predict token (what to emit) and duration (how many frames to skip)
            var (label, score, duration) = try filteredDecision(at: safeTimeIndices)
            var blankMask = (label == blankId)  // Is this a blank (silence) token?

            // Prevent repeated non-blank emissions at the same frame when duration=0.
            if !blankMask && duration == 0
                && timeIndices == lastEmissionTimestamp
                && emissionsAtThisTimestamp >= 1
            {
                duration = 1
            }

            // Prevent infinite loops when blank has duration=0.
            if blankMask && duration == 0 {
                duration = 1
            }

            // Advance through audio frames based on predicted duration
            var timeIndicesCurrentLabels = timeIndices  // Remember where this token was emitted
            timeIndices += duration  // Jump forward by predicted duration
            safeTimeIndices = min(timeIndices, lastTimestep)  // Bounds check

            activeMask = timeIndices < effectiveSequenceLength  // Continue if more frames
            var advanceMask = activeMask && blankMask  // Enter inner loop for blank tokens

            // ===== INNER LOOP: OPTIMIZED BLANK PROCESSING =====
            // When we predict a blank token, we enter this loop to quickly skip
            // through consecutive silence/non-speech frames.
            //
            // IMPORTANT DESIGN DECISION:
            // We intentionally REUSE the prepared decoder step from outside the loop.
            // This is NOT a bug - it's a key optimization based on the principle that
            // blank tokens (silence) should not change the language model context.
            //
            // Why this works:
            // - Blanks represent absence of speech, not linguistic content
            // - The decoder LSTM tracks language context (what words came before)
            // - Silence doesn't change what words were spoken
            // - So we keep the same decoder state until we find actual speech
            while advanceMask {
                try Task.checkCancellation()
                timeIndicesCurrentLabels = timeIndices

                (label, score, duration) = try filteredDecision(at: safeTimeIndices)
                blankMask = (label == blankId)

                // Same duration=0 fix for inner loop.
                if blankMask && duration == 0 {
                    duration = 1
                }

                // Advance by duration regardless of blank/non-blank
                // This is the ORIGINAL and CORRECT logic
                timeIndices += duration
                safeTimeIndices = min(timeIndices, lastTimestep)
                activeMask = timeIndices < effectiveSequenceLength
                advanceMask = activeMask && blankMask  // Exit loop if non-blank found
            }
            // ===== END INNER LOOP =====

            // Process non-blank token: emit it and update decoder state
            if activeMask && label != blankId {
                // Check per-chunk token limit to prevent runaway decoding
                tokensProcessedThisChunk += 1
                if tokensProcessedThisChunk > TdtConfig.maxTokensPerChunk {
                    break
                }

                emit(label, at: timeIndicesCurrentLabels + globalFrameOffset, score: score, duration: duration)

                // CRITICAL: Update decoder LSTM with the new token
                // This updates the language model context for better predictions
                // NOTE: We update the decoder state regardless of whether we emit the token
                // to maintain proper language model context
                try updateDecoder(with: label)

                if timeIndicesCurrentLabels == lastEmissionTimestamp {
                    emissionsAtThisTimestamp += 1
                } else {
                    lastEmissionTimestamp = timeIndicesCurrentLabels
                    emissionsAtThisTimestamp = 1
                }

                // Force-blank mechanism: Prevent infinite token emission at same timestamp
                // If we've emitted too many tokens without advancing frames,
                // force advancement to prevent getting stuck
                if emissionsAtThisTimestamp >= maxSymbolsPerStep {
                    let forcedAdvance = 1
                    timeIndices = min(timeIndices + forcedAdvance, lastTimestep)
                    safeTimeIndices = min(timeIndices, lastTimestep)
                    emissionsAtThisTimestamp = 0
                    lastEmissionTimestamp = -1
                }
            }

            // Update activeMask for next iteration
            activeMask = timeIndices < effectiveSequenceLength
        }

        // ===== PENDING-TOKEN FLUSH =====
        // Force emission of any pending tokens once the encoder frames are
        // exhausted. Always on for the last chunk. The batch chunker also
        // asks for it on an interior window whose tail is a pause: the model
        // emits a sentence-final mark at the next speech onset, so a window
        // that ends inside the pause after a sentence would otherwise never
        // emit it, and the next window starts past the sentence and cannot
        // (issue #1110, `ChunkProcessor.flushesPendingTokens`).
        guard flushPendingTokens else { return hypothesis }

        var additionalSteps = 0
        var consecutiveBlanks = 0
        var finalProcessingTimeIndices = timeIndices

        // Continue until we get consecutive blanks or hit max steps
        while additionalSteps < maxSymbolsPerStep && consecutiveBlanks < TdtConfig.consecutiveBlankLimit {
            try Task.checkCancellation()

            // Use sliding window approach: try different frames near the boundary
            // to capture tokens that might be emitted at frame boundaries
            let frameVariations = [
                min(finalProcessingTimeIndices, encoderFrames.count - 1),
                min(effectiveSequenceLength - 1, encoderFrames.count - 1),
                min(max(0, effectiveSequenceLength - 2), encoderFrames.count - 1),
            ]
            // Script filtering is not needed here: this loop is blank/punct-dominated
            // (issue #512 Polish samples: 0 filter swaps across 7 clips).
            let decision = try decide(at: frameVariations[additionalSteps % frameVariations.count])
            let token = decision.token
            let duration = try TdtDurationMapping.mapDurationBin(decision.durationBin)

            if token == blankId {
                consecutiveBlanks += 1
            } else {
                // An interior window flushes only what its pause left
                // pending: a mark, or the end of the word in progress. A
                // new word at its last frame is not in its audio (a
                // trailing "nine" over digital silence), so the flush
                // stops there.
                if !isLastChunk,
                    !Self.interiorFlushKeeps(token, vocabulary: vocabulary, punctuationTokenIds: punctuationTokenIds)
                {
                    break
                }
                consecutiveBlanks = 0  // Reset on non-blank

                // Use the current processing position for timestamp, ensuring it doesn't exceed bounds
                emit(
                    token, at: min(finalProcessingTimeIndices, effectiveSequenceLength - 1) + globalFrameOffset,
                    score: TdtDurationMapping.clampProbability(decision.probability), duration: duration)
                try updateDecoder(with: token)
            }

            // Advance processing position by predicted duration, but clamp to bounds
            finalProcessingTimeIndices = min(finalProcessingTimeIndices + max(1, duration), effectiveSequenceLength)
            additionalSteps += 1
        }
        return hypothesis
    }

    /// Whether the pending-token flush of an interior window keeps `token`
    /// (issue #1110): a sentence-final mark, or a piece that does not start a
    /// new word, such as a comma or the end of the word in progress.
    static func interiorFlushKeeps(
        _ token: Int,
        vocabulary: [Int: String],
        punctuationTokenIds: Set<Int>
    ) -> Bool {
        if punctuationTokenIds.contains(token) { return true }
        guard let piece = vocabulary[token] else { return false }
        return !isWordBoundary(piece)
    }

    internal static func shouldEmitToken(
        emissionTimestamp: Int,
        emitTokensAfterGlobalFrame: Int?
    ) -> Bool {
        guard let emitTokensAfterGlobalFrame else { return true }
        return emissionTimestamp >= emitTokensAfterGlobalFrame
    }

    // MARK: - Private Helper Methods

    /// The blocklist is French-only: its token list was tuned against French
    /// prose (#630), and the same ids are core vocabulary elsewhere — Dutch
    /// ' we'/' was', German ' so', Italian ' so' — so running it for every
    /// non-English Latin language corrupts clean speech (#840).
    static func englishBlocklistApplies(to language: Language) -> Bool {
        language == .french
    }

    /// When the target language is French and the winning token is in the
    /// English-exclusive blocklist, replace it with the highest-logit top-K
    /// token that is not in the blocklist.
    ///
    /// This runs AFTER `tokenLanguageFilter` (which only distinguishes
    /// Latin from Cyrillic and leaves English/French ambiguous). It targets
    /// the spontaneous-speech translation phenomenon where the model falls back
    /// to its English prior on acoustically ambiguous frames.
    static func applyEnglishBlocklist(
        label: inout Int,
        score: inout Float,
        topKIds: [Int],
        topKLogits: [Float],
        vocabulary: [Int: String],
        blankId: Int
    ) {
        guard label != blankId, englishBlocklistIds.contains(label) else { return }

        var bestIdx = -1
        var bestLogit: Float = -.infinity
        for i in 0..<min(topKIds.count, topKLogits.count) {
            let id = topKIds[i]
            let logit = topKLogits[i]
            guard id != blankId, !englishBlocklistIds.contains(id) else { continue }
            if let text = vocabulary[id], TokenLanguageFilter.matches(text, script: .latin) {
                if bestIdx < 0 || logit > bestLogit {
                    bestLogit = logit
                    bestIdx = i
                }
            }
        }

        guard bestIdx >= 0 else { return }
        label = topKIds[bestIdx]

        var maxLogit: Float = -.infinity
        for l in topKLogits { if l > maxLogit { maxLogit = l } }
        var sumExp: Float = 0
        for l in topKLogits { sumExp += expf(l - maxLogit) }
        score = sumExp > 0 ? expf(bestLogit - maxLogit) / sumExp : 0
    }

    /// Replace `label`/`score` with the best right-language top-K candidate
    /// when the joint's top-1 token is in the wrong language for `language`.
    /// No-op when the prediction is already right.
    ///
    /// Blanks are excluded from replacement — substituting silence via top-K
    /// would hallucinate speech, and some vocabs map blankId to an empty string
    /// which would otherwise slip through the `!matches(...)` guard.
    private static func tokenLanguageFilter(
        label: inout Int,
        score: inout Float,
        topKIds: [Int],
        topKLogits: [Float],
        language: Language,
        vocabulary: [Int: String],
        blankId: Int
    ) {
        guard label != blankId,
            let tokenText = vocabulary[label],
            !TokenLanguageFilter.matches(tokenText, language: language),
            let filtered = TokenLanguageFilter.filterTopK(
                topKIds: topKIds,
                topKLogits: topKLogits,
                vocabulary: vocabulary,
                language: language
            )
        else { return }

        label = filtered.tokenId
        score = TdtDurationMapping.clampProbability(filtered.probability)
    }
}
