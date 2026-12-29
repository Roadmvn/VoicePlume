import Foundation

/// pyannote-parity constrained assignment (`constrained_argmax`): within a
/// segmentation chunk, distinct local speakers must map to distinct clusters.
/// Plain per-embedding argmax lets two speakers who share a chunk both snap to
/// the same centroid, silently absorbing one speaker's turns into the other's.
enum ConstrainedClusterAssignment {

    /// Assigns each embedding to a cluster, maximizing total similarity per
    /// chunk under the one-cluster-per-local-speaker constraint.
    ///
    /// - Parameters:
    ///   - scores: Per-embedding similarity against each cluster centroid
    ///     (higher is better; non-finite values rank below all finite ones).
    ///   - windowIndices: Window index of each embedding (parallel to `scores`).
    /// - Returns: Cluster index per embedding, or `nil` when a window holds more
    ///   local speakers than there are clusters and the slot is dropped
    ///   (matching pyannote, which leaves such slots unassigned).
    static func assign(scores: [[Double]], windowIndices: [Int]) -> [Int?] {
        var assignments = [Int?](repeating: nil, count: scores.count)
        for rows in Dictionary(grouping: scores.indices, by: { windowIndices[$0] }).values {
            let assigned = HungarianAssignment.maxScoreAssignment(scores: rows.map { scores[$0] })
            for (row, cluster) in zip(rows, assigned) where cluster >= 0 {
                assignments[row] = cluster
            }
        }

        return assignments
    }
}
