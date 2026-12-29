import Foundation

/// Une file à soi pour un acteur : ce qui bloque dessus ne bloque que lui.
/// `DispatchSerialQueue` suffirait, mais le détecteur d'accès concurrents ne sait pas la suivre et donne de fausses alertes.
final class FileDeTravail: SerialExecutor {
    private let file: DispatchQueue

    init(_ nom: String) { file = DispatchQueue(label: "capture.\(nom)", qos: .userInitiated) }

    func enqueue(_ travail: consuming ExecutorJob) {
        let travail = UnownedJob(travail)
        file.async { travail.runSynchronously(on: self.asUnownedSerialExecutor()) }
    }
}
