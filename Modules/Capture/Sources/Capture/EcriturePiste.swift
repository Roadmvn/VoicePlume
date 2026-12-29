import Accelerate
import Foundation
import Noyau

/// De l'anneau au fichier, sur la file d'écriture. La piste reste calée sur l'horloge du Mac : un trou devient du silence,
/// une avance de plus de 0,1 s est rognée. Les deux pistes restent donc alignées. Heures en secondes, sur l'horloge du son.
final class EcriturePiste {
    let anneau: Anneau
    let fichier: FichierSon
    private let origine: Double
    private let conversion = Reechantillonneur()
    private var mesure = MesureCadence()
    private var annoncee = 0, reelle = 0
    /// Écrit en une fois à la fin de chaque passage.
    private var tampon: [Float] = []
    private static let tolerance = FormatSon.cadence / 10

    /// Crête du dernier passage.
    private(set) var crete: Float = 0
    private var oreille = Oreille()
    private(set) var dernierBloc: Double?
    /// Dernier bloc qui n'était pas fait que de zéros.
    private(set) var dernierSon: Double
    /// Dernière fois où quelqu'un a pu parler.
    private(set) var derniereParole: Double

    init(_ url: URL, origine: Double, precedents: Int = 0) throws {
        anneau = try Anneau()
        fichier = try FichierSon(url, precedents: precedents)
        self.origine = origine
        dernierSon = origine
        derniereParole = origine
    }

    func vider(_ maintenant: Double) throws {
        crete = 0
        var passage: [Float] = []
        while let son = anneau.prendre() {
            // Une heure folle ne doit pas remplir le disque de silence. Un peu d'avance est normal : du son arrive pendant l'écriture.
            let heure = son.heure < maintenant + 10 ? son.heure : maintenant
            if son.cadence != annoncee {
                (annoncee, reelle) = (son.cadence, son.cadence)
                mesure = MesureCadence()
            }
            reelle = mesure.observer(trames: son.echantillons.count, heure: heure, actuelle: reelle) ?? reelle
            let forte = vDSP.maximumMagnitude(son.echantillons)
            crete = max(crete, forte)
            dernierBloc = heure
            if forte > 0 { dernierSon = heure }
            let converti = conversion.convertir(son.echantillons, cadence: reelle)
            passage += converti
            try caler(converti, heure)
        }
        try ecrireTampon()
        if let dernierBloc, oreille.entend(passage, a: dernierBloc) { derniereParole = dernierBloc }
    }

    private var position: Int { fichier.echantillons + tampon.count }

    private func caler(_ son: [Float], _ heure: Double) throws {
        let retard = Int((heure - origine) * Double(FormatSon.cadence)) - position
        if retard > Self.tolerance { try taire(retard) }
        if -retard > Self.tolerance { tampon += son.dropFirst(-retard) } else { tampon += son }
    }

    private func taire(_ echantillons: Int) throws {
        var reste = echantillons
        while reste > 0 {
            let n = min(reste, FormatSon.cadence)
            tampon += [Float](repeating: 0, count: n)
            reste -= n
            // Au fur et à mesure, pour ne pas garder un long trou en mémoire.
            try ecrireTampon()
        }
    }

    private func ecrireTampon() throws {
        try fichier.ajouter(tampon)
        tampon.removeAll(keepingCapacity: true)
    }

    /// Une piste sans appareil avance quand même, une seconde derrière l'horloge. Sinon tout son silence s'écrirait d'un coup
    /// au retour de l'appareil, et la place réservée sur le disque ne le prévoirait pas.
    func combler(_ maintenant: Double) throws {
        let retard = Int((maintenant - 1 - origine) * Double(FormatSon.cadence)) - position
        if retard > FormatSon.cadence { try taire(retard) }
    }
}
