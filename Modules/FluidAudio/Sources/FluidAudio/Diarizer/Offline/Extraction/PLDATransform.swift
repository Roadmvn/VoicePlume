@preconcurrency import CoreML
import Foundation

/// Maps voice embeddings to the PLDA space VBx clusters in, with the Core ML model exported from
/// pyannote.
struct PLDATransform {
    let pldaRhoModel: MLModel

    private static let embeddingDimension = 256
    static let rhoDimension = 128

    /// Transform 256-dimensional embeddings into 128-dimensional rho features.
    /// - Parameter embeddings: At most `OfflineDiarizerConfig.embeddingBatchSize` of them.
    func transform(_ embeddings: [[Float]]) async throws -> [[Double]] {
        let input = try ANEMemoryUtils.createAlignedArray(
            shape: [NSNumber(value: embeddings.count), NSNumber(value: Self.embeddingDimension)])
        let pointer = input.dataPointer.assumingMemoryBound(to: Float.self)
        for (row, embedding) in embeddings.enumerated() {
            guard embedding.count == Self.embeddingDimension else {
                throw OfflineDiarizationError.processingFailed(
                    "Expected \(Self.embeddingDimension)-dim embeddings, got \(embedding.count)")
            }
            embedding.withUnsafeBufferPointer {
                (pointer + row * Self.embeddingDimension).update(from: $0.baseAddress!, count: Self.embeddingDimension)
            }
        }

        let output = try await pldaRhoModel.prediction(
            from: ZeroCopyFeatureProvider(["embeddings": input]), options: MLPredictionOptions())
        guard let rho = output.featureValue(for: "rho")?.multiArrayValue, rho.dataType == .float32,
            rho.count == embeddings.count * Self.rhoDimension
        else {
            throw OfflineDiarizationError.processingFailed("PldaRho model did not produce rho output")
        }
        let values = UnsafeBufferPointer(
            start: rho.dataPointer.assumingMemoryBound(to: Float.self), count: rho.count)
        return embeddings.indices.map { row in
            values[(row * Self.rhoDimension)..<((row + 1) * Self.rhoDimension)].map(Double.init)
        }
    }
}
