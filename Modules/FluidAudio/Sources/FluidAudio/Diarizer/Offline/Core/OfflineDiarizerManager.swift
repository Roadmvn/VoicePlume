import Accelerate
import Foundation

/// Separates the voices of a recording, as pyannote's community-1 pipeline does.
public struct OfflineDiarizerManager: Sendable {
    private let models: OfflineDiarizerModels

    public init(models: OfflineDiarizerModels) {
        self.models = models
    }

    /// Runs deterministic segmentation and embedding extraction over `audioSource`.
    ///
    /// - Parameter progress: Receives `(windowsProcessed, totalWindows)` after each segmentation window.
    public func prepare(
        audioSource: AudioSampleSource,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> PreparedDiarization {
        let (stream, continuation) = AsyncThrowingStream<WindowActivity, Error>.makeStream()
        let total = max(
            1,
            (audioSource.sampleCount + OfflineDiarizerConfig.samplesPerStep - 1) / OfflineDiarizerConfig.samplesPerStep)

        async let windows = {
            do {
                let windows = try await OfflineSegmentationProcessor().process(
                    audioSource: audioSource, segmentationModel: models.segmentationModel
                ) { window in
                    progress(window.windowIndex + 1, total)
                    continuation.yield(window)
                }
                continuation.finish()
                return windows
            } catch {
                continuation.finish(throwing: error)
                throw error
            }
        }()
        let embeddings = try await OfflineEmbeddingExtractor(models: models)
            .extractEmbeddings(audioSource: audioSource, windows: stream)
        return PreparedDiarization(windows: try await windows, embeddings: embeddings)
    }

    /// Clusters and reconstructs a prepared diarization without repeating model inference.
    ///
    /// - Parameters:
    ///   - numSpeakers: Number of speakers to look for; `nil` lets the pipeline decide. Treated as
    ///     a target, not a guarantee: when it differs from the auto-detected count, embeddings are
    ///     re-clustered with K-Means to this count, but downstream assignment may leave some
    ///     clusters unused.
    ///   - exclusiveSegments: Trim or drop later segments so that only one speaker is active at any
    ///     given time. `false` keeps overlapping speech, like pyannote's main output.
    public func cluster(
        _ prepared: PreparedDiarization,
        numSpeakers: Int?,
        exclusiveSegments: Bool
    ) throws -> [TimedSpeakerSegment] {
        let embeddings = prepared.embeddings
        guard !embeddings.isEmpty else { throw OfflineDiarizationError.noSpeechDetected }

        let features = embeddings.map { $0.embedding256.map(Double.init) }
        // Every embedding comes from a window its speaker holds alone for at least
        // `minActiveRatio` of the time, which is what pyannote asks of the ones that train.
        let finite = embeddings.indices.filter { embeddings[$0].embedding256.allSatisfy(\.isFinite) }
        let training = finite.isEmpty ? Array(embeddings.indices) : finite
        let trainingFeatures = training.map { features[$0] }

        let clustering = try VBxClustering(psi: models.pldaPsi).refine(
            rhoFeatures: training.map { embeddings[$0].rho128 },
            trainingEmbeddings: trainingFeatures,
            initialClusters: try AHCClustering().cluster(embeddingFeatures: trainingFeatures),
            numSpeakers: numSpeakers
        )
        let centroids =
            clustering.forcedCentroids ?? Self.centroids(of: trainingFeatures, clustering: clustering)
        let scores = Self.centroidScores(features: features, centroids: centroids)
        // pyannote parity: constrain co-window speakers to distinct clusters, but
        // not when the count was forced via K-Means — the constraint can then
        // artificially inflate the number of speakers.
        let assignments =
            clustering.forcedCentroids == nil && centroids.count > 1
            ? ConstrainedClusterAssignment.assign(scores: scores, windowIndices: embeddings.map(\.windowIndex))
            : scores.map(Self.bestIndex)

        var clusters = [[Int?]](
            repeating: [Int?](repeating: nil, count: OfflineDiarizerConfig.localSpeakers),
            count: prepared.windows.count)
        for (embedding, cluster) in zip(embeddings, assignments) {
            clusters[embedding.windowIndex][embedding.speakerIndex] = cluster
        }
        return OfflineReconstruction(clusterCount: centroids.count, exclusiveSegments: exclusiveSegments)
            .buildSegments(windows: prepared.windows, clusters: clusters)
    }

    /// Mean embedding of each cluster VBx kept, weighted by its responsibilities.
    private static func centroids(of embeddings: [[Double]], clustering: VBxOutput) -> [[Double]] {
        clustering.activeClusters.map { cluster in
            var sum = [Double](repeating: 0, count: embeddings[0].count)
            var total = 0.0
            for (embedding, responsibilities) in zip(embeddings, clustering.gamma) {
                let weight = responsibilities[cluster]
                guard weight > 0 else { continue }
                total += weight
                cblas_daxpy(Int32(sum.count), weight, embedding, 1, &sum, 1)
            }
            return total > 0 ? sum.map { $0 / total } : sum
        }
    }

    /// Cosine similarity of every embedding against every centroid.
    private static func centroidScores(features: [[Double]], centroids: [[Double]]) -> [[Double]] {
        let normalizedCentroids = centroids.map(normalize)
        return features.map { feature in
            let normalized = normalize(feature)
            return normalizedCentroids.map { dot(normalized, $0) }
        }
    }

    private static func bestIndex(_ scores: [Double]) -> Int {
        var bestIndex = 0
        var bestScore = -Double.infinity
        for (index, score) in scores.enumerated() where score > bestScore {
            bestScore = score
            bestIndex = index
        }
        return bestIndex
    }

    private static func normalize(_ vector: [Double]) -> [Double] {
        let sumSquares = dot(vector, vector)
        guard sumSquares > 0 else { return vector }
        var scale = 1.0 / sqrt(sumSquares)
        var normalized = [Double](repeating: 0, count: vector.count)
        vDSP_vsmulD(vector, 1, &scale, &normalized, 1, vDSP_Length(vector.count))
        return normalized
    }

    private static func dot(_ lhs: [Double], _ rhs: [Double]) -> Double {
        var result = 0.0
        vDSP_dotprD(lhs, 1, rhs, 1, &result, vDSP_Length(lhs.count))
        return result
    }
}
