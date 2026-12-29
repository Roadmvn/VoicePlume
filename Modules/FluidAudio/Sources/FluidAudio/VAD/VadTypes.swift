import Foundation

/// A stretch of speech, in seconds from the start of the samples.
public struct VadSegment: Sendable {
    public let startTime: TimeInterval
    public let endTime: TimeInterval
}

public enum VadError: Error, LocalizedError {
    case modelProcessingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelProcessingFailed(let message):
            return "Model processing failed: \(message)"
        }
    }
}
