import Accelerate
import Foundation

/// Variational Bayes clustering (VBx) for speaker diarization.
///
/// This implementation is based on the VBx algorithm from BUT Speech@FIT
/// (Brno University of Technology Speech@FIT group).
///
/// Reference:
///   - Original paper: "Improved Speaker Diarization Using a Deep Learning-based Approach"
///   - GitHub repository: https://github.com/BUTSpeechFIT/VBx
///   - License: Apache License 2.0
///   - Copyright 2021-2024 BUT Speech@FIT
///
/// The algorithm uses variational inference to cluster speaker embeddings with:
/// - Probabilistic Linear Discriminant Analysis (PLDA) transformation
/// - Expectation-Maximization (EM) iterations with convergence monitoring
/// - Evidence Lower Bound (ELBO) tracking for convergence
/// - Speaker mixture weight estimation (pi parameters)
///
/// The implementation includes warm-start initialization from initial hard cluster
/// assignments and supports PLDA whitening transformation of input features.
struct VBxClustering {
    /// Between-speaker variance of each PLDA dimension.
    let psi: [Double]

    // MARK: - VBx Clustering Algorithm

    /// - Parameters:
    ///   - rhoFeatures: PLDA-transformed features.
    ///   - trainingEmbeddings: Original embeddings, for K-Means re-clustering.
    ///   - initialClusters: Initial cluster assignments from AHC.
    ///   - numSpeakers: Speaker count to force; `nil` keeps what VBx finds.
    func refine(
        rhoFeatures: [[Double]],
        trainingEmbeddings: [[Double]],
        initialClusters: [Int],
        numSpeakers: Int?
    ) throws -> VBxOutput {
        let frameCount = rhoFeatures.count
        let dimension = PLDATransform.rhoDimension
        // Modified for this project: a wrong count used to be replaced by an identity, and the
        // voices came out badly separated without any error.
        guard psi.count == dimension else {
            throw OfflineDiarizationError.processingFailed("PLDA psi holds \(psi.count) values, not \(dimension)")
        }

        let speakerCount = max(1, Set(initialClusters).count)
        var featureBuffer = [Double](repeating: 0, count: frameCount * dimension)
        featureBuffer.withUnsafeMutableBufferPointer { bufferPtr in
            guard let baseAddress = bufferPtr.baseAddress else { return }
            for (index, frame) in rhoFeatures.enumerated() {
                let destination = baseAddress.advanced(by: index * dimension)
                frame.withUnsafeBufferPointer { source in
                    guard let sourceBase = source.baseAddress else { return }
                    memcpy(
                        destination,
                        sourceBase,
                        dimension * MemoryLayout<Double>.size
                    )
                }
            }
        }

        var initialGamma = [Double](repeating: 0, count: frameCount * speakerCount)
        for (index, cluster) in initialClusters.enumerated() {
            initialGamma[index * speakerCount + cluster] = 1.0
        }

        let result = try Self.runVBx(
            scaledRho: featureBuffer,
            frameCount: frameCount,
            dimension: dimension,
            phi: psi,
            initialGamma: initialGamma,
            speakerCount: speakerCount,
            maxIterations: OfflineDiarizerConfig.maxVBxIterations,
            epsilon: OfflineDiarizerConfig.convergenceTolerance,
            Fa: OfflineDiarizerConfig.warmStartFa,
            Fb: OfflineDiarizerConfig.warmStartFb,
            initSmoothing: 7.0
        )
        let gamma = (0..<frameCount).map { Array(result.gamma[($0 * speakerCount)..<(($0 + 1) * speakerCount)]) }
        var output = VBxOutput(gamma: gamma, pi: result.pi)
        if let numSpeakers {
            let target = max(1, min(trainingEmbeddings.count, numSpeakers))
            // Both censuses have to fit, because both are visible downstream, and
            // neither is the AHC warm-start count (#801).
            //
            // The argmax census is the count embeddings actually land in: a cluster
            // can keep trace mixture weight while winning no embedding's argmax, so
            // gating on the pi census alone silently ignores a numSpeakers request
            // that matches it while the caller sees fewer speakers (#802).
            //
            // The pi census still has to fit too. Centroid construction covers every
            // cluster with pi > epsilon — pyannote parity, so constrained assignment
            // can place a speaker sharing a window onto a cluster that won no argmax.
            if output.assignedClusterCount != target || output.activeClusters.count != target {
                output.forcedCentroids = KMeansClustering.centroids(embeddings: trainingEmbeddings, numClusters: target)
            }
        }
        return output
    }

