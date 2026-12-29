@preconcurrency import CoreML

public struct OfflineDiarizerModels: Sendable {
    let segmentationModel: MLModel
    let fbankModel: MLModel
    let embeddingModel: MLModel
    let pldaRhoModel: MLModel
    let pldaPsi: [Double]

    /// - Parameter pldaPsi: Between-speaker variance of each PLDA dimension.
    public init(
        segmentationModel: MLModel,
        fbankModel: MLModel,
        embeddingModel: MLModel,
        pldaRhoModel: MLModel,
        pldaPsi: [Double]
    ) {
        self.segmentationModel = segmentationModel
        self.fbankModel = fbankModel
        self.embeddingModel = embeddingModel
        self.pldaRhoModel = pldaRhoModel
        self.pldaPsi = pldaPsi
    }
}
