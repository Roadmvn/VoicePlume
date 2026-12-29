import Doublures
import Foundation
@testable import Noyau
import Testing

/// Ce que le disque refuse, ce que la personne en voit, et ce qui repart ensuite.
@MainActor @Suite struct CatalogueTests {
    let id = Exemples.prete.id

    /// Réunion prête, avec son, dont une seconde rédaction est demandée.
    func ouvrir(_ changer: (inout RangementEnMemoire.Contenu) -> Void = { _ in }) -> (Catalogue, RangementEnMemoire) {
        var c = RangementEnMemoire.Contenu(Exemples.prete)
        (c.son, c.transcription, c.comptesRendus) = (true, Exemples.transcription, [1: Exemples.compteRendu])
        c.reunion.versionVoulue = 2
        changer(&c)
        let rangement = RangementEnMemoire([c, .init(Exemples.enPreparation)])
        return (Catalogue(rangement), rangement)
    }

    func suivante(_ c: Catalogue) -> EtapePreparation? {
        guard let r = c[id], let p = c.presences[id] else { return nil }
        return .suivante(r, p)
    }

    var corrigee: Transcription {
        var t = Exemples.transcription
        t.repliques[1].corriger("Oui, parfaitement.")
        return t
    }

    func compteRendu(_ version: Int = 1, _ resume: String = "Corrigé.", reluLe: Date? = nil) -> CompteRendu {
        var c = CompteRendu(
            version: version, modele: "equipe", revision: 1, creeLe: Exemples.jour, resume: resume, sujets: [], decisions: [], questions: [],
            taches: [])
        c.reluLe = reluLe
        return c
    }

    // MARK: Corrections

    /// Quitter la fiche puis y revenir, ou exporter depuis la liste, passe par ces lectures.
    @Test func laCorrectionEnAttenteEstCelleQuOnRelit() throws {
        let (c, rangement) = ouvrir()
        rangement.simulerDisquePlein(true)
        c.corriger(corrigee, pour: id)
        c.corriger(compteRendu(), pour: id)
        #expect(c.transcription(id) == corrigee)
        #expect(c.compteRendu(id)?.resume == "Corrigé." && c.compteRendu(id, version: 1)?.resume == "Corrigé.")
        #expect(try rangement.transcription(id) == Exemples.transcription)
        #expect(c.probleme == .disquePlein)
        // La correction d'une version ne passe pas pour une autre.
        #expect(c.compteRendu(id, version: 2) == nil)

        rangement.simulerDisquePlein(false)
        #expect(c.transcription(id) == corrigee && c.probleme == nil)
        #expect(try rangement.transcription(id) == corrigee && rangement.compteRendu(id, version: 1)?.resume == "Corrigé.")
        #expect(c[id]?.revision == 2)
    }

    /// Personne ne touche à rien : ce qui attend s'écrit seul, et le bandeau s'en va.
    @Test func ceQuiAttendSEcritSeulQuandLaPlaceRevient() async throws {
        let (c, rangement) = ouvrir()
        (c.calme, c.nouvelEssai) = (0.01, 0.02)
        rangement.simulerDisquePlein(true)
        c.noter("À garder", pour: id)
        try await attendre { c.probleme == .disquePlein }
        rangement.simulerDisquePlein(false)
        try await attendre { c.probleme == nil }
        #expect(try rangement.notes(id) == "À garder")
    }

    private func attendre(_ vrai: () -> Bool) async throws {
        for _ in 0..<1000 where !vrai() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(vrai())
    }

    /// La fiche se ferme après la suppression et envoie ses derniers changements : ils n'ont plus d'objet.
    @Test func uneReunionSupprimeeNeRevientPasAvecSaCorrection() {
        let (c, rangement) = ouvrir()
        c.corriger(corrigee, pour: id)
        c.noter("Trop tard", pour: id)
        c.supprimer(id)
        c.corriger(compteRendu(), pour: id)
        c.noter("Encore plus tard", pour: id)
        c.modifier(id) { $0.titre = "Fantôme" }
        c.toutEnregistrer()
        #expect(c[id] == nil && c.illisibles.isEmpty && c.notes[id] == nil && c.probleme == nil)
        // Et rien n'attend plus : un problème suivant peut se lever.
        rangement.simulerDisquePlein(true)
        c.noter("Autre", pour: Exemples.enPreparation.id)
        c.toutEnregistrer()
        rangement.simulerDisquePlein(false)
        c.toutEnregistrer()
        #expect(c.probleme == nil)
    }

