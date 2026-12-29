import Foundation
import Noyau
import Observation

@MainActor @Observable
public final class FausseSeance: Seance {
    public var etat: EtatSeance
    public var visioEnCours: Bool

    public init(_ etat: EtatSeance = .repos, visioEnCours: Bool = false) {
        self.etat = etat
        self.visioEnCours = visioEnCours
    }

    public func demander(suiteDe reunion: UUID?) { etat = .rappel(suiteDe: reunion) }
    public func demanderArret() { if case .enregistre(let id) = etat { etat = .arretPropose(id, .clic) } }
    public func refuser() { if case .enregistre(let id) = etat { etat = .refus(id) } }
    public func arreter() async { etat = .repos }
}

@MainActor @Observable
public final class FauxAtelier: Atelier {
    public var etats: [UUID: EtatPreparation]
    public var memoire = PressionMemoire.normale
    public var mac = EtatDuMac.pret
    public var redactionPossible = true
    public var questionsPossibles = true
    public var attenteQuestion: Attente?
    public private(set) var examinees: [UUID] = []

    public init(_ etats: [UUID: EtatPreparation] = [:]) { self.etats = etats }

    public func demarrer() {}
    public func examiner(_ id: UUID) { examinees.append(id) }
    public func reessayer(_ id: UUID) { examinees.append(id) }
    public func insister(_ id: UUID) { examinees.append(id) }
    public func enregistrementEnCours(_ actif: Bool) {}
    public func demander(_ question: String) async throws -> Reponse { .pasTrouve }
    public func arreter() async {}
}

/// Garde la dernière copie sans toucher au presse-papiers du Mac.
@MainActor
public final class FauxExportateur: Exportateur {
    public private(set) var copie = ""

    public init() {}

    public func word(_ document: DocumentReunion, _ contenu: Contenu) throws -> Data { Data(document.reunion.titre.utf8) }
    public func nomDeFichier(_ reunion: Reunion) -> String { reunion.titre }
    public func copier(_ document: DocumentReunion, _ contenu: Contenu) { copie = document.reunion.titre }
    public func copier(texte: String) { copie = texte }
    public func sortDuMac(_ dossier: URL) -> Bool { false }
}

/// N'ouvre rien et ne change aucun réglage.
@MainActor
public final class FauxGestes: GestesSysteme {
    public private(set) var ouvreALaSession = false
    public private(set) var reglagesOuverts: [Autorisation] = []

    public init() {}

    public func ouvrirReglagesDuMac(_ autorisation: Autorisation) { reglagesOuverts.append(autorisation) }
    public func ouvrirALaSession(_ actif: Bool) throws { ouvreALaSession = actif }
}

extension Contexte {
    /// Trois réunions : une prête, une en préparation, une coupée. Chaque service peut être remplacé.
    public static func exemple(
        seance: any Seance = FausseSeance(), atelier: (any Atelier)? = nil, rangement: (any Rangement)? = nil,
        enregistreur: any Enregistreur = FauxEnregistreur(), autorisations: any Autorisations = FaussesAutorisations(),
        recherche: any Recherche = FausseRecherche(), conformite: Conformite? = Exemples.conformite, usage: ProfilLivraison? = nil
    ) -> Contexte {
        var prete = RangementEnMemoire.Contenu(Exemples.prete)
        prete.transcription = Exemples.transcription
        prete.comptesRendus = [1: Exemples.compteRendu]
        prete.mots = Exemples.mots
        prete.separation = Exemples.separation
        prete.notes = "Relancer Karim sur le certificat."
        var reglages = Reglages()
        reglages.nom = "Antoine"
        reglages.accueil = 5
        reglages.vocabulaire = [Terme("Tilverne", variantes: ["tilver ne"])]
        let memoire = RangementEnMemoire([prete, .init(Exemples.enPreparation), .init(Exemples.interrompue)], reglages: reglages)
        return Contexte(
            catalogue: Catalogue(rangement ?? memoire), aiguillage: Aiguillage(), seance: seance,
            atelier: atelier ?? FauxAtelier([
                Exemples.enPreparation.id: EtatPreparation(etape: .separer, activite: .enCours(part: 0.4, resteSecondes: 120)),
            ]),
            enregistreur: enregistreur, autorisations: autorisations, recherche: recherche, assembleur: FauxAssembleur(),
            exportateur: FauxExportateur(), gestes: FauxGestes(), usage: usage ?? conformite.map(ProfilLivraison.organisation) ?? .essai)
    }
}
