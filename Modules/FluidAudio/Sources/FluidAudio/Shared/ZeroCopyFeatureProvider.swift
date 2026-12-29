import CoreML
import Foundation

/// Hands arrays to a model as its inputs, without copying them.
final class ZeroCopyFeatureProvider: NSObject, MLFeatureProvider {
    private let features: [String: MLFeatureValue]

    init(_ arrays: [String: MLMultiArray]) {
        features = arrays.mapValues { MLFeatureValue(multiArray: $0) }
    }

    var featureNames: Set<String> { Set(features.keys) }

    func featureValue(for featureName: String) -> MLFeatureValue? { features[featureName] }
}
