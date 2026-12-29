@preconcurrency import CoreML
import Foundation

/// Turns the solo speech of each local speaker into a voice embedding.
struct OfflineEmbeddingExtractor {
    let models: OfflineDiarizerModels

    func extractEmbeddings(
        audioSource: AudioSampleSource,
        windows: AsyncThrowingStream<WindowActivity, Error>
    ) async throws -> [TimedEmbedding] {
        let batchSize = OfflineDiarizerConfig.embeddingBatchSize
        let pldaTransform = PLDATransform(pldaRhoModel: models.pldaRhoModel)

        var embeddings: [TimedEmbedding] = []
        var pending: [(windowIndex: Int, speakerIndex: Int, embedding: [Float])] = []
        var batch: [(window: WindowActivity, audio: MLMultiArray)] = []

        func flushPending() async throws {
            guard !pending.isEmpty else { return }
            let rho = try await pldaTransform.transform(pending.map(\.embedding))
            for (voice, rho128) in zip(pending, rho) {
                embeddings.append(
                    TimedEmbedding(
                        windowIndex: voice.windowIndex, speakerIndex: voice.speakerIndex,
                        embedding256: voice.embedding, rho128: rho128))
            }
            pending.removeAll(keepingCapacity: true)
        }

        func flushBatch() async throws {
            guard !batch.isEmpty else { return }
            // Core ML's outputs are autoreleased, and this task can run for long without giving its
            // thread back: without these pools they would pile up.
            let features = try autoreleasepool { try runFbankBatch(audioArrays: batch.map(\.audio)) }
            for ((window, _), fbankFeatures) in zip(batch, features) {
                for speakerIndex in 0..<OfflineDiarizerConfig.localSpeakers {
                    guard let mask = Self.soloMask(of: speakerIndex, in: window.frames) else { continue }
                    let embedding = try autoreleasepool {
                        try runEmbeddingModel(fbankFeatures: fbankFeatures, mask: mask)
                    }
                    pending.append((window.windowIndex, speakerIndex, embedding))
                    if pending.count == batchSize {
                        try await flushPending()
                    }
                }
            }
            batch.removeAll(keepingCapacity: true)
        }

        for try await window in windows {
            try Task.checkCancellation()
            let audio = try ANEMemoryUtils.createAlignedArray(
                shape: [1, 1, NSNumber(value: OfflineDiarizerConfig.samplesPerWindow)])
            try audioSource.copySamples(
                into: audio.dataPointer.assumingMemoryBound(to: Float.self),
                offset: window.windowIndex * OfflineDiarizerConfig.samplesPerStep,
                count: OfflineDiarizerConfig.samplesPerWindow)
            batch.append((window, audio))
            if batch.count == batchSize {
                try await flushBatch()
            }
        }
        try await flushBatch()
        try await flushPending()
        return embeddings
    }

    /// 1 for each frame where the speaker talks alone, or `nil` when that is too short to
    /// recognize a voice.
    static func soloMask(of speakerIndex: Int, in frames: [UInt8]) -> [Float]? {
        let speaker: UInt8 = 1 << speakerIndex
        guard Double(frames.count { $0 == speaker }) >= OfflineDiarizerConfig.minActiveRatio * Double(frames.count)
        else { return nil }
        return frames.map { $0 == speaker ? 1 : 0 }
    }

    private func runFbankBatch(audioArrays: [MLMultiArray]) throws -> [MLMultiArray] {
        let inputs = MLArrayBatchProvider(array: audioArrays.map { ZeroCopyFeatureProvider(["audio": $0]) })
        let outputs = try models.fbankModel.predictions(from: inputs, options: MLPredictionOptions())
        guard outputs.count == audioArrays.count else {
            throw OfflineDiarizationError.processingFailed(
                "FBANK batch produced \(outputs.count) outputs for \(audioArrays.count) inputs")
        }
        return try audioArrays.enumerated().map { index, audio in
            guard let features = outputs.features(at: index).featureValue(for: "fbank_features")?.multiArrayValue else {
                throw OfflineDiarizationError.processingFailed("FBANK model produced no output")
            }
            recenterOnSignal(features, audio: audio)
            return features
        }
    }

    /// Applies `SilenceAwareFbank` to one `[1, 1, bands, frames]` FBANK output in place.
    private func recenterOnSignal(_ features: MLMultiArray, audio: MLMultiArray) {
        guard features.dataType == .float32, features.shape.count == 4 else { return }
        let silent = SilenceAwareFbank.silentFrames(
            audio: UnsafeBufferPointer(
                start: audio.dataPointer.assumingMemoryBound(to: Float.self), count: audio.count),
            frameCount: features.shape[3].intValue
        )
        SilenceAwareFbank.recenter(
            features: features.dataPointer.assumingMemoryBound(to: Float.self),
            bandCount: features.shape[2].intValue,
            bandStride: features.strides[2].intValue,
            frameStride: features.strides[3].intValue,
            silent: silent
        )
    }

    private func runEmbeddingModel(fbankFeatures: MLMultiArray, mask: [Float]) throws -> [Float] {
        let weights = try ANEMemoryUtils.createAlignedArray(
            shape: [1, NSNumber(value: mask.count)])
        mask.withUnsafeBufferPointer {
            weights.dataPointer.assumingMemoryBound(to: Float.self).update(from: $0.baseAddress!, count: mask.count)
        }
        let output = try models.embeddingModel.prediction(
            from: ZeroCopyFeatureProvider(["fbank_features": fbankFeatures, "weights": weights]),
            options: MLPredictionOptions())
        guard let embedding = output.featureValue(for: "embedding")?.multiArrayValue else {
            throw OfflineDiarizationError.processingFailed("Embedding model produced no output")
        }
        return Array(
            UnsafeBufferPointer(
                start: embedding.dataPointer.assumingMemoryBound(to: Float.self), count: embedding.count))
    }
}
