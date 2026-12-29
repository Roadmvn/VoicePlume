import Doublures
import Foundation
import Noyau
import Observation
import Testing

@MainActor @Suite struct InterfaceTests {
    let contexte = Contexte.exemple()

    @Test func lesReunionsSontRangeesParDate() {
        #expect(contexte.catalogue.reunions.map(\.id) == [Exemples.enPreparation.id, Exemples.prete.id, Exemples.interrompue.id])
        contexte.catalogue.ajouter(Reunion(titre: "Plus ancienne", debut: Exemples.jour - 86_400, prises: []))
        #expect(contexte.catalogue.reunions.map(\.titre)[2] == "Plus ancienne")
    }

    @Test func corrigerLaTranscriptionDepasseLeCompteRendu() throws {
        let id = Exemples.prete.id
        var t = try #require(contexte.catalogue.transcription(id))
        t.repliques[1].texte = "Oui, parfaitement."
        contexte.catalogue.corriger(t, pour: id)
        t.repliques[1].texte = "Oui, tout à fait."
        contexte.catalogue.corriger(t, pour: id)
        // Lire force l'écriture en attente : jamais d'ancienne version à l'écran.
        #expect(contexte.catalogue.transcription(id) == t)
        #expect(contexte.catalogue[id]?.revision == 2)
        #expect(try #require(contexte.catalogue.compteRendu(id)).revision < 2)
    }

    /// Choisir un autre regroupement passe par `corriger` : le compte rendu devient dépassé sans champ de plus.
    @Test func changerDeRegroupementDepasseLeCompteRendu() throws {
        let id = Exemples.prete.id
        var t = try #require(contexte.catalogue.transcription(id))
        t.variante = 1
        contexte.catalogue.corriger(t, pour: id)
        contexte.catalogue.toutEnregistrer()
        #expect(try #require(contexte.catalogue.compteRendu(id)).revision < contexte.catalogue[id]!.revision)
    }

    /// `controle.json` part avec les extraits de voix. Son résultat doit déjà être dans la fiche.
    @Test func leControlePasseDansLaFiche() throws {
        var c = RangementEnMemoire.Contenu(Exemples.enPreparation)
        (c.son, c.mots, c.separation, c.controle) = (true, Exemples.mots, Exemples.separation, Exemples.controle)
        let rangement = RangementEnMemoire([c]), catalogue = Catalogue(rangement), id = Exemples.enPreparation.id
        #expect(catalogue[id]?.controle == nil)  // la séparation n'est pas finie
        try rangement.enregistrer(Exemples.transcription, pour: id)
        // Application fermée juste après le passage du moteur : le lancement suivant recopie le contrôle.
        #expect(try rangement.inventaire().reunions[0].controle == nil)
        #expect(Catalogue(rangement)[id]?.controle == Exemples.controle)
        _ = try rangement.modifier(id) { $0.controle = nil }
        catalogue.relire(id)
        #expect(catalogue[id]?.controle == Exemples.controle)
        try rangement.supprimer(.voix, de: id)
        catalogue.relire(id)
        #expect(catalogue[id]?.controle == Exemples.controle && catalogue.presences[id]?.son == true)
        #expect(EtapePreparation.suivante(catalogue[id]!, catalogue.presences[id]!, suppressionAutomatique: true) == .supprimerSon)
    }

    @Test func unCompteRenduSupprimeNEstPasReecrit() throws {
        let id = Exemples.prete.id, catalogue = contexte.catalogue
        var arretes: [UUID] = []
        catalogue.avantSuppression = { arretes.append($0) }
        catalogue.corriger(Exemples.compteRendu, pour: id)
        catalogue.supprimerCompteRendu(id, version: 1)
        catalogue.toutEnregistrer()
        #expect(catalogue.compteRendu(id) == nil && catalogue.transcription(id) != nil && arretes == [id])
        #expect(EtapePreparation.suivante(catalogue[id]!, catalogue.presences[id]!) == nil)
    }