    /// De même pour un texte supprimé seul : le champ de la fiche se ferme après lui.
    @Test func unTexteSupprimeNeRevientPasAvecSaCorrection() throws {
        let (c, rangement) = ouvrir()
        c.corriger(compteRendu(), pour: id)
        c.supprimerCompteRendu(id, version: 1)
        c.corriger(compteRendu(), pour: id)
        c.corriger(corrigee, pour: id)
        c.supprimerTranscription(id)
        c.corriger(corrigee, pour: id)
        c.toutEnregistrer()
        #expect(try rangement.compteRendu(id, version: 1) == nil && rangement.transcription(id) == nil && c[id]?.revision == 1)
    }

    /// Texte arrivé à sa date pendant que le disque était plein : la correction ne doit pas le réécrire ensuite.
    @Test func unTextePurgeNeRevientPasAvecSaCorrection() throws {
        let (c, rangement) = ouvrir { $0.reunion = Reunion(id: Exemples.prete.id, titre: "Vieille", debut: .now - 100 * 86_400, statut: .acceptee, prises: []) }
        rangement.simulerDisquePlein(true)
        c.corriger(corrigee, pour: id)
        c.corriger(compteRendu(), pour: id)
        c.purger(Exemples.conformite)
        rangement.simulerDisquePlein(false)
        c.toutEnregistrer()
        #expect(try rangement.transcription(id) == nil && c.transcription(id) == nil)
        // Le compte rendu, lui, a une date plus lointaine.
        #expect(try rangement.compteRendu(id, version: 1)?.resume == "Corrigé.")
    }

    // MARK: Suppressions refusées

    @Test func uneReunionQuiResisteResteALEcranSansAucunMoteur() {
        let (c, rangement) = ouvrir()
        #expect(suivante(c) == .rediger)
        rangement.refuserDeSupprimer(.tout)
        c.supprimer(id)
        for geste in [{}, { c.relire(id) }, { c.recharger() }, { c.modifier(id) { $0.titre = "Autre" } }, { c.reessayer() }] {
            geste()
            #expect(c[id]?.statut == .aSupprimer && suivante(c) == nil && c.probleme == .suppressionImpossible)
        }
        #expect(c.reunions.map(\.id) == [Exemples.enPreparation.id, id])
        rangement.refuserDeSupprimer(nil)
        c.reessayer()
        #expect(c[id] == nil && c.presences[id] == nil && c.probleme == nil)
    }

    /// Sur un disque plein, la fiche n'a pas pu noter la suppression : elle se dit toujours acceptée.
    @Test func laDemandeTientMemeSiLeDisqueNeLAPasNotee() throws {
        let (c, rangement) = ouvrir()
        rangement.simulerDisquePlein(true)
        rangement.refuserDeSupprimer(.tout)
        c.supprimer(id)
        rangement.simulerDisquePlein(false)
        #expect(try rangement.reunion(id).statut == .acceptee)
        for geste in [{}, { c.relire(id) }, { c.recharger() }] {
            geste()
            #expect(c[id]?.statut == .aSupprimer && suivante(c) == nil)
        }
    }

    @Test func uneReunionAbimeeQuiResisteResteListee() {
        let (c, rangement) = ouvrir()
        rangement.abimer(id)
        c.recharger()
        #expect(c.illisibles == [id])
        rangement.refuserDeSupprimer(.tout)
        c.supprimer(id)
        c.recharger()
        #expect(c.illisibles == [id] && c.probleme == .suppressionImpossible)
        rangement.refuserDeSupprimer(nil)
        c.supprimer(id)
        #expect(c.illisibles.isEmpty && c.probleme == nil)
    }

    /// Personne n'a cliqué sur « Réessayer » : la purge suivante termine.
    @Test func laPurgeRecommenceUneSuppressionRefusee() {
        let (c, rangement) = ouvrir { $0.reunion = Reunion(id: Exemples.prete.id, titre: "Récente", debut: .now, statut: .acceptee, prises: []) }
        rangement.refuserDeSupprimer(.tout)
        c.supprimer(id)
        c.purger(nil)
        #expect(c[id]?.statut == .aSupprimer && c.probleme == .suppressionImpossible)
        rangement.refuserDeSupprimer(nil)
        c.purger(nil)
        #expect(c[id] == nil && c.probleme == nil && c.reunions.count == 1)
    }

