import Foundation

/// One token of a transcript. A leading space marks the start of a word.
public struct TokenTiming: Sendable {
    public let token: String
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let confidence: Float

    public init(token: String, startTime: TimeInterval, endTime: TimeInterval, confidence: Float) {
        self.token = token
        self.startTime = startTime
        self.endTime = endTime
        self.confidence = confidence
    }
}

public enum ASRError: Error, LocalizedError {
    case invalidAudioData
    case processingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAudioData:
            return "Invalid audio data provided. Must be at least 300ms of 16kHz audio."
        case .processingFailed(let message):
            return "ASR processing failed: \(message)"
        }
    }
}
