import Doublures
import EcranInvisible
import Foundation
import Noyau
import SwiftUI
import Synchronization
import Testing
@testable import EcransReunions

@MainActor @Suite struct QuestionTests {
    private let atelier = AtelierLent()
    private let question = Interrogation()
    private let preuve = Passage(
        reunion: Exemples.prete.id, titre: "Ouverture", date: jour, instant: 378, texte: "On décale au 1er décembre.")

    private func poser(_ texte: String, _ rang: Int = 1) async -> Task<Void, Never> {
        let t = question.poser(texte, .exemple(atelier: atelier))
        await atelier.recevoir(rang)
        return t
    }

    @Test func reponseAvecSonPassage() async {
        let t = await poser("Quand ?")
        #expect(question.etat == .enCours)
        atelier.repondre(0, .success(.trouvee(texte: "Le 1er décembre.", preuves: [preuve])))
        await t.value
        #expect(question.etat == .trouvee(texte: "Le 1er décembre.", preuves: [preuve]))
    }

    /// Une réponse que rien ne prouve n'est pas montrée.
    @Test func sansPassageVerifiablePasDeReponse() async {
        let supprimee = Passage(reunion: UUID(), titre: "Supprimée", date: jour, instant: 1, texte: "Oui.")
        for (rang, preuves) in [[], [supprimee]].enumerated() {
            let t = await poser("Quand ?", rang + 1)
            atelier.repondre(rang, .success(.trouvee(texte: "Demain.", preuves: preuves)))
            await t.value
            #expect(question.etat == .pasTrouve)
        }
    }

    /// Un enregistrement qui commence retient la question déjà posée : l'écran ne dit pas qu'elle avance.
    @Test func questionRetenueParUnEnregistrement() {
        let c = Contexte.exemple(atelier: atelier)
        atelier.attenteQuestion = .tour
        #expect(c.questionRetenue == nil)
        atelier.attenteQuestion = .enregistrement
        #expect(c.questionRetenue == "Votre question attend la fin de l'enregistrement en cours.")
    }

    @Test func reponseTardiveIgnoree() async {
        let premiere = await poser("Quand ?")
        let seconde = await poser("Qui ?", 2)
        atelier.repondre(0, .success(.trouvee(texte: "Le 1er décembre.", preuves: [preuve])))
        await premiere.value
        #expect(question.etat == .enCours)
        #expect(question.question == "Qui ?")
        question.arreter()
        atelier.repondre(1, .success(.trouvee(texte: "Karim.", preuves: [preuve])))
        await seconde.value
        #expect(question.etat == .aucune)
    }

    @Test func manqueDeMemoireDitALaPersonne() async {
        for (rang, (erreur, memoire)) in [(CodeEchec.memoireInsuffisante, true), (.interrompu, false)].enumerated() {
            let t = await poser("Quand ?", rang + 1)
            atelier.repondre(rang, .failure(ErreurReunions.moteur(erreur)))
            await t.value
            #expect(question.etat == .echec(memoire: memoire))
        }
    }
}