    /// VBx on PLDA features as `PldaRho.mlmodelc` returns them.
    ///
    /// The model's output is already `rho = X * sqrt(phi)`: its description reads
    /// "features scaled by sqrt(phi) for VBx clustering" and its final op is
    /// `rho = mul(x = features, y = sqrt_phi)`. pyannote's `VBx(X, Phi, ...)` takes
    /// the unscaled `X` and computes `rho = X * sqrt(Phi)` and
    /// `G = -0.5 * (sum(X**2) + D * log(2 * pi))` itself, so here the scale is
    /// applied exactly once and `G` is computed from `X = rho / sqrt(phi)`.
    ///
    /// Static, with no model or config dependency, so the arithmetic can be checked
    /// directly against the reference equations.
    static func runVBx(
        scaledRho: [Double],
        frameCount: Int,
        dimension: Int,
        phi: [Double],
        initialGamma: [Double],
        speakerCount: Int,
        maxIterations: Int,
        epsilon: Double,
        Fa: Double,
        Fb: Double,
        initSmoothing: Double
    ) throws -> (gamma: [Double], pi: [Double]) {
        var gamma = initialGamma
        let frameCountBlas = try makeBlasIndex(frameCount, label: "VBx frame count")
        let speakerCountBlas = try makeBlasIndex(speakerCount, label: "VBx speaker count")
        let dimensionBlas = try makeBlasIndex(dimension, label: "VBx feature dimension")

        let speakerLength = vDSP_Length(speakerCount)
        let dimensionLength = vDSP_Length(dimension)
        let onesFrame = [Double](repeating: 1.0, count: frameCount)
        var rowBuffer = [Double](repeating: 0, count: speakerCount)

        if initSmoothing >= 0.0 {
            gamma.withUnsafeMutableBufferPointer { gammaPtr in
                rowBuffer.withUnsafeMutableBufferPointer { bufferPtr in
                    guard
                        let gammaBase = gammaPtr.baseAddress,
                        let scratch = bufferPtr.baseAddress
                    else { return }
                    for t in 0..<frameCount {
                        let row = gammaBase.advanced(by: t * speakerCount)
                        var multiplier = initSmoothing
                        vDSP_vsmulD(row, 1, &multiplier, scratch, 1, speakerLength)
                        var maxValue = -Double.greatestFiniteMagnitude
                        vDSP_maxvD(scratch, 1, &maxValue, speakerLength)
                        var shift = -maxValue
                        vDSP_vsaddD(scratch, 1, &shift, scratch, 1, speakerLength)
                        var count = Int32(speakerCount)
                        vvexp(scratch, scratch, &count)
                        var sumExp = 0.0
                        vDSP_sveD(scratch, 1, &sumExp, speakerLength)
                        if sumExp <= 0.0 || !sumExp.isFinite {
                            var uniform = 1.0 / Double(speakerCount)
                            vDSP_vfillD(&uniform, row, 1, speakerLength)
                        } else {
                            var invSum = 1.0 / sumExp
                            vDSP_vsmulD(scratch, 1, &invSum, row, 1, speakerLength)
                        }
                    }
                }
            }
        }

        gamma.withUnsafeMutableBufferPointer { gammaPtr in
            guard let gammaBase = gammaPtr.baseAddress else { return }
            for t in 0..<frameCount {
                let row = gammaBase.advanced(by: t * speakerCount)
                var sum = 0.0
                vDSP_sveD(row, 1, &sum, speakerLength)
                if sum <= 0.0 || !sum.isFinite {
                    var uniform = 1.0 / Double(speakerCount)
                    vDSP_vfillD(&uniform, row, 1, speakerLength)
                } else {
                    var inv = 1.0 / sum
                    vDSP_vsmulD(row, 1, &inv, row, 1, speakerLength)
                }
            }
        }

        var pi = [Double](repeating: 1.0 / Double(speakerCount), count: speakerCount)

        let phiClamped = phi.map { max($0, 1e-12) }
        let sqrtPhi = phiClamped.map { sqrt($0) }

        // `scaledRho` is already rho; recover the unscaled X for the Gaussian term.
        let rho = scaledRho
        var features = [Double](repeating: 0, count: scaledRho.count)
        let inverseSqrtPhi = sqrtPhi.map { 1.0 / $0 }
        scaledRho.withUnsafeBufferPointer { rhoPtr in
            features.withUnsafeMutableBufferPointer { featurePtr in
                inverseSqrtPhi.withUnsafeBufferPointer { inversePtr in
                    guard
                        let rhoBase = rhoPtr.baseAddress,
                        let featureBase = featurePtr.baseAddress,
                        let inverseBase = inversePtr.baseAddress
                    else { return }
                    for t in 0..<frameCount {
                        let offset = t * dimension
                        vDSP_vmulD(
                            rhoBase.advanced(by: offset),
                            1,
                            inverseBase,
                            1,
                            featureBase.advanced(by: offset),
                            1,
                            dimensionLength
                        )
                    }
                }
            }
        }

        var G = [Double](repeating: 0, count: frameCount)
        let logConstant = Double(dimension) * log(2.0 * Double.pi)
        features.withUnsafeBufferPointer { featurePtr in
            guard let featureBase = featurePtr.baseAddress else { return }
            for t in 0..<frameCount {
                let offset = t * dimension
                var sumSq: Double = 0
                vDSP_svesqD(
                    featureBase.advanced(by: offset),
                    1,
                    &sumSq,
                    dimensionLength
                )
                G[t] = -0.5 * (sumSq + logConstant)
            }
        }

        let ratio = Fa / Fb
        var invL = [Double](repeating: 0, count: speakerCount * dimension)
        var alpha = [Double](repeating: 0, count: speakerCount * dimension)
        var temp = [Double](repeating: 0, count: speakerCount * dimension)
        var phiTerms = [Double](repeating: 0, count: speakerCount)
        var gammaSum = [Double](repeating: 0, count: speakerCount)
        var logP = [Double](repeating: 0, count: frameCount * speakerCount)
        var phiScratch = [Double](repeating: 0, count: dimension)
        var phiOffset = [Double](repeating: 0, count: speakerCount)
        var logInv = [Double](repeating: 0, count: speakerCount * dimension)
        let alphaCount = alpha.count
        let invLCount = invL.count

        var previousElbo = -Double.greatestFiniteMagnitude

        for iteration in 0..<maxIterations {
            gamma.withUnsafeBufferPointer { gammaPtr in
                onesFrame.withUnsafeBufferPointer { onesPtr in
                    gammaSum.withUnsafeMutableBufferPointer { sumPtr in
                        guard
                            let gammaBase = gammaPtr.baseAddress,
                            let onesBase = onesPtr.baseAddress,
                            let sumBase = sumPtr.baseAddress
                        else { return }
                        cblas_dgemv(
                            CblasRowMajor,
                            CblasTrans,
                            frameCountBlas,
                            speakerCountBlas,
                            1.0,
                            gammaBase,
                            speakerCountBlas,
                            onesBase,
                            1,
                            0.0,
                            sumBase,
                            1
                        )
                    }
                }
            }

            for s in 0..<speakerCount {
                let weight = ratio * gammaSum[s]
                for d in 0..<dimension {
                    let idx = s * dimension + d
                    let denom = 1.0 + weight * phiClamped[d]
                    invL[idx] = 1.0 / max(denom, 1e-12)
                }
            }

            gamma.withUnsafeBufferPointer { gammaPtr in
                rho.withUnsafeBufferPointer { rhoPtr in
                    temp.withUnsafeMutableBufferPointer { tempPtr in
                        cblas_dgemm(
                            CblasRowMajor,
                            CblasTrans,
                            CblasNoTrans,
                            speakerCountBlas,
                            dimensionBlas,
                            frameCountBlas,
                            1.0,
                            gammaPtr.baseAddress!,
                            speakerCountBlas,
                            rhoPtr.baseAddress!,
                            dimensionBlas,
                            0.0,
                            tempPtr.baseAddress!,
                            dimensionBlas
                        )
                    }
                }
            }

            alpha.withUnsafeMutableBufferPointer { alphaPtr in
                invL.withUnsafeBufferPointer { invPtr in
                    temp.withUnsafeBufferPointer { tempPtr in
                        guard
                            let alphaBase = alphaPtr.baseAddress,
                            let invBase = invPtr.baseAddress,
                            let tempBase = tempPtr.baseAddress
                        else { return }
                        vDSP_vmulD(
                            tempBase,
                            1,
                            invBase,
                            1,
                            alphaBase,
                            1,
                            vDSP_Length(alphaCount)
                        )
                        var ratioScalar = ratio
                        vDSP_vsmulD(
                            alphaBase,
                            1,
                            &ratioScalar,
                            alphaBase,
                            1,
                            vDSP_Length(alphaCount)
                        )
                    }
                }
            }

            alpha.withUnsafeBufferPointer { alphaPtr in
                invL.withUnsafeBufferPointer { invPtr in
                    phiClamped.withUnsafeBufferPointer { phiPtr in
                        phiScratch.withUnsafeMutableBufferPointer { scratchPtr in
                            guard
                                let alphaBase = alphaPtr.baseAddress,
                                let invBase = invPtr.baseAddress,
                                let phiBase = phiPtr.baseAddress,
                                let scratchBase = scratchPtr.baseAddress
                            else { return }
                            for s in 0..<speakerCount {
                                let offset = s * dimension
                                vDSP_vsqD(
                                    alphaBase.advanced(by: offset),
                                    1,
                                    scratchBase,
                                    1,
                                    dimensionLength
                                )
                                vDSP_vaddD(
                                    scratchBase,
                                    1,
                                    invBase.advanced(by: offset),
                                    1,
                                    scratchBase,
                                    1,
                                    dimensionLength
                                )
                                vDSP_vmulD(
                                    scratchBase,
                                    1,
                                    phiBase,
                                    1,
                                    scratchBase,
                                    1,
                                    dimensionLength
                                )
                                var sum: Double = 0
                                vDSP_sveD(scratchBase, 1, &sum, dimensionLength)
                                phiTerms[s] = sum
                            }
                        }
                    }
                }
            }

            rho.withUnsafeBufferPointer { rhoPtr in
                alpha.withUnsafeBufferPointer { alphaPtr in
                    logP.withUnsafeMutableBufferPointer { logPtr in
                        cblas_dgemm(
                            CblasRowMajor,
                            CblasNoTrans,
                            CblasTrans,
                            frameCountBlas,
                            speakerCountBlas,
                            dimensionBlas,
                            1.0,
                            rhoPtr.baseAddress!,
                            dimensionBlas,
                            alphaPtr.baseAddress!,
                            dimensionBlas,
                            0.0,
                            logPtr.baseAddress!,
                            speakerCountBlas
                        )
                    }
                }
            }

            phiTerms.withUnsafeBufferPointer { phiPtr in
                phiOffset.withUnsafeMutableBufferPointer { offsetPtr in
                    guard
                        let phiBase = phiPtr.baseAddress,
                        let offsetBase = offsetPtr.baseAddress
                    else { return }
                    var negativeHalf: Double = -0.5
                    vDSP_vsmulD(
                        phiBase,
                        1,
                        &negativeHalf,
                        offsetBase,
                        1,
                        speakerLength
                    )
                }
            }

            phiOffset.withUnsafeBufferPointer { offsetPtr in
                logP.withUnsafeMutableBufferPointer { logPtr in
                    guard
                        let offsetBase = offsetPtr.baseAddress,
                        let logBase = logPtr.baseAddress
                    else { return }
                    for t in 0..<frameCount {
                        let row = logBase.advanced(by: t * speakerCount)
                        vDSP_vaddD(row, 1, offsetBase, 1, row, 1, speakerLength)
                        var g = G[t]
                        vDSP_vsaddD(row, 1, &g, row, 1, speakerLength)
                        var faScale = Fa
                        vDSP_vsmulD(row, 1, &faScale, row, 1, speakerLength)
                    }
                }
            }

            var logLikelihood = 0.0
            var logPi = [Double](repeating: 0, count: speakerCount)
            pi.withUnsafeBufferPointer { piPtr in
                logPi.withUnsafeMutableBufferPointer { logPtr in
                    guard
                        let piBase = piPtr.baseAddress,
                        let logBase = logPtr.baseAddress
                    else { return }
                    var threshold = 1e-8
                    vDSP_vthrD(
                        piBase,
                        1,
                        &threshold,
                        logBase,
                        1,
                        speakerLength
                    )
                    var count = Int32(speakerCount)
                    vvlog(logBase, logBase, &count)
                }
            }

            rowBuffer.withUnsafeMutableBufferPointer { bufferPtr in
                gamma.withUnsafeMutableBufferPointer { gammaPtr in
                    logP.withUnsafeBufferPointer { logPtr in
                        logPi.withUnsafeBufferPointer { logPiPtr in
                            guard
                                let scratch = bufferPtr.baseAddress,
                                let gammaBase = gammaPtr.baseAddress,
                                let logBase = logPtr.baseAddress,
                                let logPiBase = logPiPtr.baseAddress
                            else { return }
                            for t in 0..<frameCount {
                                let rowOffset = t * speakerCount
                                let gammaRow = gammaBase.advanced(by: rowOffset)
                                vDSP_mmovD(
                                    logBase.advanced(by: rowOffset),
                                    scratch,
                                    speakerLength,
                                    1,
                                    speakerLength,
                                    1
                                )
                                vDSP_vaddD(
                                    scratch,
                                    1,
                                    logPiBase,
                                    1,
                                    scratch,
                                    1,
                                    speakerLength
                                )
                                var rowMax = -Double.greatestFiniteMagnitude
                                vDSP_maxvD(scratch, 1, &rowMax, speakerLength)
                                var shift = -rowMax
                                vDSP_vsaddD(scratch, 1, &shift, scratch, 1, speakerLength)
                                var count = Int32(speakerCount)
                                vvexp(scratch, scratch, &count)
                                var sumExp = 0.0
                                vDSP_sveD(scratch, 1, &sumExp, speakerLength)
                                if sumExp <= 0.0 || !sumExp.isFinite {
                                    var uniform = 1.0 / Double(speakerCount)
                                    vDSP_vfillD(&uniform, gammaRow, 1, speakerLength)
                                    logLikelihood += rowMax
                                } else {
                                    var invSum = 1.0 / sumExp
                                    vDSP_vsmulD(
                                        scratch,
                                        1,
                                        &invSum,
                                        gammaRow,
                                        1,
                                        speakerLength
                                    )
                                    logLikelihood += rowMax + log(sumExp)
                                }
                            }
                        }
                    }
                }
            }

            gamma.withUnsafeBufferPointer { gammaPtr in
                onesFrame.withUnsafeBufferPointer { onesPtr in
                    pi.withUnsafeMutableBufferPointer { piPtr in
                        guard
                            let gammaBase = gammaPtr.baseAddress,
                            let onesBase = onesPtr.baseAddress,
                            let piBase = piPtr.baseAddress
                        else { return }
                        cblas_dgemv(
                            CblasRowMajor,
                            CblasTrans,
                            frameCountBlas,
                            speakerCountBlas,
                            1.0,
                            gammaBase,
                            speakerCountBlas,
                            onesBase,
                            1,
                            0.0,
                            piBase,
                            1
                        )
                    }
                }
            }

            var piSum = 0.0
            pi.withUnsafeBufferPointer { piPtr in
                guard let piBase = piPtr.baseAddress else { return }
                vDSP_sveD(piBase, 1, &piSum, speakerLength)
            }
            if piSum > 0.0 && piSum.isFinite {
                var inv = 1.0 / piSum
                pi.withUnsafeMutableBufferPointer { piPtr in
                    guard let piBase = piPtr.baseAddress else { return }
                    vDSP_vsmulD(piBase, 1, &inv, piBase, 1, speakerLength)
                }
            } else {
                var uniform = 1.0 / Double(speakerCount)
                pi.withUnsafeMutableBufferPointer { piPtr in
                    guard let piBase = piPtr.baseAddress else { return }
                    vDSP_vfillD(&uniform, piBase, 1, speakerLength)
                }
            }

            var sumLogInv = 0.0
            var sumInv = 0.0
            var sumAlphaSq = 0.0

            invL.withUnsafeBufferPointer { invPtr in
                logInv.withUnsafeMutableBufferPointer { logPtr in
                    guard
                        let invBase = invPtr.baseAddress,
                        let logBase = logPtr.baseAddress
                    else { return }
                    logBase.update(from: invBase, count: invLCount)
                    var count = Int32(invLCount)
                    vvlog(logBase, logBase, &count)
                    vDSP_sveD(logBase, 1, &sumLogInv, vDSP_Length(invLCount))
                    vDSP_sveD(invBase, 1, &sumInv, vDSP_Length(invLCount))
                }
            }

            alpha.withUnsafeBufferPointer { alphaPtr in
                guard let alphaBase = alphaPtr.baseAddress else { return }
                vDSP_svesqD(alphaBase, 1, &sumAlphaSq, vDSP_Length(alphaCount))
            }

            var elbo = logLikelihood
            elbo += Fb * 0.5 * (sumLogInv - sumInv - sumAlphaSq + Double(invLCount))

            if iteration > 0, abs(elbo - previousElbo) < epsilon {
                break
            }
            previousElbo = elbo
        }

        return (gamma, pi)
    }
}

/// Result returned by the VBx refinement step.
struct VBxOutput {
    /// Responsibility of each cluster for each embedding.
    let gamma: [[Double]]
    /// Mixture weight of each cluster.
    let pi: [Double]
    /// Set when the speaker count was forced: these replace the clusters above.
    var forcedCentroids: [[Double]]?

    /// Clusters VBx actually kept (mixture weight above epsilon).
    ///
    /// VBx is warm-started with the AHC cluster count and prunes clusters by driving their
    /// mixture weight to zero, so this is the auto-detected speaker count (pyannote parity).
    var activeClusters: [Int] { pi.indices.filter { pi[$0] > 1e-7 } }

    /// Number of clusters that win at least one embedding's argmax responsibility.
    var assignedClusterCount: Int {
        Set(gamma.map { row in row.indices.max { (row[$0], $1) < (row[$1], $0) } }).count
    }
}
