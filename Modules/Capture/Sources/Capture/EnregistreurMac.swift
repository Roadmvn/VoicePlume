import CoreAudio
import Foundation
import Noyau
import Synchronization

/// Une prise en cours : une file d'écriture et deux voies, qui ne s'attendent jamais.
final class Enregistrement: Sendable {
    let partage: Partage
    let ecrivain: Ecrivain
    let moi: Voie, autres: Voie
    private let dossier: DossierReunion, prise: Int
    let evenements: AsyncStream<EvenementCapture>

    init(
        _ dossier: DossierReunion, prise: Int, micro: Micro?, visio: String?, sonDuMac: Bool, _ materiel: any Materiel
    ) throws {
        let (flux, suite) = AsyncStream<EvenementCapture>.makeStream()
        self.dossier = dossier
        self.prise = prise
        evenements = flux
        partage = Partage(micro: micro, sonDuMac: sonDuMac, suite)
        ecrivain = try Ecrivain(dossier, prise: prise, materiel, partage)
        moi = Voie(.moi, materiel, partage, ecrivain.anneaux[.moi]!, visio: visio)
        autres = Voie(.autres, materiel, partage, ecrivain.anneaux[.autres]!, visio: visio)
        suite.yield(.ecoute(.microSeul))
    }

    fileprivate func lancer() {
        partage.repeter(chaque: .milliseconds(250)) { [ecrivain] in await ecrivain.ecrire() }
        partage.repeter(chaque: .seconds(1)) { [moi] in await moi.surveiller() }
        Task(priority: .userInitiated) { [partage, autres] in
            // Le micro d'abord : il fait passer un casque Bluetooth en mode appel. Ouvert avant lui, le son du Mac peut rester
            // muet (9 fois sur 30, mesuré par un autre projet). Trois secondes au plus : un micro bloqué ne doit pas faire
            // perdre la voix des autres.
            for _ in 0..<30 where !partage.etat.withLock({ $0.microEssaye }) { try? await Task.sleep(for: .milliseconds(100)) }
            partage.repeter(chaque: .seconds(1)) { await autres.surveiller() }
        }
    }

    /// Sans attendre CoreAudio : l'événement `micro` dira ce qui a été ouvert. Le choix, lui, est noté tout de suite, dans l'ordre.
    func choisir(_ micro: Micro?) {
        partage.etat.withLock { $0.microChoisi = micro }
        Task { [ecrivain, moi] in
            await ecrivain.relancer(.moi)
            await moi.changer()
        }
    }

    func relancer(_ piste: Piste) async {
        // Un second clic pendant la demande de macOS ne doit pas refermer ce que le premier est en train d'ouvrir.
        let jamaisOuvert = piste == .autres && partage.etat.withLock { e in
            e.sonDuMacVoulu = true
            return !e.sonDuMacAnnonce
        }
        await ecrivain.relancer(piste)
        if jamaisOuvert { await autres.changer() } else { await (piste == .moi ? moi : autres).relancer() }
    }

    func arreter() async -> Double {
        partage.arreter()
        await ecrivain.finir()
        return dossier.duree(prise: prise)
    }
}

public final class EnregistreurMac: Enregistreur {
    private let materiel: any Materiel
    private let enCours = Mutex<Enregistrement?>(nil)

    public init() { materiel = MaterielMac() }
    package init(_ materiel: any Materiel) { self.materiel = materiel }

    /// À appeler au lancement pour chaque réunion coupée, jamais pendant son enregistrement. Après un arrêt forcé, ses fichiers
    /// gardent la place réservée d'avance : plus de cent mégaoctets, qui peuvent manquer pour la préparer.
    public static func rendreLaPlaceReservee(_ dossier: DossierReunion) {
        PlaceReservee.effacer(dossier)
        let fichiers = (try? FileManager.default.contentsOfDirectory(at: dossier.url(.son), includingPropertiesForKeys: nil)) ?? []
        for caf in fichiers where caf.pathExtension == "caf" { FichierSon.rendreLaPlace(caf) }
    }

    public func micros() -> [Micro] { materiel.micros().map(\.micro) }

    public func demarrer(
        dans dossier: DossierReunion, prise: Int, micro: Micro?, visio: String?, sonDuMac: Bool
    ) async throws -> AsyncStream<EvenementCapture> {
        guard await materiel.microAutorise() else { throw ErreurReunions.microRefuse }
        guard materiel.parDefaut(entree: true) != nil || !materiel.micros().isEmpty else { throw ErreurReunions.aucunMicro }
        let nouveau = try enCours.withLock { e in
            // Remplacer un enregistrement en cours laisserait son micro ouvert sans personne pour l'arrêter.
            guard e?.partage.arrete ?? true else {
                throw ErreurReunions.capture(appel: "demarrer", code: kAudioHardwareIllegalOperationError)
            }
            let nouveau = try Enregistrement(dossier, prise: prise, micro: micro, visio: visio, sonDuMac: sonDuMac, materiel)
            e = nouveau
            return nouveau
        }
        nouveau.lancer()
        try await attendre(nouveau)
        return nouveau.evenements
    }

    /// Rend la main dès que le démarrage est joué, après 5 s au plus : CoreAudio peut attendre une réponse de la personne.
    /// Une seule piste ouverte vaut mieux que rien, l'autre est réessayée. Aucune : c'est un échec, et rien ne reste sur le disque.
    private func attendre(_ nouveau: Enregistrement) async throws {
        for _ in 0..<50 where nouveau.partage.etat.withLock({ !$0.arrete && !$0.demarrageJoue }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let echec = nouveau.partage.echecAuDepart() else { return }
        _ = await arreter()
        await nouveau.ecrivain.effacer()
        throw echec
    }

    public func choisir(_ micro: Micro?) async { enCours.withLock { $0 }?.choisir(micro) }

    /// Rend la main sans attendre CoreAudio.
    public func relancer(_ piste: Piste) async {
        let e = enCours.withLock { $0 }
        Task { await e?.relancer(piste) }
    }

    public var niveaux: Niveaux { enCours.withLock { $0?.partage.etat.withLock(\.niveaux) } ?? Niveaux() }

    public func arreter() async -> Double {
        guard let e = enCours.withLock({ $0 }) else { return 0 }
        let duree = await e.arreter()
        enCours.withLock { if $0 === e { $0 = nil } }
        return duree
    }
}
