@preconcurrency import CoreML
import Foundation

/// Finds which local speakers talk in each frame of each window of a recording.
struct OfflineSegmentationProcessor {

    /// Local speakers of each class the powerset model can answer: nobody, one of three, two of three.
    private static let classSpeakers: [UInt8] = [0b000, 0b001, 0b010, 0b100, 0b011, 0b101, 0b110]

    /// - Parameter windowHandler: Receives each window as soon as it is ready.
    func process(
        audioSource: AudioSampleSource,
        segmentationModel: MLModel,
        windowHandler: (WindowActivity) -> Void
    ) async throws -> [WindowActivity] {
        let windowSamples = OfflineDiarizerConfig.samplesPerWindow
        let stepSamples = OfflineDiarizerConfig.samplesPerStep
        let windowCount = (audioSource.sampleCount + stepSamples - 1) / stepSamples
        guard windowCount > 0 else { throw OfflineDiarizationError.noSpeechDetected }

        var windows: [WindowActivity] = []
        windows.reserveCapacity(windowCount)
        var audioArray: MLMultiArray?

        for batchStart in stride(from: 0, to: windowCount, by: OfflineDiarizerConfig.segmentationBatchSize) {
            try Task.checkCancellation()
            let batch = batchStart..<min(batchStart + OfflineDiarizerConfig.segmentationBatchSize, windowCount)

            // The last batch can be shorter; the model reads exactly the windows it is given.
            if audioArray?.shape[0].intValue != batch.count {
                audioArray = try ANEMemoryUtils.createAlignedArray(
                    shape: [NSNumber(value: batch.count), 1, NSNumber(value: windowSamples)])
            }
            guard let audioArray else { continue }
            let audio = audioArray.dataPointer.assumingMemoryBound(to: Float.self)
            // Zeros past the end of the recording.
            audio.update(repeating: 0, count: batch.count * windowSamples)
            for window in batch {
                try audioSource.copySamples(
                    into: audio + (window - batchStart) * windowSamples, offset: window * stepSamples,
                    count: windowSamples)
            }

            let output = try await segmentationModel.prediction(
                from: ZeroCopyFeatureProvider(["audio": audioArray]), options: MLPredictionOptions())
            guard let logits = output.featureValue(for: "log_probs")?.multiArrayValue, logits.dataType == .float32,
                logits.shape.map(\.intValue)
                    == [batch.count, OfflineDiarizerConfig.framesPerWindow, Self.classSpeakers.count]
            else {
                throw OfflineDiarizationError.processingFailed("Unexpected segmentation output")
            }

            for window in batch {
                let activity = WindowActivity(
                    windowIndex: window, frames: Self.speakers(in: logits, window: window - batchStart))
                windows.append(activity)
                windowHandler(activity)
            }
        }
        return windows
    }

    /// Binary speaker activation from argmax classification, as in the pyannote reference.
    private static func speakers(in logits: MLMultiArray, window: Int) -> [UInt8] {
        let strides = logits.strides.map(\.intValue)
        let start = logits.dataPointer.assumingMemoryBound(to: Float.self) + window * strides[0]
        return (0..<OfflineDiarizerConfig.framesPerWindow).map { frame in
            var bestClass = 0
            var bestValue = -Float.greatestFiniteMagnitude
            for candidate in classSpeakers.indices {
                let value = start[frame * strides[1] + candidate * strides[2]]
                if value > bestValue {
                    bestValue = value
                    bestClass = candidate
                }
            }
            return classSpeakers[bestClass]
        }
    }
}