    @Test func uneTranscriptionQuiResisteNeLanceAucuneRedaction() throws {
        let (c, rangement) = ouvrir()
        rangement.refuserDeSupprimer(.tout)
        c.supprimerTranscription(id)
        #expect(c.probleme == .suppressionImpossible && c.transcription(id) != nil && suivante(c) == nil)
        rangement.refuserDeSupprimer(nil)
        c.reessayer()
        #expect(try rangement.transcription(id) == nil && c.presences[id]?.transcription == false && c.probleme == nil)
    }

    /// Le texte a résisté, puis toute la réunion est arrivée à sa date : plus rien à recommencer.
    @Test func uneSuppressionPartielleSOublieAvecSaReunion() {
        let (c, rangement) = ouvrir { $0.reunion = Reunion(id: Exemples.prete.id, titre: "Vieille", debut: .now - 400 * 86_400, statut: .acceptee, prises: []) }
        rangement.refuserDeSupprimer(.tout)
        c.supprimerTranscription(id)
        c.supprimerCompteRendu(id, version: 1)
        #expect(c.probleme == .suppressionImpossible)
        rangement.refuserDeSupprimer(nil)
        c.purger(Exemples.conformite)
        #expect(c[id] == nil && c.probleme == nil)
    }

    @Test func unCompteRenduQuiResisteNEstPasReecrit() throws {
        let (c, rangement) = ouvrir()
        rangement.refuserDeSupprimer(.tout)
        c.supprimerCompteRendu(id, version: 1)
        #expect(c.probleme == .suppressionImpossible && c.presences[id]?.versions == [1] && suivante(c) == nil)
        rangement.refuserDeSupprimer(nil)
        c.reessayer()
        #expect(c.presences[id]?.versions == [] && suivante(c) == nil && c.probleme == nil)
        #expect(try rangement.transcription(id) != nil)
    }

    /// La personne corrige un texte que le disque vient de refuser de supprimer : elle le garde, avec sa correction. Ce qu'elle n'a pas
    /// repris part toujours.
    @Test(arguments: [true, false]) func unCompteRenduCorrigeApresUneSuppressionRefuseeReste(disquePlein: Bool) throws {
        let (c, rangement) = ouvrir()
        rangement.refuserDeSupprimer(.tout)
        rangement.simulerDisquePlein(disquePlein)
        c.supprimerTranscription(id)
        c.supprimerCompteRendu(id, version: 1)
        c.corriger(compteRendu(), pour: id)
        #expect(c.probleme == .suppressionImpossible)
        rangement.refuserDeSupprimer(nil)
        rangement.simulerDisquePlein(false)
        c.reessayer()
        #expect(try rangement.compteRendu(id, version: 1)?.resume == "Corrigé." && rangement.transcription(id) == nil && c.problemes.isEmpty)
    }

    @Test func uneTranscriptionCorrigeeApresUneSuppressionRefuseeReste() throws {
        let (c, rangement) = ouvrir()
        rangement.refuserDeSupprimer(.tout)
        c.supprimerTranscription(id)
        c.corriger(corrigee, pour: id)
        // Le bandeau s'en va : plus rien n'attend d'être supprimé.
        #expect(c.probleme == nil)
        rangement.refuserDeSupprimer(nil)
        c.reessayer()
        #expect(try rangement.transcription(id) == corrigee && c.transcription(id) == corrigee)
    }

    /// Supprimer est justement ce qui rend de la place.
    @Test func surUnDisquePleinUnCompteRenduSeSupprime() {
        let (c, rangement) = ouvrir()
        rangement.simulerDisquePlein(true)
        c.supprimerCompteRendu(id, version: 1)
        #expect(c.presences[id]?.versions == [])
        // Le champ de la fiche se ferme après : la fiche reste à mettre à jour, sinon cette version serait réécrite.
        c.corriger(compteRendu(), pour: id)
        rangement.simulerDisquePlein(false)
        c.reessayer()
        #expect(suivante(c) == nil && c.probleme == nil)
    }

    @Test func surUnDisquePleinLeSonSeSupprime() throws {
        let (c, rangement) = ouvrir()
        var arretes: [UUID] = []
        c.avantSuppression = { arretes.append($0) }
        rangement.simulerDisquePlein(true)
        c.jeterLeSon(id)
        #expect(c.presences[id]?.son == false && arretes == [id] && c.transcription(id) != nil)
    }

