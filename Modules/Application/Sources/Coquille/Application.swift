import Assemblage
import Capture
import EcransSeance
import Export
import Foundation
import Noyau
import OSLog
import Preparation
import Stockage

/// Ce que l'application reçoit du Mac : dossiers, programmes et appareils. Les essais donnent les leurs.
@MainActor public struct Moyens {
    public var reunions = Emplacements.reunions
    public var modeles = Emplacements.modeles
    /// `nil` = à côté du programme de l'application.
    public var moteurs: URL?
    public var manifeste = ManifesteModeles.livre()
    public var usage = ProfilLivraison.livre()
    public var enregistreur: any Enregistreur = EnregistreurMac()
    public var ecoute: any EcouteVisio = EcouteVisioMac()
    public var autorisations: any Autorisations = AutorisationsMac()
    public var exportateur: any Exportateur = ExportateurMac()
    public var gestes: any GestesSysteme
    /// Faux dans les essais.
    public var iconeDeBarre = true
    /// Au-delà, le programme se ferme même si un arrêt ne répond plus. macOS, lui, attend une minute avant d'annuler une extinction.
    public var delaiDeSortie = 10.0
    /// Le dossier des réunions n'existe pas toujours au premier lancement, le dossier personnel si.
    var octetsLibres: @MainActor () -> Int64 = { Machine.octetsLibres(.homeDirectory) }
    /// `nil` dans les essais qui font avancer eux-mêmes le temps de la séance.
    var battement: Duration? = .seconds(1)

    public init(gestes: any GestesSysteme) { self.gestes = gestes }
}

/// Les services, reliés une fois pour toutes, et ce qui se répète tant que l'application est ouverte.
@MainActor public final class Application {
    public let contexte: Contexte
    let delaiDeSortie: Double
    private var minuterie: Task<Void, Never>?
    private var dernierePurge = ContinuousClock.now
    /// Remplacé par les tests.
    var entreDeuxPurges = Duration.seconds(Seuils.purge)

    /// L'ordre compte : personne d'autre n'a le dossier, puis il est remis en état, puis les écrans le lisent.
    public init(_ moyens: Moyens) throws {
        // Avant la moindre écriture ou purge, y compris au retour d’une ancienne version.
        guard let usage = moyens.usage else { throw ProfilInvalide() }
        let rangement = try RangementFichiers(racine: moyens.reunions)
        try Self.remettreEnEtat(rangement)
        Self.viderLeTemporaire(.temporaryDirectory, conteneur: ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"])

        let catalogue = Catalogue(rangement), recherche = RechercheFichiers(rangement)
        let atelier = AtelierLocal(
            catalogue: catalogue, recherche: recherche, ecoute: moyens.ecoute,
            lanceur: MoteurEnfant(programmes: moyens.moteurs, modeles: moyens.modeles, manifeste: moyens.manifeste),
            manifeste: moyens.manifeste, modeles: moyens.modeles)
        let seance = SeanceLocale(
            catalogue: catalogue, enregistreur: moyens.enregistreur, ecoute: moyens.ecoute, atelier: atelier,
            usage: usage, octetsLibres: moyens.octetsLibres, battement: moyens.battement)
        contexte = Contexte(
            catalogue: catalogue, aiguillage: Aiguillage(), seance: seance, atelier: atelier, enregistreur: moyens.enregistreur,
            autorisations: moyens.autorisations, recherche: recherche, assembleur: AssembleurStandard(),
            exportateur: moyens.exportateur, gestes: moyens.gestes, usage: usage)
        delaiDeSortie = moyens.delaiDeSortie
    }

    /// Termine les suppressions coupées, note les enregistrements coupés et rend la place qu'ils avaient réservée.
    private static func remettreEnEtat(_ rangement: RangementFichiers) throws {
        try rangement.reprendre()
        let coupees = try rangement.inventaire().reunions.filter { [.enregistrement, .interrompue].contains($0.statut) }
        for r in coupees { EnregistreurMac.rendreLaPlaceReservee(rangement.dossier(r.id)) }
        // Sur un disque plein, la coupure ne peut s'écrire qu'une fois cette place rendue.
        if coupees.contains(where: { $0.statut == .enregistrement }) { try rangement.reprendre() }
    }

    /// Un arrêt brutal peut y laisser du son ou du texte. `conteneur` : identifiant donné par macOS dans le bac à sable.
    /// Selon les versions de macOS, il est dans « Containers/<identifiant>/Data/tmp » ou dans « T/<identifiant> » : un dossier qui
    /// porte cet identifiant est à nous. Sans lui, c'est celui de tous les programmes du Mac : ne jamais y toucher.
    static func viderLeTemporaire(_ dossier: URL, conteneur: String?) {
        guard let conteneur else { return }
        do {
            guard dossier.pathComponents.contains(conteneur) else { throw CocoaError(.fileNoSuchFile) }
            for f in try FileManager.default.contentsOfDirectory(at: dossier, includingPropertiesForKeys: nil) {
                try FileManager.default.removeItem(at: f)
            }
        } catch {
            // Un code, jamais un chemin : il contient le nom de la session.
            Logger(subsystem: Emplacements.nom, category: "lancement").error("temporaire non vidé, code \((error as NSError).code)")
        }
    }

    // MARK: Purge

    /// Au lancement, puis toutes les heures. La file repart après chaque purge : une coupure sans réponse vient peut-être d'être acceptée.
    func purger() {
        contexte.catalogue.purger(contexte.conformite)
        contexte.atelier.demarrer()
        dernierePurge = .now
        minuterie?.cancel()
        minuterie = Task { [weak self, entreDeuxPurges] in
            try? await Task.sleep(for: entreDeuxPurges)
            if !Task.isCancelled { self?.purger() }
        }
    }

    /// Au réveil du Mac, la date limite d'un son a pu passer pendant la veille.
    func purgerSiBesoin() {
        if dernierePurge.duration(to: .now) >= entreDeuxPurges { purger() }
    }

    // MARK: Sortie

    /// Met le son à l'abri, écrit les textes en attente et arrête le moteur. Tout reprend à la prochaine ouverture.
    func arreter() async {
        minuterie?.cancel()
        contexte.catalogue.toutEnregistrer()
        await contexte.seance.arreter()
        // La petite fenêtre rend ses notes et son titre quand l'enregistrement s'arrête.
        contexte.catalogue.toutEnregistrer()
        await contexte.atelier.arreter()
    }
}
