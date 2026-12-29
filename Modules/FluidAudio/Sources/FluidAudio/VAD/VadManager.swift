@preconcurrency import CoreML
import Foundation

/// Finds speech in 16 kHz mono samples with the Silero VAD model.
public struct VadManager: Sendable {

    /// The model reads 4096 new samples (256 ms) after the last 64 of the previous chunk.
    private static let chunkSize = 4096
    private static let contextSize = 64
    private static let stateSize = 128
    private static let sampleRate = 16_000

    /// Probability from which a chunk is speech, and under which it is silence again.
    private static let threshold: Float = 0.85
    private static let negativeThreshold: Float = threshold - 0.15
    private static let minSpeechSamples = Int(0.15 * Double(sampleRate))
    private static let minSilenceSamples = Int(0.75 * Double(sampleRate))
    private static let speechPadSamples = Int(0.1 * Double(sampleRate))
    /// Segments stay under 14 s, padding included: the ASR model reads 15 s.
    private static let maxSpeechSamples = 14 * sampleRate - chunkSize - 2 * speechPadSamples
    /// A longer segment is split at its longest silence of at least this length, one under
    /// `silenceThresholdForSplit` if possible.
    private static let minSilenceAtMaxSpeech = Int(0.098 * Double(sampleRate))
    private static let silenceThresholdForSplit: Float = 0.3

    private let vadModel: MLModel

    public init(vadModel: MLModel) {
        self.vadModel = vadModel
    }

    /// Segment samples into speech regions using Silero-style timestamp extraction.
    /// - Parameter samples: 16kHz mono PCM samples.
    /// - Returns: Speech regions, slightly padded on both sides.
    public func segmentSpeech(_ samples: [Float]) throws -> [VadSegment] {
        detectSpeechSampleRanges(probabilities: try speechProbabilities(samples), audioLengthSamples: samples.count)
            .map {
                VadSegment(
                    startTime: Double($0.start) / Double(Self.sampleRate),
                    endTime: Double($0.end) / Double(Self.sampleRate))
            }
    }

    /// Speech probability of each chunk.
    private func speechProbabilities(_ samples: [Float]) throws -> [Float] {
        // Context, then the chunk. The first context is silence.
        let audioArray = try ANEMemoryUtils.createAlignedArray(
            shape: [1, NSNumber(value: Self.contextSize + Self.chunkSize)])
        let hiddenState = try ANEMemoryUtils.createAlignedArray(
            shape: [1, NSNumber(value: Self.stateSize)])
        let cellState = try ANEMemoryUtils.createAlignedArray(
            shape: [1, NSNumber(value: Self.stateSize)])
        let input = ZeroCopyFeatureProvider([
            "audio_input": audioArray, "hidden_state": hiddenState, "cell_state": cellState,
        ])
        let context = audioArray.dataPointer.assumingMemoryBound(to: Float.self)
        let chunk = context + Self.contextSize

        return try stride(from: 0, to: samples.count, by: Self.chunkSize).map { start in
            try Task.checkCancellation()
            let count = min(Self.chunkSize, samples.count - start)
            samples.withUnsafeBufferPointer { chunk.update(from: $0.baseAddress! + start, count: count) }
            // Repeat the last sample instead of zeros to avoid energy distortion.
            (chunk + count).update(repeating: chunk[count - 1], count: Self.chunkSize - count)

            // Core ML's outputs are autoreleased: thousands of chunks would pile up.
            let probability = try autoreleasepool {
                let output = try vadModel.prediction(from: input)
                guard let speech = output.featureValue(for: "vad_output")?.multiArrayValue,
                    let newHiddenState = output.featureValue(for: "new_hidden_state")?.multiArrayValue,
                    let newCellState = output.featureValue(for: "new_cell_state")?.multiArrayValue
                else { throw VadError.modelProcessingFailed("Missing output") }
                for (state, newState) in [(hiddenState, newHiddenState), (cellState, newCellState)] {
                    state.dataPointer.assumingMemoryBound(to: Float.self)
                        .update(from: newState.dataPointer.assumingMemoryBound(to: Float.self), count: Self.stateSize)
                }
                return speech.dataPointer.assumingMemoryBound(to: Float.self)[0]
            }
            context.update(from: context + Self.chunkSize, count: Self.contextSize)
            return probability
        }
    }