@MainActor @Suite struct RechercheTests {
    private func gras(_ extrait: String, _ recherche: String) -> [String] {
        let texte = Mots.enGras(extrait, recherche)
        return texte.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(texte[$0.range].characters) }
    }

    @Test func motEnGrasSansAccentNiMajuscule() {
        #expect(gras("Le Déploiement est prêt, le deploiement suit.", "déploiement") == ["Déploiement", "deploiement"])
    }

    /// Même règle que la recherche : le début d'un mot, sans la ponctuation ni les lettres isolées.
    @Test func motEnGrasCommeLaRechercheLeTrouve() {
        #expect(gras("On va à Paris, pas à Cormeilles-en-Parisis.", "à Paris") == ["Paris", "Paris"])
        #expect(gras("Le plan arrive dans un an.", "an") == ["an"])
        #expect(gras("On ouvre l'espace client.", "l'espace ?") == ["espace"])
    }

    @Test func deuxLettresAuMoins() {
        #expect(Mots.cherches(" d ") == nil)
        #expect(Mots.cherches(" de ") == "de")
    }

    @Test func resultatsParReunion() {
        let c = Contexte.exemple()
        let recues = [
            Trouvaille(reunion: Exemples.enPreparation.id, partie: .titre, extrait: "Réunion"),
            Trouvaille(reunion: Exemples.prete.id, partie: .notes, extrait: "Relancer"),
            Trouvaille(reunion: UUID(), partie: .notes, extrait: "Réunion supprimée"),
            Trouvaille(reunion: Exemples.enPreparation.id, partie: .transcription, instant: 3, extrait: "Bonjour"),
        ]
        let groupes = ResultatsDeReunion.former(recues, c.catalogue)
        #expect(groupes.map(\.id) == [Exemples.enPreparation.id, Exemples.prete.id])
        #expect(groupes.map(\.passages.count) == [2, 1])
        #expect(ResultatsDeReunion.compte(groupes) == "3 passages dans 2 réunions")
        #expect(ResultatsDeReunion.compte([groupes[1]]) == "1 passage dans 1 réunion")
    }

    @Test func unResultatOuvreLeBonEndroit() {
        let c = Contexte.exemple()
        c.ouvrir(Trouvaille(reunion: Exemples.prete.id, partie: .transcription, instant: 211, extrait: ""))
        #expect(c.aiguillage.onglet == .transcription)
        #expect(c.aiguillage.instant == 211)
        c.ouvrir(Trouvaille(reunion: Exemples.prete.id, partie: .notes, extrait: ""))
        #expect(c.aiguillage.onglet == .notes)
        #expect(c.aiguillage.instant == nil)
        // Une ligne du compte rendu porte l'heure de sa preuve, mais c'est elle qu'on ouvre, pas la transcription.
        c.ouvrir(Trouvaille(reunion: Exemples.prete.id, partie: .compteRendu, instant: 211, extrait: ""))
        #expect(c.aiguillage.onglet == .resume)
        #expect(c.aiguillage.instant == nil)
    }

    /// Une tâche ne se lit pas dans le résumé, ni un sujet dans le résumé court.
    @Test func uneTacheEtUnSujetOuvrentLaOuIlsSontEcrits() {
        let c = Contexte.exemple()
        c.ouvrir(Trouvaille(reunion: Exemples.prete.id, partie: .taches, instant: 302, extrait: ""))
        #expect(c.aiguillage.onglet == .taches && c.aiguillage.instant == nil)
        c.ouvrir(Trouvaille(reunion: Exemples.prete.id, partie: .sujets, extrait: ""))
        #expect(c.aiguillage.onglet == .resume && c.aiguillage.detaille)
        c.ouvrir(Trouvaille(reunion: Exemples.prete.id, partie: .compteRendu, extrait: ""))
        #expect(c.aiguillage.onglet == .resume && !c.aiguillage.detaille)
    }

    /// Cmd 1 à 4, ou la même réunion choisie dans la barre de menus : la fenêtre montrait encore les résultats.
    @Test func redemanderLaMemeReunionQuitteLesResultats() async throws {
        let s = Scene(texte: true, versions: [1]), a = s.contexte.aiguillage
        let ecran = EcranInvisible(
            FenetrePrincipale(s.contexte) { _ in Text("La fiche") }, taille: CGSize(width: 1100, height: 720))
        func laFicheSeVoit(_ voulu: Bool) async throws -> Bool {
            for _ in 0..<400 where ecran.textes.contains("La fiche") != voulu { try await Task.sleep(for: .milliseconds(5)) }
            return ecran.textes.contains("La fiche") == voulu
        }
        #expect(try await laFicheSeVoit(true))
        for (mot, geste) in [("budget", { a.montrer(a.onglet) }), ("projet", { a.montrer(s.id) })] as [(String, () -> Void)] {
            a.recherche = mot
            #expect(try await laFicheSeVoit(false))
            geste()
            #expect(try await laFicheSeVoit(true))
        }
    }

    @Test func questionsAbsentesSansModeleOuAvecUneSeuleReunion() {
        let s = Scene()
        #expect(!s.contexte.questionsProposees)
        s.catalogue.ajouter(reunion())
        #expect(s.contexte.questionsProposees)
        s.atelier.questionsPossibles = false
        #expect(!s.contexte.questionsProposees)
    }
}

/// Répond à chaque mot quand le test le décide.
private final class RechercheLente: Recherche {
    private let suites = Mutex<[String: CheckedContinuation<[Trouvaille], any Error>]>([:])

    func chercher(_ texte: String) async throws -> [Trouvaille] {
        try await withCheckedThrowingContinuation { suite in suites.withLock { $0[texte] = suite } }
    }

    func passages(pour question: String, limite: Int) async throws -> [Passage] { [] }

    func recevoir(_ mot: String) async { while suites.withLock({ $0[mot] == nil }) { await Task.yield() } }
    func repondre(_ mot: String, _ resultat: Result<[Trouvaille], any Error>) {
        suites.withLock { $0.removeValue(forKey: mot) }?.resume(with: resultat)
    }
}

@MainActor @Suite struct FouilleTests {
    private let fouille = Fouille()
    private let recherche = RechercheLente()
    private let trouvaille = Trouvaille(reunion: Exemples.prete.id, partie: .notes, extrait: "Relancer Karim")

    private func chercher(_ mot: String) async -> Task<Void, Never> {
        let t = Task { await fouille.chercher(mot, recherche, apres: .zero) }
        await recherche.recevoir(mot)
        return t
    }

    /// Pendant la frappe, l'écran dit toujours de quel mot sont les passages qu'il montre.
    @Test func lesPassagesGardentLeurMot() async {
        let premiere = await chercher("relancer")
        #expect(fouille.trouves == nil)
        recherche.repondre("relancer", .success([trouvaille]))
        await premiere.value
        let seconde = await chercher("relancer sophie")
        #expect(fouille.trouves?.mot == "relancer" && fouille.trouves?.trouvailles == [trouvaille])
        recherche.repondre("relancer sophie", .success([]))
        await seconde.value
        #expect(fouille.trouves?.mot == "relancer sophie" && fouille.trouves?.trouvailles == [])
    }

    @Test func uneFouilleAbandonneeNeChangeRien() async {
        for resultat: Result<[Trouvaille], any Error> in [.success([trouvaille]), .failure(ErreurReunions.dossierIntrouvable)] {
            let t = await chercher("relancer")
            t.cancel()
            recherche.repondre("relancer", resultat)
            await t.value
            #expect(fouille.trouves == nil && !fouille.echec)
        }
    }

    @Test func unEchecSeLeveAvecLaRechercheSuivante() async {
        let premiere = await chercher("relancer")
        recherche.repondre("relancer", .failure(ErreurReunions.dossierIntrouvable))
        await premiere.value
        #expect(fouille.echec)
        let seconde = await chercher("relancer")
        recherche.repondre("relancer", .success([trouvaille]))
        await seconde.value
        #expect(!fouille.echec && fouille.trouves?.trouvailles == [trouvaille])
    }
}
