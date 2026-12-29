import CAnneau
import Foundation
import Noyau

/// File d'attente sans verrou entre le rappel audio et l'écriture.
/// Un seul appareil y dépose à la fois et une seule file y prend : c'est ce qui la rend sûre.
package final class Anneau: @unchecked Sendable {
    struct Son {
        var echantillons: [Float]
        let heure: Double
        let cadence: Int
    }

    fileprivate let pointeur: OpaquePointer

    init() throws {
        // Dix secondes à 48 kHz : absorbe un disque lent.
        guard let a = anneau_creer(480_000) else { throw ErreurReunions.capture(appel: "mémoire", code: -1) }
        pointeur = a
    }

    deinit { anneau_liberer(pointeur) }

    var recues: UInt64 { anneau_recues(pointeur) }
    var perdues: UInt64 { anneau_perdues(pointeur) }

    func prendre() -> Son? {
        var bloc = Bloc()
        guard anneau_voir(pointeur, &bloc) else { return nil }
        let echantillons = [Float](unsafeUninitializedCapacity: Int(bloc.trames)) { tampon, n in
            anneau_prendre(pointeur, tampon.baseAddress!)
            n = Int(bloc.trames)
        }
        return Son(echantillons: echantillons, heure: Horloge.secondes(bloc.heure), cadence: Int(bloc.cadence))
    }
}

/// L'arrivée d'un appareil sur un anneau : ce que CoreAudio reçoit et rend à chaque rappel.
package final class Branchement: Sendable {
    private let anneau: Anneau
    /// Jamais libéré, quelques octets : un rappel en retard doit trouver une porte fermée, pas une mémoire rendue.
    nonisolated(unsafe) package let prise: OpaquePointer

    package init(_ anneau: Anneau, cadence: UInt32, dernierTampon: Bool) throws {
        guard let p = prise_creer(anneau.pointeur, cadence, dernierTampon) else {
            throw ErreurReunions.capture(appel: "mémoire", code: -1)
        }
        self.anneau = anneau
        prise = p
    }

    /// Un rappel resté coincé dans l'anneau l'empêche de disparaître.
    deinit { if !couper() { _ = Unmanaged.passRetained(anneau) } }

    /// Immédiat, sans CoreAudio : après un retour vrai, plus rien n'arrive dans l'anneau.
    package func couper() -> Bool { prise_fermer(prise) }
}

/// Deux horloges du Mac : celle du son s'arrête pendant la veille, l'autre non. Leur écart est la durée de la veille.
package struct Horloge: Sendable {
    package var son: Double
    package var reelle: Double

    package init(son: Double, reelle: Double) {
        self.son = son
        self.reelle = reelle
    }

    static var maintenant: Horloge {
        Horloge(son: secondes(mach_absolute_time()), reelle: secondes(mach_continuous_time()))
    }

    private static let base: Double = {
        var b = mach_timebase_info_data_t()
        mach_timebase_info(&b)
        return Double(b.numer) / Double(b.denom) / 1e9
    }()

    static func secondes(_ tops: UInt64) -> Double { Double(tops) * base }
    package static func tops(_ secondes: Double) -> UInt64 { UInt64(secondes / base) }
}
