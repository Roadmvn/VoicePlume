import Foundation

/// Joins the windows' clustered local speakers into one timeline of speaker turns.
struct OfflineReconstruction {
    let clusterCount: Int
    let exclusiveSegments: Bool

    /// - Parameter clusters: Cluster of each local speaker of each window, `nil` for one that got no embedding.
    func buildSegments(windows: [WindowActivity], clusters: [[Int?]]) -> [TimedSpeakerSegment] {
        let frameDuration = OfflineDiarizerConfig.frameDuration
        let end = (windows.last?.startSeconds ?? 0) + Double(OfflineDiarizerConfig.framesPerWindow) * frameDuration
        let totalFrames = max(1, Int(ceil(end / frameDuration)))

        // Votes of the windows covering each frame, one row of clusters per frame.
        var votes = [UInt16](repeating: 0, count: totalFrames * clusterCount)
        var activeSpeakers = [UInt16](repeating: 0, count: totalFrames)
        var coveringWindows = [UInt16](repeating: 0, count: totalFrames)

        for (window, windowClusters) in zip(windows, clusters) {
            // Two local speakers of one cluster give it a single vote.
            let speakersByCluster = (0..<clusterCount).map { cluster in
                windowClusters.enumerated().reduce(UInt8(0)) { $1.element == cluster ? $0 | 1 << $1.offset : $0 }
            }
            for (frameIndex, speakers) in window.frames.enumerated() {
                let frameStart = window.startSeconds + Double(frameIndex) * frameDuration
                let frame = min(max(Int((frameStart / frameDuration).rounded()), 0), totalFrames - 1)
                activeSpeakers[frame] += UInt16(speakers.nonzeroBitCount)
                coveringWindows[frame] += 1
                for cluster in 0..<clusterCount where speakers & speakersByCluster[cluster] != 0 {
                    votes[frame * clusterCount + cluster] += 1
                }
            }
        }

        let mostSpeakers = min(clusterCount, OfflineDiarizerConfig.localSpeakers)
        var turnStarts = [Double?](repeating: nil, count: clusterCount)
        var segments: [TimedSpeakerSegment] = []

        func closeTurn(of cluster: Int, at end: Double) {
            guard let start = turnStarts[cluster] else { return }
            segments.append(
                TimedSpeakerSegment(
                    speakerId: "S\(cluster + 1)", startTimeSeconds: Float(start), endTimeSeconds: Float(end)))
            turnStarts[cluster] = nil
        }

        for frame in 0..<totalFrames {
            var speakerCount = 0
            if coveringWindows[frame] > 0 {
                let average = Double(activeSpeakers[frame]) / Double(coveringWindows[frame])
                speakerCount = min(Int(average.rounded(.toNearestOrEven)), mostSpeakers)
            }
            // Take as many clusters as the frame has speakers, as pyannote does, even when a
            // second one has no votes (its local speaker had too little clean speech for an
            // embedding). In a real overlap a guess never scores worse than leaving the
            // speaker out: wrong turns a miss into confusion, right removes it. Requiring votes
            // raised DER on the AMI test set from 20.3% to 21.2% (#1049).
            let row = frame * clusterCount
            let selected = (0..<clusterCount)
                .sorted { (votes[row + $1], $0) < (votes[row + $0], $1) }
                .prefix(speakerCount)

            let frameStart = Double(frame) * frameDuration
            for cluster in 0..<clusterCount {
                if !selected.contains(cluster) {
                    closeTurn(of: cluster, at: frameStart)
                } else if turnStarts[cluster] == nil {
                    turnStarts[cluster] = frameStart
                }
            }
        }
        for cluster in 0..<clusterCount {
            closeTurn(of: cluster, at: Double(totalFrames - 1) * frameDuration + frameDuration)
        }

        let turns = mergeSegments(segments).filter {
            $0.endTimeSeconds - $0.startTimeSeconds >= OfflineDiarizerConfig.minSegmentDuration
        }.sorted(by: Self.startsBefore)
        return exclusiveSegments ? excludeOverlaps(in: turns) : turns
    }

    /// Start order. Ties go by end, then speaker, to keep the output deterministic.
    private static func startsBefore(_ lhs: TimedSpeakerSegment, _ rhs: TimedSpeakerSegment) -> Bool {
        (lhs.startTimeSeconds, lhs.endTimeSeconds, lhs.speakerId)
            < (rhs.startTimeSeconds, rhs.endTimeSeconds, rhs.speakerId)
    }

    private func mergeSegments(_ segments: [TimedSpeakerSegment]) -> [TimedSpeakerSegment] {
        var merged: [TimedSpeakerSegment] = []
        for segment in segments.sorted(by: Self.startsBefore) {
            if let last = merged.last, segment.speakerId == last.speakerId,
                Double(segment.startTimeSeconds) - Double(last.endTimeSeconds) <= OfflineDiarizerConfig.minGapDuration
            {
                merged[merged.count - 1] = TimedSpeakerSegment(
                    speakerId: last.speakerId, startTimeSeconds: last.startTimeSeconds,
                    endTimeSeconds: max(last.endTimeSeconds, segment.endTimeSeconds))
            } else {
                merged.append(segment)
            }
        }
        return merged
    }

    /// A segment that starts while the previous one is still active starts when that one ends, and
    /// is dropped if less than `minSegmentDuration` is left.
    private func excludeOverlaps(in segments: [TimedSpeakerSegment]) -> [TimedSpeakerSegment] {
        var kept: [TimedSpeakerSegment] = []
        for segment in segments {
            let start = max(segment.startTimeSeconds, kept.last?.endTimeSeconds ?? segment.startTimeSeconds)
            guard segment.endTimeSeconds - start >= OfflineDiarizerConfig.minSegmentDuration else { continue }
            kept.append(
                TimedSpeakerSegment(
                    speakerId: segment.speakerId, startTimeSeconds: start, endTimeSeconds: segment.endTimeSeconds))
        }
        return kept
    }
}