    @Test func uneTranscriptionSupprimeeNEstPasRefaite() throws {
        var c = RangementEnMemoire.Contenu(Exemples.prete)
        (c.son, c.mots, c.transcription, c.comptesRendus) = (true, Exemples.mots, Exemples.transcription, [1: Exemples.compteRendu])
        let catalogue = Catalogue(RangementEnMemoire([c])), id = Exemples.prete.id
        catalogue.supprimerTranscription(id)
        #expect(catalogue.transcription(id) == nil && catalogue.compteRendu(id) == Exemples.compteRendu)
        #expect(EtapePreparation.suivante(catalogue[id]!, catalogue.presences[id]!) == nil)
    }

    @Test func laPurgeEffaceLeSonOublieEtLesTextesPerimes() throws {
        var vieille = RangementEnMemoire.Contenu(Exemples.prete)
        vieille.reunion = Reunion(titre: "Échec", debut: .now - 7 * 86_400 + 1800, statut: .acceptee, prises: [])
        vieille.son = true
        var perimee = RangementEnMemoire.Contenu(Reunion(titre: "Périmée", debut: .now - 400 * 86_400, statut: .acceptee, prises: []))
        perimee.transcription = Exemples.transcription
        let catalogue = Catalogue(RangementEnMemoire([vieille, perimee]))
        var arretes: [UUID] = []
        catalogue.avantSuppression = { arretes.append($0) }
        // Il reste une demi-heure avant la date limite : la purge prend une heure d'avance.
        catalogue.purger(Exemples.conformite)
        #expect(catalogue.reunions.map(\.titre) == ["Échec"] && Set(arretes) == [vieille.reunion.id, perimee.reunion.id])
        #expect(catalogue.presences[vieille.reunion.id]?.son == false && catalogue.reunions[0].sonSupprimeLe != nil)
    }

    @Test func unAccordFaitPartirLeSon() {
        var c = RangementEnMemoire.Contenu(Exemples.prete)
        (c.son, c.transcription) = (true, Exemples.transcription)
        let catalogue = Catalogue(RangementEnMemoire([c])), id = Exemples.prete.id
        #expect(EtapePreparation.suivante(catalogue[id]!, catalogue.presences[id]!) == .rediger)
        catalogue.jeterLeSon(id)
        #expect(EtapePreparation.suivante(catalogue[id]!, catalogue.presences[id]!) == .supprimerSon)
    }

    @Test func unDisquePleinNeFaitRienPerdre() throws {
        var c = RangementEnMemoire.Contenu(Exemples.prete), corrige = Exemples.compteRendu
        c.comptesRendus = [1: Exemples.compteRendu]
        corrige.resume = "Corrigé."
        let rangement = RangementEnMemoire([c])
        let catalogue = Catalogue(rangement), id = Exemples.prete.id
        rangement.simulerDisquePlein(true)
        catalogue.corriger(corrige, pour: id)
        catalogue.noter("À garder", pour: id)
        catalogue.toutEnregistrer()
        #expect(catalogue.probleme == .disquePlein)
        #expect(catalogue.notes[id] == "À garder")
        // Une lecture qui marche ne fait pas disparaître l'alerte.
        catalogue.relire(id)
        _ = catalogue.transcription(id)
        catalogue.recharger()
        #expect(catalogue.probleme == .disquePlein && catalogue.notes[id] == "À garder")

        rangement.simulerDisquePlein(false)
        catalogue.toutEnregistrer()
        #expect(catalogue.probleme == nil)
        #expect(try rangement.notes(id) == "À garder")
        #expect(try rangement.compteRendu(id, version: 1) == corrige)
    }

    @Test func uneReunionSupprimeeDisparait() {
        contexte.catalogue.supprimer(Exemples.interrompue.id)
        #expect(contexte.catalogue[Exemples.interrompue.id] == nil)
        #expect(contexte.catalogue.probleme == nil)
    }

    @Test func uneReunionAbimeeNeBloquePasLesAutres() {
        let rangement = contexte.rangement as! RangementEnMemoire, abimee = Exemples.prete.id
        rangement.abimer(abimee)
        contexte.catalogue.modifier(abimee) { $0.titre = "" }
        #expect(contexte.catalogue.illisibles == [abimee])
        #expect(contexte.catalogue.probleme == nil)
        #expect(contexte.catalogue.reunions.count == 3)
        contexte.catalogue.recharger()
        #expect(contexte.catalogue.illisibles == [abimee] && contexte.catalogue.reunions.count == 2)
    }