    // MARK: - Silero-inspired state machine

    private func detectSpeechSampleRanges(
        probabilities: [Float],
        audioLengthSamples: Int
    ) -> [(start: Int, end: Int)] {
        struct CandidateSilence {
            let start: Int
            let duration: Int
            let minProbability: Float
        }

        var triggered = false
        var currentSpeechStart = 0
        var tempEnd: Int?
        var tempSilenceMinProb: Float?
        var possibleEnds: [CandidateSilence] = []
        var speeches: [(start: Int, end: Int)] = []

        func flushCurrentSpeechEnd(_ endSample: Int) {
            guard endSample - currentSpeechStart >= Self.minSpeechSamples else { return }
            speeches.append((start: currentSpeechStart, end: min(endSample, audioLengthSamples)))
        }

        for (index, prob) in probabilities.enumerated() {
            let frameStart = index * Self.chunkSize

            if prob >= Self.threshold {
                if let tempEndSample = tempEnd {
                    let silenceDuration = frameStart - tempEndSample
                    if silenceDuration > Self.minSilenceAtMaxSpeech {
                        let candidate = CandidateSilence(
                            start: tempEndSample,
                            duration: silenceDuration,
                            minProbability: tempSilenceMinProb ?? 1.0
                        )
                        possibleEnds.append(candidate)
                    }
                }
                tempEnd = nil
                tempSilenceMinProb = nil

                if !triggered {
                    triggered = true
                    currentSpeechStart = frameStart
                    continue
                }
            }

            if triggered, frameStart - currentSpeechStart > Self.maxSpeechSamples {
                let quietEnough = possibleEnds.filter { $0.minProbability <= Self.silenceThresholdForSplit }
                let split = (quietEnough.isEmpty ? possibleEnds : quietEnough).max { $0.duration < $1.duration }

                flushCurrentSpeechEnd(split?.start ?? frameStart)

                triggered = false
                if let split, split.start + split.duration < frameStart {
                    currentSpeechStart = split.start + split.duration
                    triggered = true
                }

                possibleEnds.removeAll()
                tempEnd = nil
                tempSilenceMinProb = nil

                if !triggered {
                    continue
                }
            }

            if prob < Self.negativeThreshold && triggered {
                if tempEnd == nil { tempEnd = frameStart }
                tempSilenceMinProb = min(tempSilenceMinProb ?? prob, prob)
                if let startSilence = tempEnd, frameStart - startSilence >= Self.minSilenceSamples {
                    flushCurrentSpeechEnd(startSilence)
                    triggered = false
                    tempEnd = nil
                    tempSilenceMinProb = nil
                    possibleEnds.removeAll()
                    continue
                }
            }
        }

        if triggered {
            flushCurrentSpeechEnd(audioLengthSamples)
        }

        let speechPadSamples = Self.speechPadSamples
        var adjusted = speeches
        for index in adjusted.indices {
            if index == 0 {
                adjusted[index].start = max(0, adjusted[index].start - speechPadSamples)
            }

            if index < adjusted.count - 1 {
                let silence = adjusted[index + 1].start - adjusted[index].end
                if silence < 2 * speechPadSamples {
                    let half = silence / 2
                    adjusted[index].end = min(audioLengthSamples, adjusted[index].end + half)
                    adjusted[index + 1].start = max(0, adjusted[index + 1].start - half)
                } else {
                    adjusted[index].end = min(audioLengthSamples, adjusted[index].end + speechPadSamples)
                    adjusted[index + 1].start = max(0, adjusted[index + 1].start - speechPadSamples)
                }
            } else {
                adjusted[index].end = min(audioLengthSamples, adjusted[index].end + speechPadSamples)
            }
        }

        return adjusted.filter { $0.end > $0.start }
    }
}