    /// Le son est la seule trace d'une réunion pas encore transcrite.
    @Test func surUnDisquePleinUnSonSansTexteReste() {
        let (c, rangement) = ouvrir { $0.transcription = nil }
        rangement.simulerDisquePlein(true)
        c.jeterLeSon(id)
        #expect(c.presences[id]?.son == true && c.probleme == .disquePlein)
    }

    @Test func lesMotsDUnPassageSupprimePartentAvecLui() throws {
        let (c, rangement) = ouvrir { ($0.mots, $0.separation) = (Exemples.mots, Exemples.separation) }
        #expect(try rangement.mots(id)?.autres.mots.isEmpty == false && c.presences[id]?.extraits == true)
        c.corriger(sansLePassage, pour: id)
        c.oublierLesParoles(id)
        #expect(c.presences[id]?.extraits == false)
        #expect(try rangement.mots(id)?.autres.mots.isEmpty == true)
        // La parole détectée reste : le contrôle compte sur elle.
        #expect(try rangement.mots(id)?.autres.paroles == Exemples.mots.autres.paroles)
    }

    private var sansLePassage: Transcription {
        var t = Exemples.transcription
        t.repliques.removeAll { $0.numero == 4 }
        return t
    }

    /// Le disque a refusé : ces mots repartent au clic sur « Réessayer » ou à la purge suivante, jamais oubliés entre-temps.
    @Test(arguments: [true, false]) func lesMotsQuiResistentPartentEnsuite(parLaPurge: Bool) throws {
        let (c, rangement) = ouvrir {
            $0.mots = Exemples.mots
            $0.reunion = Reunion(id: Exemples.prete.id, titre: "Récente", debut: .now, statut: .acceptee, prises: [])
        }
        rangement.simulerDisquePlein(true)
        c.corriger(sansLePassage, pour: id)
        c.oublierLesParoles(id)
        c.reessayer()
        #expect(try rangement.mots(id)?.autres.mots.isEmpty == false && c.probleme == .disquePlein)
        rangement.simulerDisquePlein(false)
        if parLaPurge { c.purger(nil) } else { c.reessayer() }
        #expect(try rangement.mots(id)?.autres.mots.isEmpty == true)
        c.reessayer()
        #expect(c.problemes.isEmpty)
    }

    /// Mac à la mauvaise date pendant la réunion : seul le dossier connaît la vraie, et un moteur lit peut-être ce son.
    @Test func laPurgePrevientAussiPourUneDateFausse() {
        let (c, _) = ouvrir {
            $0.reunion = Reunion(id: Exemples.prete.id, titre: "Dans un an", debut: .now + 365 * 86_400, statut: .acceptee, prises: [])
            $0.creeLe = .now - 8 * 86_400
        }
        var prevenues: [UUID] = []
        c.avantSuppression = { prevenues.append($0) }
        c.purger(nil)
        #expect(prevenues.contains(id) && c.presences[id]?.son == false)
    }

    @Test func laDateDeSuppressionDuSonSeVoitToutDeSuite() {
        let (c, _) = ouvrir()
        #expect(c[id]?.sonSupprimeLe == nil)
        c.supprimerTranscription(id)
        #expect(c[id]?.sonSupprimeLe != nil && c.presences[id]?.son == false)
    }

    // MARK: Problèmes

    @Test func unePurgeRefuseeResteVisible() {
        let (c, rangement) = ouvrir()
        rangement.refuserDeSupprimer(.tout)
        c.purger(nil)
        #expect(c.probleme == .suppressionImpossible)
        c.recharger()
        c.noter("Une écriture qui passe", pour: id)
        c.toutEnregistrer()
        c.modifier(id) { $0.titre = "Autre" }
        #expect(c.probleme == .suppressionImpossible)
        rangement.refuserDeSupprimer(nil)
        c.purger(nil)
        #expect(c.probleme == nil && c.presences[id]?.son == false)
    }

    /// Chacun part quand il est réglé, dans un ordre ou dans l'autre, sans emporter celui qui reste.
    @Test(arguments: [true, false]) func deuxProblemesQuiSeSuivent(leDisqueDAbord: Bool) {
        let (c, rangement) = ouvrir()
        rangement.simulerDisquePlein(true)
        c.noter("À garder", pour: id)
        c.toutEnregistrer()
        rangement.refuserDeSupprimer(.tout)
        c.supprimer(Exemples.enPreparation.id)
        #expect(c.problemes == [.disquePlein, .suppressionImpossible] && c.probleme == .suppressionImpossible)
        if leDisqueDAbord { rangement.simulerDisquePlein(false) } else { rangement.refuserDeSupprimer(nil) }
        c.reessayer()
        #expect(c.probleme == (leDisqueDAbord ? .suppressionImpossible : .disquePlein))
        rangement.simulerDisquePlein(false)
        rangement.refuserDeSupprimer(nil)
        c.reessayer()
        #expect(c.probleme == nil && c.reunions.map(\.id) == [id])
    }

