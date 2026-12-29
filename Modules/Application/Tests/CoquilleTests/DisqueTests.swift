import Doublures
import Foundation
import Noyau
import Testing

@testable import Coquille
@testable import EcransFiche
@testable import EcransSeance

extension ParcoursTests {
    @Test func unDisquePleinNePerdRienEtSeRepare() async throws {
        let disque = try await DisqueDEssai(megaoctets: 80)
        do {
            let banc = try Banc(), dossier = disque.racine.appending(path: "reunions", directoryHint: .isDirectory)
            let a = try banc.ouvrir(dans: dossier), id = try await banc.reunionPrete(a)
            let copie = disque.racine.appending(path: "copie", directoryHint: .isDirectory)
            try FileManager.default.copyItem(at: dossier, to: copie)
            disque.remplir()

            // Une correction refusée reste à l'écran, et quitter prévient.
            var corrige = try #require(a.catalogue.compteRendu(id))
            corrige.resume = "Résumé corrigé sur un disque plein."
            a.catalogue.corriger(corrige, pour: id)
            #expect(a.questionDeSortie == .modifications && a.catalogue.problemes.contains(.disquePlein))
            #expect(a.catalogue.compteRendu(id) == corrige)

            // Aucun enregistrement ne commence sans pouvoir écrire sa fiche.
            a.seance.demander(suiteDe: nil)
            await a.seance.confirmer()
            #expect(a.seance.etat == .rappel(suiteDe: nil) && a.catalogue.reunions.map(\.id) == [id])

            // Une application lancée à ce moment-là se lit quand même, et dit que le disque est plein.
            let autre = try banc.ouvrir(dans: copie)
            #expect(autre.catalogue.compteRendu(id)?.resume == Exemples.compteRendu.resume && autre.catalogue.probleme == .disquePlein)

            try disque.liberer()
            #expect(a.questionDeSortie == nil && a.catalogue.problemes.isEmpty)
            #expect(try a.contexte.rangement.compteRendu(id, version: 1) == corrige)
            await a.arreter()
        } catch { Issue.record(error) }
        try await disque.demonter()
    }

    /// Le disque se remplit pendant l'enregistrement, puis quelqu'un refuse. Rouverte, l'application s'en souvient.
    @Test func unRefusSurUnDisquePleinResteUnRefus() async throws {
        let disque = try await DisqueDEssai(megaoctets: 80)
        do {
            let banc = try Banc(), dossier = disque.racine.appending(path: "reunions", directoryHint: .isDirectory)
            let a = try banc.ouvrir(dans: dossier), id = try await banc.enregistrer(a)
            disque.remplir()
            a.contexte.seance.refuser()
            #expect(await banc.attendre { a.seance.enCours == nil })
            #expect(a.seance.etat == .refus(id))
            await a.arreter()
            try disque.liberer()

            let copie = disque.racine.appending(path: "copie", directoryHint: .isDirectory)
            try FileManager.default.copyItem(at: dossier, to: copie)
            let suivante = try banc.ouvrir(dans: copie)
            #expect(suivante.catalogue[id]?.statut == .refusee && suivante.seance.etat == .refus(id))
            #expect(suivante.contexte.atelier.etats.isEmpty)
            await suivante.arreter()
        } catch { Issue.record(error) }
        try await disque.demonter()
    }

    /// Le passage quitte l'écran tout de suite. Ses mots bruts, que le disque a retenus, partent dès qu'il répond.
    @Test func unPassageSupprimeSurUnDisquePleinPartEnEntier() async throws {
        let disque = try await DisqueDEssai(megaoctets: 80)
        do {
            let banc = try Banc(), dossier = disque.racine.appending(path: "reunions", directoryHint: .isDirectory)
            let a = try banc.ouvrir(dans: dossier), id = try await banc.reunionPrete(a), lecture = try #require(Lecture(a.contexte, reunion: id))
            lecture.charger()
            let passage = try #require(lecture.transcription?.visibles.first { $0.debut == 38 })
            #expect(try a.contexte.rangement.mots(id)?.autres.mots.isEmpty == false)
            disque.remplir()
            Confirmation.passage(passage, lecture).action()
            try disque.liberer()
            a.catalogue.reessayer()
            #expect(a.catalogue.transcription(id)?.repliques.contains(passage) == false && a.catalogue.problemes.isEmpty)
            #expect(try a.contexte.rangement.mots(id)?.autres.mots.isEmpty == true)
            await a.arreter()
        } catch { Issue.record(error) }
        try await disque.demonter()
    }
}
