@preconcurrency import CoreML
import Foundation

/// LSTM hidden and cell states of the Parakeet decoder. Every window starts from zeros.
struct TdtDecoderState {
    private(set) var hiddenState: MLMultiArray
    private(set) var cellState: MLMultiArray

    init() throws {
        // Two LSTM layers.
        let shape: [NSNumber] = [2, 1, NSNumber(value: ASRConstants.decoderHiddenSize)]
        hiddenState = try ANEMemoryUtils.createAlignedArray(shape: shape)
        cellState = try ANEMemoryUtils.createAlignedArray(shape: shape)
    }

    mutating func update(from decoderOutput: MLFeatureProvider) {
        hiddenState = decoderOutput.featureValue(for: "h_out")?.multiArrayValue ?? hiddenState
        cellState = decoderOutput.featureValue(for: "c_out")?.multiArrayValue ?? cellState
    }
}
