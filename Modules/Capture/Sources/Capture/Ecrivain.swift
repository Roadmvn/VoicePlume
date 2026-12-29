import Foundation
import Noyau

/// Tout ce qui touche au disque, sur une file que CoreAudio ne bloque jamais.
actor Ecrivain {
    /// Suivi d'une piste muette. Une alerte par silence, et une nouvelle si elle reste muette après une relance.
    private struct Alerte {
        /// Du son est attendu sur cette piste depuis cet instant.
        var attendue: Double
        /// Dernière relance par la personne : la piste a de nouveau tout son temps avant l'alerte.
        var relancee: Double
        var dite = false
        var aRetablir = false
    }

    private let file = FileDeTravail("ecriture")
    nonisolated var unownedExecutor: UnownedSerialExecutor { file.asUnownedSerialExecutor() }

    private let materiel: any Materiel
    private let partage: Partage
    private let sons: [Piste: EcriturePiste]
    nonisolated let anneaux: [Piste: Anneau]
    private var alertes: [Piste: Alerte]
    private var ecartVeille: Double
    private var veille: (debut: Date, reveil: Double)?
    private var demarre = false, fini = false
    private(set) var disqueRefuse = false
    private var derniereReserve: Double, derniereSynchro: Double
    private let activite: any NSObjectProtocol
    private let place: PlaceReservee

    init(_ dossier: DossierReunion, prise: Int, _ materiel: any Materiel, _ partage: Partage) throws {
        let h = materiel.horloge()
        do { try Disque.creerDossier(dossier.url(.son)) } catch {
            // L'erreur de macOS contient le chemin complet, donc le nom de la session.
            throw Disque.estPlein(error) ? ErreurReunions.disquePlein : .ecritureImpossible
        }
        let dureeAvant = stride(from: 1, to: prise, by: 1).reduce(0) { $0 + dossier.duree(prise: $1) }
        let precedents = Int(dureeAvant * Double(FormatSon.octetsParSeconde))
        let moi = try EcriturePiste(dossier.url(.son(.moi, prise: prise)), origine: h.son, precedents: precedents)
        let autres: EcriturePiste
        do {
            autres = try EcriturePiste(dossier.url(.son(.autres, prise: prise)), origine: h.son, precedents: precedents)
        } catch {
            moi.fichier.effacer()
            throw error
        }
        place = PlaceReservee(dossier)
        sons = [.moi: moi, .autres: autres]
        anneaux = [.moi: moi.anneau, .autres: autres.anneau]
        self.materiel = materiel
        self.partage = partage
        ecartVeille = h.reelle - h.son
        alertes = [.moi: Alerte(attendue: h.son, relancee: h.son), .autres: Alerte(attendue: h.son, relancee: h.son)]
        (derniereReserve, derniereSynchro) = (h.son, h.son)
        activite = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Enregistrement en cours")
    }

    /// Un passage : à appeler toutes les 0,25 s.
    func ecrire() {
        guard !fini else { return }
        let h = materiel.horloge()
        reperer(h)
        do {
            for son in sons.values { try son.vider(h.son) }
            if !demarre, sons.values.contains(where: { $0.dernierBloc != nil }) {
                demarre = true
                partage.evenements.yield(.demarre)
            }
            if demarre { for son in sons.values { try son.combler(h.son) } }
        } catch {
            return arreterSeul(error as? ErreurReunions ?? .ecritureImpossible)
        }
        finDeVeille()
        signalerLesMuettes(h.son)
        publier(h.son)
        tenirLeDisque(h.son)
    }

    /// Le son est sur le disque au retour.
    func finir() {
        guard !fini else { return }
        fini = true
        place.rendre()
        for son in sons.values {
            // Même si ces dernières secondes ne passent pas, ce qui précède est gardé.
            try? son.vider(materiel.horloge().son)
            son.fichier.finir()
        }
        if let veille { partage.evenements.yield(.veille(debut: veille.debut, fin: Date())) }
        partage.evenements.finish()
        ProcessInfo.processInfo.endActivity(activite)
    }

    func effacer() { sons.values.forEach { $0.fichier.effacer() } }

    /// La personne rouvre la piste : l'alerte se compte à partir de maintenant.
    func relancer(_ piste: Piste) {
        alertes[piste]?.relancee = materiel.horloge().son
        alertes[piste]?.dite = false
    }

    private func arreterSeul(_ raison: ErreurReunions) {
        partage.arreter()
        partage.evenements.yield(.arretForce(raison))
        finir()
    }

    // MARK: Veille

    private func reperer(_ h: Horloge) {
        let endormi = h.reelle - h.son - ecartVeille
        guard endormi > 1 else { return }
        ecartVeille += endormi
        veille = (veille?.debut ?? Date(timeIntervalSinceNow: -endormi), h.son)
    }

    /// Dite au premier son qui suit : le Mac peut se rendormir plusieurs fois sans que rien ne soit enregistré.
    private func finDeVeille() {
        guard let v = veille, sons.values.contains(where: { ($0.dernierBloc ?? 0) > v.reveil }) else { return }
        partage.evenements.yield(.veille(debut: v.debut, fin: Date()))
        veille = nil
    }

    // MARK: Pistes muettes

    private func signalerLesMuettes(_ maintenant: Double) {
        let attendues = partage.etat.withLock { [Piste.moi: $0.microAttendu, .autres: $0.autresAttendus] }
        for (piste, son) in sons {
            guard var a = alertes[piste] else { continue }
            let attendue = attendues[piste] == true
            if !attendue { a.attendue = maintenant }
            let debut = max(son.dernierSon, a.attendue), compte = maintenant - max(debut, a.relancee)
            // Plus attendu : l'appel est fini ou le micro est parti, l'alerte n'a plus d'objet.
            if !attendue || son.dernierSon > max(a.attendue, a.relancee) && compte < 1 {
                if a.aRetablir { partage.evenements.yield(.pisteRetablie(piste)) }
                (a.dite, a.aRetablir) = (false, false)
            } else if compte >= (piste == .moi ? Seuils.pisteMuette : Seuils.visioMuette), !a.dite {
                (a.dite, a.aRetablir) = (true, true)
                partage.evenements.yield(.pisteMuette(piste, silence: maintenant - debut))
            }
            alertes[piste] = a
            if piste == .autres { partage.etat.withLock { $0.autresMuets = compte } }
        }
    }

    // MARK: Niveaux et disque

    private func publier(_ maintenant: Double) {
        guard let moi = sons[.moi], let autres = sons[.autres] else { return }
        let niveaux = Niveaux(
            moi: niveau(moi.crete), autres: niveau(autres.crete),
            duree: Double(max(moi.fichier.echantillons, autres.fichier.echantillons)) / Double(FormatSon.cadence),
            silence: max(0, maintenant - max(moi.derniereParole, autres.derniereParole)))
        partage.etat.withLock { $0.niveaux = niveaux }
    }

    private func tenirLeDisque(_ maintenant: Double) {
        if maintenant - derniereSynchro >= 5 {
            derniereSynchro = maintenant
            sons.values.forEach { $0.fichier.synchroniser() }
        }
        let restantes = sons.values.map(\.fichier.secondesRestantes).min() ?? 0
        if maintenant - derniereReserve >= 60 {
            derniereReserve = maintenant
            let refuse = sons.values.map { $0.fichier.prolonger() }.contains(false)
            if refuse, !disqueRefuse {
                partage.evenements.yield(.disquePresquePlein(minutes: Int((restantes / 60).rounded())))
            }
            disqueRefuse = refuse
        }
        // Dix secondes de marge : un passage en retard écrit d'un coup tout ce qui attendait.
        if restantes < 10 { arreterSeul(.disquePlein) }
    }
}

/// Une crête entre 0 et 1, sur une échelle proche de l'oreille : 0 à -60 dB et en dessous, 1 au maximum.
func niveau(_ crete: Float) -> Float { crete > 0 ? min(1, max(0, 1 + log10(crete) / 3)) : 0 }
