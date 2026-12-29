import Foundation

extension PreparedDiarization {
    /// Local A-B-A changes that can be lost when B has too little speech for an embedding.
    /// Window speaker indices are unrelated. Only the time of the change can be voted on.
    public var shortResponses: [Range<Double>] {
        let observations = windows.flatMap(Self.responses).sorted { $0.span.lowerBound < $1.span.lowerBound }
        guard let last = windows.last?.windowIndex, observations.count >= 2 else { return [] }
        let step = Double(OfflineDiarizerConfig.samplesPerStep) / Double(OfflineDiarizerConfig.sampleRate)
        let duration = Double(OfflineDiarizerConfig.samplesPerWindow) / Double(OfflineDiarizerConfig.sampleRate)
        var accepted: [Range<Double>] = []
        var index = 0
        while index < observations.count {
            let reference = observations[index].span
            var votes: [Int: Range<Double>] = [:]
            var next = index
            index += 1
            while next < observations.count {
                let item = observations[next]
                guard item.span.lowerBound - reference.lowerBound <= 0.25 else { break }
                if abs(item.span.upperBound - reference.upperBound) <= 0.25 {
                    votes[item.window] = item.span
                }
                next += 1
            }
            // An outlier with an early start and a late end must not consume later matching votes.
            guard votes.count >= 2 else { continue }
            let start = votes.values.map(\.lowerBound).sorted()[votes.count / 2]
            let end = votes.values.map(\.upperBound).sorted()[votes.count / 2]
            // Count only windows with room for speech on both sides. A single dissenting window is
            // common near an edge, but the result needs at least two thirds of the eligible windows.
            let firstPossible = max(0, Int(ceil((end + Self.context - duration) / step)))
            let lastPossible = min(last, Int(floor((start - Self.context) / step)))
            guard votes.count * 3 >= 2 * (lastPossible - firstPossible + 1),
                start >= (accepted.last?.upperBound ?? 0)
            else { continue }
            accepted.append(start..<end)
            index = next
        }
        return accepted
    }

    private struct Run {
        let speaker: UInt8
        let start: Int
        var end: Int
        var speech: Int
    }

    private struct Observation {
        let window: Int
        let span: Range<Double>
    }

    private static let context = 0.45

    private static func responses(in window: WindowActivity) -> [Observation] {
        let tick = OfflineDiarizerConfig.frameDuration
        var runs: [Run] = []
        for (frame, speaker) in window.frames.enumerated() where speaker.nonzeroBitCount == 1 {
            if let last = runs.last, last.speaker == speaker, Double(frame - last.end) * tick < 0.35 {
                runs[runs.count - 1].end = frame + 1
                runs[runs.count - 1].speech += 1
            } else {
                runs.append(Run(speaker: speaker, start: frame, end: frame + 1, speech: 1))
            }
        }
        runs.removeAll { Double($0.speech) * tick < 0.1 }
        guard runs.count >= 3 else { return [] }
        var result: [Observation] = []
        for i in 1..<(runs.count - 1) {
            let (a, b, c) = (runs[i - 1], runs[i], runs[i + 1])
            guard a.speaker == c.speaker, b.speaker != a.speaker,
                Double(min(a.speech, c.speech)) * tick >= context,
                Double(max(b.start - a.end, c.start - b.end)) * tick <= 1.6,
                Double(b.speech) * tick >= 0.32, Double(b.end - b.start) * tick <= 4.5,
                !window.frames[b.start..<b.end].contains(where: { $0.nonzeroBitCount > 1 })
            else { continue }
            let start = window.startSeconds + Double(b.start) * tick
            let end = window.startSeconds + Double(b.end) * tick
            result.append(Observation(window: window.windowIndex, span: start..<end))
        }
        return result
    }
}