    @Test func lesNotesSontLesMemesPartout() async throws {
        let id = Exemples.prete.id
        #expect(contexte.catalogue.notes[id] == "Relancer Karim sur le certificat.")
        contexte.catalogue.noter("Appeler l'imprimeur.", pour: id)
        #expect(contexte.catalogue.notes[id] == "Appeler l'imprimeur.")
        // Rien sur le disque pendant la frappe, tout dès qu'on le demande.
        #expect(try contexte.rangement.notes(id) == "Relancer Karim sur le certificat.")
        contexte.catalogue.toutEnregistrer()
        #expect(try contexte.rangement.notes(id) == "Appeler l'imprimeur.")
    }

    @Test func uneNoteSEcritSeuleApresUneSecondeDeCalme() async throws {
        let id = Exemples.prete.id
        contexte.catalogue.noter("Rappeler Sophie", pour: id)
        for _ in 0..<100 where try contexte.rangement.notes(id) != "Rappeler Sophie" { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try contexte.rangement.notes(id) == "Rappeler Sophie")
    }

    /// Les écrans lisent la séance et l'atelier à travers un protocole : le suivi des changements doit survivre.
    @Test func unChangementSeVoitATraversLeProtocole() async {
        await confirmation { vu in
            withObservationTracking { _ = contexte.seance.etat } onChange: { vu() }
            contexte.seance.demander(suiteDe: nil)
        }
        await confirmation { vu in
            withObservationTracking { _ = contexte.catalogue[Exemples.prete.id]?.titre } onChange: { vu() }
            contexte.catalogue.modifier(Exemples.prete.id) { $0.titre = "Espace client" }
        }
    }

    @Test func leRappelEstLeSeulCheminVersLEnregistrement() {
        contexte.seance.demander(suiteDe: Exemples.interrompue.id)
        #expect(contexte.seance.etat == .rappel(suiteDe: Exemples.interrompue.id))
    }

    /// Le faux enregistreur suit le contrat : sans le son du Mac, rien n'en vient tant que personne ne le demande.
    @Test func leSonDuMacSOuvreSurDemande() async throws {
        let e = FauxEnregistreur(niveaux: Niveaux(moi: 0.6, autres: 0.4, duree: 900, silence: 12))
        let dossier = contexte.rangement.dossier(UUID())
        var flux = try await e.demarrer(dans: dossier, prise: 1, micro: nil, visio: nil, sonDuMac: false).makeAsyncIterator()
        #expect(await flux.next() == .ecoute(.microSeul))
        #expect(e.niveaux.autres == 0 && e.niveaux.moi > 0 && e.niveaux.silence == 12)
        await e.relancer(.autres)
        await e.relancer(.autres)
        _ = await e.arreter()
        var suite: [EvenementCapture] = []
        while let evenement = await flux.next() { suite.append(evenement) }
        #expect(suite.dropFirst(2) == [.ecoute(.toutLeMac), .pisteRetablie(.autres)] && e.niveaux.autres > 0 && e.niveaux.silence == 12)
    }

    @Test func montrerUnPassageOuvreLaFenetre() {
        var ouverte = false
        contexte.aiguillage.ouvrirFenetre = { ouverte = true }
        contexte.aiguillage.montrer(Exemples.prete.id, .transcription, instant: 211)
        #expect(ouverte && contexte.aiguillage.instant == 211 && contexte.aiguillage.onglet == .transcription)
    }

    /// Sans ce compte, redemander la réunion ou l'onglet déjà choisis laisserait les résultats de recherche à l'écran.
    @Test func chaqueDemandeSeCompteMemePourLaMemeReunion() {
        let a = contexte.aiguillage
        a.montrer(Exemples.prete.id, detaille: true)
        #expect(a.detaille && a.appels == 1)
        a.montrer(.resume)
        #expect(a.detaille && a.appels == 2 && a.reunion == Exemples.prete.id)
        a.montrer(Exemples.prete.id)
        #expect(!a.detaille && a.appels == 3)
    }
}
