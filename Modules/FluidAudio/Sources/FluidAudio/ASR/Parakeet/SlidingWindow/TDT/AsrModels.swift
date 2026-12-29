@preconcurrency import CoreML
import Foundation

/// The four Core ML components of Parakeet TDT v3 and its vocabulary.
public struct AsrModels: Sendable {
    let preprocessor: MLModel
    let encoder: MLModel
    let decoder: MLModel
    let joint: MLModel
    let vocabulary: [Int: String]

    /// Load compiled models from this exact directory. Missing files fail; nothing is downloaded.
    ///
    /// The preprocessor runs on the CPU, where all of its operations land anyway, and every other
    /// component on the Neural Engine.
    public init(directory: URL) throws {
        func component(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units
            configuration.allowLowPrecisionAccumulationOnGPU = true
            return try MLModel(contentsOf: directory.appendingPathComponent(name), configuration: configuration)
        }
        vocabulary = try Self.parseVocabulary(at: directory.appendingPathComponent("parakeet_vocab.json"))
        encoder = try component("Encoder.mlmodelc", .cpuAndNeuralEngine)
        preprocessor = try component("Preprocessor.mlmodelc", .cpuOnly)
        decoder = try component("Decoder.mlmodelc", .cpuAndNeuralEngine)
        joint = try component("JointDecisionv3.mlmodelc", .cpuAndNeuralEngine)
    }

    /// Token ID, as a string, to piece.
    private static func parseVocabulary(at url: URL) throws -> [Int: String] {
        let pieces = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
        let vocabulary = Dictionary(uniqueKeysWithValues: pieces.compactMap { key, piece in Int(key).map { ($0, piece) } })
        guard (0..<TdtConfig.blankId).allSatisfy({ vocabulary[$0] != nil }) else {
            throw ASRError.processingFailed("Vocabulary must contain every token before the blank ID")
        }
        return vocabulary
    }
}
