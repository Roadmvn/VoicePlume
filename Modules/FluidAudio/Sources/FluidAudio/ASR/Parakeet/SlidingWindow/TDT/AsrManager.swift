@preconcurrency import CoreML
import Foundation

/// Transcribes a recording with Parakeet TDT v3.
public actor AsrManager {
    nonisolated let models: AsrModels
    /// Windows of a recording decoded at the same time.
    nonisolated let parallelChunkConcurrency: Int
    /// Sentence-final punctuation ids resolved from the vocabulary (issue #905).
    let punctuationTokenIds: Set<Int>
    let predictionOptions = MLPredictionOptions()

    public init(models: AsrModels, parallelChunkConcurrency: Int) {
        self.models = models
        self.parallelChunkConcurrency = max(1, parallelChunkConcurrency)
        punctuationTokenIds = ASRConstants.punctuationTokenIds(in: models.vocabulary)
    }

    nonisolated func makeWorkerClone() -> AsrManager {
        AsrManager(models: models, parallelChunkConcurrency: parallelChunkConcurrency)
    }

    /// Transcribe a 16-bit mono WAV file at 16 kHz.
    ///
    /// The file is memory-mapped and decoded window by window, so memory does not grow with its length.
    ///
    /// - Parameters:
    ///   - url: The audio file
    ///   - language: Optional language hint for script-aware token filtering. When set, top-K tokens
    ///     that don't match the language's script are skipped in favor of matching candidates.
    ///   - progress: Receives the share of the recording read so far, then 1 at the end.
    /// - Returns: The tokens of the transcript, in time order
    public nonisolated func transcribeDiskBacked(
        _ url: URL,
        language: Language?,
        progress: @Sendable (Double) -> Void
    ) async throws -> [TokenTiming] {
        let source = try DiskBackedAudioSampleSource(wav: url)
        guard source.sampleCount >= ASRConstants.minimumRequiredSamples else { throw ASRError.invalidAudioData }
        let timings = try await ChunkProcessor(sampleSource: source)
            .process(using: self, progress: progress, language: language)
        progress(1)
        return timings
    }

    /// Times and text of merged tokens, in chronological order.
    ///
    /// `<unk>` emissions are dropped: the vocabulary lacked the character, and a transcript never contains it.
    nonisolated func tokenTimings(for tokens: [ChunkProcessor.TokenWindow]) -> [TokenTiming] {
        let vocabulary = models.vocabulary
        let sorted =
            tokens
            .filter { vocabulary[$0.token] != ASRConstants.sentencePieceUnknownToken }
            .sorted { $0.timestamp < $1.timestamp }

        let frameDuration = ASRConstants.secondsPerEncoderFrame

        // TDT emission-delay correction: tokens are emitted ~1 encoder frame after
        // the acoustic event (median offsetStart = +1 frame on earnings22 across
        // both v2 and v3). Shift each token's frame index down by one.
        let emissionDelayFrames = 1

        return sorted.enumerated().map { index, token in
            let startTime = TimeInterval(max(0, token.timestamp - emissionDelayFrames)) * frameDuration

            // Use the decoded token duration if there is one, else the next token's start.
            let endTime: TimeInterval
            if token.duration > 0 {
                endTime = startTime + max(TimeInterval(token.duration) * frameDuration, frameDuration)
            } else if index < sorted.count - 1 {
                let nextStartTime =
                    TimeInterval(max(0, sorted[index + 1].timestamp - emissionDelayFrames)) * frameDuration
                endTime = max(nextStartTime, startTime + frameDuration)
            } else {
                endTime = startTime + frameDuration
            }

            let piece = vocabulary[token.token] ?? "token_\(token.token)"
            return TokenTiming(
                token: piece.replacingOccurrences(of: ASRConstants.sentencePieceWordBoundary, with: " "),
                startTime: startTime,
                endTime: endTime,
                confidence: token.confidence
            )
        }
    }
}
