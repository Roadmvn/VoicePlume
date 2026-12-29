import Doublures
import Foundation
import Noyau
@testable import EcransReunions

let jour = Exemples.jour

func reunion(_ statut: Statut = .acceptee, debut: Date = jour, minutes: Double = 32) -> Reunion {
    Reunion(
        titre: "Point budget", debut: debut, statut: statut,
        prises: [PriseDeSon(numero: 1, debut: debut, prevenusLe: debut, duree: minutes * 60)])
}

/// Une seule réunion, ouverte à l'écran, avec le son déjà testé.
@MainActor
struct Scene {
    let contexte: Contexte
    let atelier = FauxAtelier()
    let seance: FausseSeance
    let rangement: RangementEnMemoire
    let id: UUID

    init(
        _ r: Reunion = reunion(), texte: Bool = false, versions: [Int] = [], son: Bool = false, voix: Bool = false,
        notes: String = "", seance etat: EtatSeance = .repos, essai: Bool? = true,
        autorisations: FaussesAutorisations = FaussesAutorisations()
    ) {
        var c = RangementEnMemoire.Contenu(r)
        c.transcription = texte ? Exemples.transcription : nil
        c.separation = voix ? Exemples.separation : nil
        c.comptesRendus = Dictionary(uniqueKeysWithValues: versions.map { ($0, Exemples.compteRendu) })
        c.son = son
        c.notes = notes
        var reglages = Reglages()
        reglages.essaiVisio = essai.map { .init(date: jour, recu: $0, versions: Reglages.EssaiVisio.versionsActuelles) }
        rangement = RangementEnMemoire([c], reglages: reglages)
        seance = FausseSeance(etat)
        id = r.id
        contexte = .exemple(seance: seance, atelier: atelier, rangement: rangement, autorisations: autorisations)
        contexte.aiguillage.reunion = r.id
    }

    var catalogue: Catalogue { contexte.catalogue }
    var ligne: EtatDeLigne? { contexte.etatDeLigne(catalogue[id]!) }

    func enCours(_ etape: EtapePreparation, _ activite: EtatPreparation.Activite = .enCours(part: 0.4, resteSecondes: nil)) {
        atelier.etats = [id: EtatPreparation(etape: etape, activite: activite)]
    }

    func texte(_ etape: EtapePreparation, _ activite: EtatPreparation.Activite) -> TexteDAvancement {
        TexteDAvancement(catalogue[id]!, EtatPreparation(etape: etape, activite: activite), contexte)
    }
}

/// Répond aux questions quand le test le décide, et compte ses démarrages.
@MainActor @Observable
final class AtelierLent: Atelier {
    let etats: [UUID: EtatPreparation] = [:]
    let memoire = PressionMemoire.normale
    let mac = EtatDuMac.pret
    let redactionPossible = true
    let questionsPossibles = true
    var attenteQuestion: Attente?
    private(set) var demarrages = 0
    private(set) var questions: [String] = []
    @ObservationIgnored private var suites: [CheckedContinuation<Reponse, any Error>] = []

    func demander(_ question: String) async throws -> Reponse {
        try await withCheckedThrowingContinuation {
            questions.append(question)
            suites.append($0)
        }
    }

    func recevoir(_ nombre: Int) async { while questions.count < nombre { await Task.yield() } }
    func repondre(_ rang: Int, _ resultat: Result<Reponse, any Error>) { suites[rang].resume(with: resultat) }

    func demarrer() { demarrages += 1 }
    func examiner(_ id: UUID) {}
    func reessayer(_ id: UUID) {}
    func insister(_ id: UUID) {}
    func enregistrementEnCours(_ actif: Bool) {}
    func arreter() async {}
}
