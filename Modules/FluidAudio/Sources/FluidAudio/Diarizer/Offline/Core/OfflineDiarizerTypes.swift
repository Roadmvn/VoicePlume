import Foundation

/// Errors surfaced by the offline diarization pipeline.
public enum OfflineDiarizationError: Error, LocalizedError {
    case processingFailed(String)
    case noSpeechDetected

    public var errorDescription: String? {
        switch self {
        case .processingFailed(let message):
            return "Processing failed: \(message)"
        case .noSpeechDetected:
            return "No speech detected in audio"
        }
    }
}

/// Values of pyannote's community-1 pipeline, and the shapes of its Core ML models.
enum OfflineDiarizerConfig {
    static let sampleRate = 16_000
    /// The models read 10 s windows, one every 2 s.
    static let samplesPerWindow = 160_000
    static let samplesPerStep = 32_000
    /// Segmentation frames in one window.
    static let framesPerWindow = 589
    static let frameDuration = 10.0 / Double(framesPerWindow)
    /// Speakers the segmentation model tells apart inside one window.
    static let localSpeakers = 3

    /// Windows per segmentation model call. Peak memory grows with it: a window adds about 13 MB,
    /// and larger batches neither change the output nor run faster.
    static let segmentationBatchSize = 8
    /// Windows per FBANK call and embeddings per PLDA call.
    static let embeddingBatchSize = 32
    /// Minimum fraction of a window's frames a local speaker must be active alone to receive an
    /// embedding (pyannote's `min_active_ratio`). Speakers below it get no embedding, so their
    /// frames receive no cluster votes and are absorbed into another speaker.
    static let minActiveRatio = 0.2

    /// Euclidean distance threshold for unit-normalized embeddings, applied directly as the AHC
    /// dendrogram cut distance (pyannote parity): larger values merge more aggressively.
    static let clusteringThreshold = 0.6
    /// VBx warm-start parameters (Fa controls precision, Fb controls recall). Fa is 0.1 rather
    /// than pyannote's 0.07: with the PLDA scale applied once (#1251), 0.07 merged quiet speakers
    /// on real calls, while AMI DER is the same at both (#1277).
    static let warmStartFa = 0.1
    static let warmStartFb = 0.8
    static let maxVBxIterations = 20
    static let convergenceTolerance = 1e-4

    /// Same-speaker segments this close are joined.
    static let minGapDuration = 0.1
    /// Shorter segments are dropped.
    static let minSegmentDuration: Float = 1.0
}

/// Which local speakers are active in each frame of one window: bit `n` is set when speaker `n`
/// is. One byte per frame, where nested arrays of weights took 120 MB for an hour of audio.
struct WindowActivity: Sendable {
    let windowIndex: Int
    let frames: [UInt8]

    var startSeconds: Double {
        Double(windowIndex * OfflineDiarizerConfig.samplesPerStep) / Double(OfflineDiarizerConfig.sampleRate)
    }
}

/// The voice of one local speaker in one window.
struct TimedEmbedding: Sendable {
    let windowIndex: Int
    let speakerIndex: Int
    let embedding256: [Float]
    let rho128: [Double]
}

/// Result of deterministic segmentation and embedding extraction. Pass it to
/// `OfflineDiarizerManager.cluster(_:numSpeakers:exclusiveSegments:)`, as many times as needed.
public struct PreparedDiarization: Sendable {
    let windows: [WindowActivity]
    let embeddings: [TimedEmbedding]
}

/// "Who spoke when": one turn of one speaker.
public struct TimedSpeakerSegment: Sendable {
    public let speakerId: String
    public let startTimeSeconds: Float
    public let endTimeSeconds: Float

    public init(speakerId: String, startTimeSeconds: Float, endTimeSeconds: Float) {
        self.speakerId = speakerId
        self.startTimeSeconds = startTimeSeconds
        self.endTimeSeconds = endTimeSeconds
    }
}
