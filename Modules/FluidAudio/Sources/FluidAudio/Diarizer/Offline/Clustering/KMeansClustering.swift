import Accelerate
import Foundation

/// K-Means clustering for forcing a specific number of speakers.
struct KMeansClustering {

    /// Runs K-Means `nInit` times with deterministic seeds (0, 1, …) and returns the centroids of
    /// the lowest-inertia result (sklearn-style `n_init`). Single random-seed init is both
    /// non-deterministic and fragile: it collapses small speakers run-to-run. Best-of-N with fixed
    /// seeds makes the re-clustering both reproducible and robust.
    ///
    /// - Returns: Exactly `numClusters` centroids, or one per embedding when there are fewer.
    static func centroids(
        embeddings: [[Double]],
        numClusters: Int,
        maxIterations: Int = 100,
        nInit: UInt64 = 10
    ) -> [[Double]] {
        guard embeddings.count > numClusters else { return embeddings }
        let normalized = normalizeEmbeddings(embeddings)
        var best: [[Double]] = []
        var bestInertia = Double.infinity
        for seed in 0..<nInit {
            let (assignments, centroids) = run(
                normalized, k: numClusters, maxIterations: maxIterations, seed: seed)
            // inertia = Σ ‖embedding − assigned centroid‖²
            let inertia = zip(normalized, assignments).reduce(0) {
                $0 + euclideanDistanceSquared($1.0, centroids[$1.1])
            }
            if best.isEmpty || inertia < bestInertia {
                bestInertia = inertia
                best = centroids
            }
        }
        return best
    }

    private static func run(
        _ embeddings: [[Double]], k: Int, maxIterations: Int, seed: UInt64
    ) -> (assignments: [Int], centroids: [[Double]]) {
        var rng = SeededRNG(seed: seed)
        var centroids = initializeCentroids(from: embeddings, k: k, rng: &rng)
        var assignments = [Int](repeating: 0, count: embeddings.count)

        for _ in 0..<maxIterations {
            let newAssignments = assignToCentroids(embeddings, centroids: centroids)
            if newAssignments == assignments {
                break
            }
            assignments = newAssignments
            centroids = updateCentroids(
                embeddings: embeddings,
                assignments: assignments,
                k: k,
                dimension: embeddings[0].count,
                rng: &rng
            )
        }
        return (assignments, centroids)
    }

    private static func normalizeEmbeddings(_ embeddings: [[Double]]) -> [[Double]] {
        embeddings.map { embedding in
            var norm: Double = 0
            vDSP_svesqD(embedding, 1, &norm, vDSP_Length(embedding.count))
            norm = sqrt(norm)
            guard norm > 1e-10 else { return embedding }
            var invNorm = 1.0 / norm
            var result = [Double](repeating: 0, count: embedding.count)
            vDSP_vsmulD(embedding, 1, &invNorm, &result, 1, vDSP_Length(embedding.count))
            return result
        }
    }

    private static func initializeCentroids(
        from embeddings: [[Double]],
        k: Int,
        rng: inout SeededRNG
    ) -> [[Double]] {
        var indices = Array(embeddings.indices)
        indices.shuffle(using: &rng)
        return Array(indices.prefix(k).map { embeddings[$0] })
    }

    private static func assignToCentroids(_ embeddings: [[Double]], centroids: [[Double]]) -> [Int] {
        embeddings.map { embedding in
            var bestCluster = 0
            var bestDistance = Double.greatestFiniteMagnitude
            for (idx, centroid) in centroids.enumerated() {
                let dist = euclideanDistanceSquared(embedding, centroid)
                if dist < bestDistance {
                    bestDistance = dist
                    bestCluster = idx
                }
            }
            return bestCluster
        }
    }

    private static func euclideanDistanceSquared(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count else { return Double.greatestFiniteMagnitude }
        var diff = [Double](repeating: 0, count: a.count)
        vDSP_vsubD(b, 1, a, 1, &diff, 1, vDSP_Length(a.count))
        var result: Double = 0
        vDSP_svesqD(diff, 1, &result, vDSP_Length(a.count))
        return result
    }

    private static func updateCentroids(
        embeddings: [[Double]],
        assignments: [Int],
        k: Int,
        dimension: Int,
        rng: inout SeededRNG
    ) -> [[Double]] {
        var sums = [[Double]](repeating: [Double](repeating: 0, count: dimension), count: k)
        var counts = [Int](repeating: 0, count: k)

        for (idx, cluster) in assignments.enumerated() {
            let embedding = embeddings[idx]
            counts[cluster] += 1
            for d in 0..<dimension {
                sums[cluster][d] += embedding[d]
            }
        }

        return (0..<k).map { cluster in
            let count = counts[cluster]
            guard count > 0 else {
                // Empty cluster: reinitialize from random data point (sklearn approach)
                return embeddings.randomElement(using: &rng) ?? sums[cluster]
            }
            var invCount = 1.0 / Double(count)
            var result = [Double](repeating: 0, count: dimension)
            vDSP_vsmulD(sums[cluster], 1, &invCount, &result, 1, vDSP_Length(dimension))
            return result
        }
    }

    /// Seeded random number generator for reproducible clustering.
    /// Uses LCG (Linear Congruential Generator) algorithm.
    struct SeededRNG: RandomNumberGenerator {
        var state: UInt64

        init(seed: UInt64) {
            self.state = seed
        }

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }
}
