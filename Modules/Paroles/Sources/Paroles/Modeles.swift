import CoreML
import Foundation

func charger(_ url: URL, _ unites: MLComputeUnits) throws -> MLModel {
    let c = MLModelConfiguration()
    c.computeUnits = unites
    return try MLModel(contentsOf: url, configuration: c)
}