    /// Une fiche refusée sur-le-champ n'attend nulle part : seule une vraie écriture dit que la place est revenue.
    @Test func unRefusSansRienEnAttenteSeLeveParUneEcriture() {
        let (c, rangement) = ouvrir()
        rangement.simulerDisquePlein(true)
        c.modifier(id) { $0.titre = "Autre" }
        c.recharger()
        c.reessayer()
        #expect(c.probleme == .disquePlein)
        rangement.simulerDisquePlein(false)
        c.recharger()
        #expect(c.probleme == .disquePlein)
        c.reessayer()
        #expect(c.probleme == nil)
    }

    /// macOS peut retirer l'accès au son du Mac à chaque nouvelle version, de l'application ou de macOS.
    @Test func laVerificationDuSonDuMacNeVautQuAvecCesVersions() throws {
        let (c, rangement) = ouvrir()
        #expect(!c.sonDuMacRecu)
        c.noterLEssai(recu: true)
        #expect(c.sonDuMacRecu && c.reglages.essaiVisio?.aJour == true)
        #expect(try rangement.reglages().essaiVisio == c.reglages.essaiVisio)
        c.regler { $0.essaiVisio = .init(date: .now, recu: true, versions: "ancienne") }
        #expect(!c.sonDuMacRecu && c.reglages.essaiVisio?.aJour == false)
        c.noterLEssai(recu: false)
        #expect(!c.sonDuMacRecu && c.reglages.essaiVisio?.aJour == true)
    }

    @Test func desModelesManquantsNePartentQuAvecEux() {
        let (c, _) = ouvrir()
        c.signaler(.modelesManquants)
        c.signaler(.disquePlein)
        c.reessayer()
        #expect(c.problemes == [.modelesManquants])
        c.lever(.modelesManquants)
        #expect(c.probleme == nil)
    }

    // MARK: Relecture

    /// La liste lit `reluLe` dans la fiche : il doit suivre la version affichée, quoi qu'il arrive.
    @Test func laRelectureSuitLaVersionAffichee() throws {
        let (c, rangement) = ouvrir()
        let hier = Exemples.jour, demain = Exemples.jour + 86_400
        #expect(c[id]?.reluLe == nil)
        c.corriger(compteRendu(reluLe: hier), pour: id)
        c.toutEnregistrer()
        #expect(c[id]?.reluLe == hier && rangement.fiche(id).reluLe == hier)
        // Une nouvelle rédaction est un brouillon.
        try rangement.enregistrer(compteRendu(2), pour: id)
        c.relire(id)
        #expect(c[id]?.reluLe == nil && rangement.fiche(id).reluLe == nil)
        c.modifier(id) { $0.versionAffichee = 1 }
        #expect(c[id]?.reluLe == hier)
        // Corriger une version qui n'est pas affichée ne change rien.
        c.corriger(compteRendu(2, reluLe: demain), pour: id)
        c.toutEnregistrer()
        #expect(c[id]?.reluLe == hier)
        c.supprimerCompteRendu(id, version: 1)
        #expect(c[id]?.reluLe == demain)
        c.corriger(compteRendu(2), pour: id)
        c.toutEnregistrer()
        #expect(c[id]?.reluLe == nil)
        c.supprimerCompteRendu(id, version: 2)
        #expect(c[id]?.reluLe == nil)
    }

    /// Le moteur a fini pendant que l'application se fermait.
    @Test func laRelectureEstVerifieeAuLancement() throws {
        let (c, rangement) = ouvrir()
        c.corriger(compteRendu(reluLe: Exemples.jour), pour: id)
        c.toutEnregistrer()
        try rangement.enregistrer(compteRendu(2), pour: id)
        #expect(rangement.fiche(id).reluLe == Exemples.jour)
        #expect(Catalogue(rangement)[id]?.reluLe == nil && rangement.fiche(id).reluLe == nil)
    }
}

extension RangementEnMemoire {
    fileprivate func fiche(_ id: UUID) -> Reunion { try! reunion(id) }
}
