import Doublures
import EcransReunions
import Foundation
import Noyau

/// Un état à dessiner.
@MainActor
struct Cas {
    let nom: String
    let contexte: Contexte
    var question = Interrogation()
    var poser: String?
    var renommee: UUID?
    /// Geste fait une fois la fenêtre dessinée, comme un clic.
    var ensuite: (Contexte) -> Void = { _ in }
}

/// Réunions fictives, datées par rapport à aujourd'hui pour montrer tous les groupes.
@MainActor
enum Fictives {
    static let matin = Calendar.current.startOfDay(for: .now)

    static func date(_ jours: Int, _ heure: Int, _ minute: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: jours, to: matin)!.addingTimeInterval(Double(heure * 3600 + minute * 60))
    }

    static func reunion(
        _ titre: String?, _ debut: Date, minutes: Double, _ statut: Statut = .acceptee, reglee: Bool = true
    ) -> Reunion {
        var r = Reunion(
            titre: titre ?? Horaire.titreParDefaut(debut), debut: debut, statut: statut,
            prises: [PriseDeSon(numero: 1, debut: debut, prevenusLe: debut, duree: minutes * 60)], noms: [0: "Antoine"])
        if reglee { r.nomsReglesLe = debut }
        return r
    }

    static func contenu(_ r: Reunion, texte: Bool = true, redige: Bool = true, relu: Bool = true, son: Bool = false)
        -> RangementEnMemoire.Contenu
    {
        var c = RangementEnMemoire.Contenu(r)
        c.son = son
        if texte { c.transcription = Exemples.transcription }
        if r.nomsReglesLe == nil, texte { c.separation = Exemples.separation }
        if redige {
            var compteRendu = Exemples.compteRendu
            compteRendu.reluLe = relu ? r.debut : nil
            c.comptesRendus = [1: compteRendu]
        }
        return c
    }

    /// Une réunion autour d'une table, les voix encore sans nom.
    static func table(redige: Bool) -> RangementEnMemoire.Contenu {
        var r = reunion("Préparation du salon", date(0, 9, 30), minutes: 22, reglee: false)
        r.visio = false
        var c = contenu(r, redige: redige, relu: false, son: true)
        let table = Exemples.contenuDeTable
        (c.mots, c.separation, c.transcription, c.controle) = (table.mots, table.separation, table.transcription, table.controle)
        return c
    }

    /// Le disque refuse de supprimer cette réunion.
    static func resistante(_ r: Reunion) -> Contexte {
        let c = contexte(contenu(r, texte: r.statut == .acceptee, redige: r.statut == .acceptee, son: true))
        (c.rangement as! RangementEnMemoire).refuserDeSupprimer(.tout)
        c.catalogue.supprimer(r.id)
        return c
    }

    /// Réunions finies, communes à tous les états.
    static let anciennes: [RangementEnMemoire.Contenu] = [
        contenu(reunion("Point hebdomadaire", date(-1, 10, 0), minutes: 31), relu: false),
        contenu(
            reunion(
                "Préparation du comité de pilotage avec Tilverne : calendrier, budget et reprise des données de l'ancien site",
                date(-20, 9, 30), minutes: 74)),
        contenu(reunion("Choix du prestataire", date(-24, 16, 0), minutes: 47)),
        contenu(reunion("Rendez-vous Tilverne", date(-40, 11, 15), minutes: 58)),
        contenu(reunion("Point budget", date(-46, 14, 0), minutes: 26)),
    ]

    static func contexte(
        _ courante: RangementEnMemoire.Contenu? = nil, etat: EtatPreparation? = nil, seance: EtatSeance = .repos,
        visio: Bool = false, autres: [RangementEnMemoire.Contenu] = anciennes, abimee: UUID? = nil,
        micro: EtatMicro = .autorise, essai: Bool? = true, versions: String = Reglages.EssaiVisio.versionsActuelles,
        recherche: any Recherche = FausseRecherche(), conformite: Conformite? = Exemples.conformite, usage: ProfilLivraison? = nil,
        regler: (FauxAtelier, Catalogue) -> Void = { _, _ in }
    ) -> Contexte {
        var reglages = Reglages()
        reglages.nom = "Antoine Martin"
        reglages.vocabulaire = [
            Terme("Tilverne", variantes: ["tilver ne", "til verne"]), Terme("Karine Aubrac", variantes: ["aubraque"]),
            Terme("DORA"),
        ]
        reglages.essaiVisio = essai.map { .init(date: date(0, 9, 12), recu: $0, versions: versions) }
        let rangement = RangementEnMemoire((courante.map { [$0] } ?? []) + autres, reglages: reglages)
        let atelier = FauxAtelier()
        if let courante, let etat { atelier.etats = [courante.reunion.id: etat] }
        let c = Contexte.exemple(
            seance: FausseSeance(seance, visioEnCours: visio), atelier: atelier, rangement: rangement,
            autorisations: FaussesAutorisations(micro: micro, visioRecue: essai ?? false), recherche: recherche,
            conformite: conformite, usage: usage)
        if let abimee {
            rangement.abimer(abimee)
            // Connue du catalogue, elle garde son titre : seul un de ses textes résiste. Sinon, même sa fiche est illisible.
            if c.catalogue[abimee] == nil { c.catalogue.recharger() } else { _ = c.catalogue.transcription(abimee) }
        }
        c.aiguillage.reunion = courante?.reunion.id ?? abimee
        regler(atelier, c.catalogue)
        return c
    }
}

/// Répond toujours la même chose à une question.
@MainActor @Observable
final class AtelierQuiRepond: Atelier {
    enum Suite { case reponse(Reponse), attend, erreur(ErreurReunions) }

    let etats: [UUID: EtatPreparation] = [:]
    let memoire = PressionMemoire.normale
    let mac = EtatDuMac.pret
    let redactionPossible = true
    let questionsPossibles = true
    let attenteQuestion: Attente?
    private let suite: Suite

    init(_ suite: Suite, attente: Attente? = nil) { (self.suite, attenteQuestion) = (suite, attente) }

    func demander(_ question: String) async throws -> Reponse {
        switch suite {
        case .reponse(let r): return r
        case .erreur(let e): throw e
        case .attend:
            try await Task.sleep(for: .seconds(3600))
            return .pasTrouve
        }
    }

    func demarrer() {}
    func examiner(_ id: UUID) {}
    func reessayer(_ id: UUID) {}
    func insister(_ id: UUID) {}
    func enregistrementEnCours(_ actif: Bool) {}
    func arreter() async {}
}

struct RechercheEnPanne: Recherche {
    func chercher(_ texte: String) async throws -> [Trouvaille] { throw ErreurReunions.dossierIntrouvable }
    func passages(pour question: String, limite: Int) async throws -> [Passage] { [] }
}

/// L'essai du son dure tant que l'image se dessine.
struct EssaiSansFin: Autorisations {
    func micro() -> EtatMicro { .autorise }
    func demanderMicro() async -> EtatMicro { .autorise }
    func ecouter(_ micro: Micro?) -> AsyncStream<Float> { AsyncStream { $0.finish() } }

    func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool {
        niveau(0.6)
        try? await Task.sleep(for: .seconds(3600))
        return true
    }
}

final class GestesRefuses: GestesSysteme {
    let ouvreALaSession = false

    func ouvrirReglagesDuMac(_ autorisation: Autorisation) {}
    func ouvrirALaSession(_ actif: Bool) throws { throw ErreurReunions.ecritureImpossible }
}
