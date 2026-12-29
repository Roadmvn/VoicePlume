import Doublures
import Foundation
import Noyau
import Testing
@testable import EcransReunions

@Suite struct DatesTests {
    /// Mercredi 11 novembre 2026, 15 h.
    let maintenant = jour + 86_400

    @Test func reunionsRangeesParMoment() {
        let jours: [Double] = [0, -1, -2, -4, -40]
        let liste = jours.map { reunion(debut: maintenant + $0 * 86_400) }
        let groupes = GroupeDeReunions.former(liste, maintenant: maintenant)
        #expect(groupes.map(\.titre) == ["Aujourd'hui", "Hier", "Cette semaine", "Novembre 2026", "Octobre 2026"])
        #expect(groupes.flatMap(\.reunions) == liste)
    }

    /// L'horloge du Mac a reculé : le mois est coupé en deux par « Aujourd'hui », et chaque groupe reste distinct.
    @Test func reunionDateeDuFutur() {
        let groupes = GroupeDeReunions.former([15, 0, -5].map { reunion(debut: maintenant + $0 * 86_400) }, maintenant: maintenant)
        #expect(groupes.map(\.titre) == ["Novembre 2026", "Aujourd'hui", "Novembre 2026"])
        #expect(Set(groupes.map(\.id)).count == 3)
    }

    /// La semaine commence le lundi : dimanche n'en fait plus partie.
    @Test func semaineFrancaise() {
        #expect(Dates.groupe(maintenant - 2 * 86_400, maintenant: maintenant) == "Cette semaine")
        #expect(Dates.groupe(maintenant - 3 * 86_400, maintenant: maintenant) == "Novembre 2026")
    }

    @Test func dureesEtJours() {
        #expect(Dates.duree(59) == "moins d'une minute" && Dates.duree(60) == "1 min")
        #expect(Dates.duree(2880) == "48 min")
        #expect(Dates.duree(3725) == "1 h 02")
        #expect(Dates.duree(31 * 60 + 45) == "32 min")
        #expect(Dates.duree(59 * 60 + 40) == "1 h 00")
        #expect(Dates.entiere(jour + 21 * 86_400) == "Mardi 1er décembre 2026")
        #expect(Dates.reste(20) == "Encore moins d'une minute")
        #expect(Dates.reste(60) == "Encore moins d'une minute")
        #expect(Dates.reste(95) == "Encore 2 minutes environ")
    }
}

@MainActor @Suite struct ListeTests {
    @Test func unEtatParReunion() {
        #expect(Scene(reunion(.interrompue)).ligne?.texte == "Enregistrement interrompu")
        #expect(Scene(reunion(.refusee)).ligne?.texte == "Refus à traiter")
        #expect(Scene(texte: true, versions: [1], voix: true).ligne == .voixANommer)
        #expect(Scene(texte: true, versions: [1]).ligne == .brouillon)
        #expect(Scene(texte: true).ligne == nil)
    }

    @Test func unLibellePourChaqueIntervention() {
        let etats: [EtatDeLigne] = [.interrompue, .ficheEnAttente, .suppression, .refus, .illisible, .preparationArretee, .voixANommer, .nomsAVerifier, .brouillon]
        #expect(Set(etats.map { $0.texte }).count == etats.count)
        let s = Scene(texte: true, son: true)
        s.enCours(.rediger, .arretee(.interne))
        #expect(s.ligne == .preparationArretee)
    }

    /// Relire enlève « Brouillon à relire » tout de suite, remettre en brouillon le ramène.
    @Test func brouillonJusquALaRelecture() {
        let s = Scene(texte: true, versions: [1])
        for relu in [jour, nil] {
            var compteRendu = Exemples.compteRendu
            compteRendu.reluLe = relu
            s.catalogue.corriger(compteRendu, pour: s.id)
            s.catalogue.toutEnregistrer()
            #expect(s.ligne == (relu == nil ? .brouillon : nil))
        }
    }

    /// « Enregistrement en cours » ne s'affiche que si du son s'écrit : ni au démarrage, ni quand un disque plein a tout arrêté.
    @Test func enregistrementAnnonceSeulementSIlALieu() {
        let s = Scene(reunion(.enregistrement))
        let attendus: [(EtatSeance, EtatDeLigne, Captation)] = [
            (.demarrage(s.id), .demarrage, .demarrage), (.enregistre(s.id), .enregistrement, .enCours),
            (.arretPropose(s.id, .clic), .enregistrement, .enCours), (.repos, .ficheEnAttente, .arretee),
            (.enregistre(UUID()), .ficheEnAttente, .arretee),
        ]
        for (etat, ligne, captation) in attendus {
            s.seance.etat = etat
            #expect(s.ligne == ligne)
            #expect(s.contexte.captation(s.id) == captation)
        }
    }

    @Test func numeroDEtapeSansLaSuppressionDuSon() {
        let s = Scene(texte: true, son: true)
        s.enCours(.rediger)
        #expect(s.ligne == .preparation(etape: 3, sur: 3))
        s.atelier.redactionPossible = false
        s.enCours(.separer)
        #expect(s.ligne == .preparation(etape: 2, sur: 2))
    }

    /// Autour d'une table, les voix à nommer viennent du micro. Seul, le propriétaire du Mac a déjà son nom.
    @Test func voixANommerSelonLeControle() {
        func aNommer(_ voix: Int?, vides: [Piste] = [.autres]) -> EtatDeLigne? {
            var r = reunion()
            r.controle = Controle(parole: 100, pistesVides: vides, voix: voix)
            return Scene(r, texte: true, versions: [1], voix: true).ligne
        }
        #expect(aNommer(4) == .voixANommer)
        #expect(aNommer(0) == .brouillon)
        // Ancienne réunion : les voix du micro n'y étaient pas séparées.
        #expect(aNommer(nil) == .brouillon)
        #expect(aNommer(nil, vides: []) == .voixANommer)
    }

    @Test func nomsReportesPuisConfirmes() {
        var r = reunion()
        func libelle() -> String? { Scene(r, texte: true, versions: [1], voix: true).ligne?.texte }
        r.noms = [0: "Moi", 2: "  "]
        #expect(libelle() == "Voix à nommer")
        r.noms[2] = "Camille"
        #expect(libelle() == "Noms à vérifier")
        r.nomsReglesLe = jour
        #expect(libelle() == EtatDeLigne.brouillon.texte)
    }

    @Test func titreVideRefuse() {
        let s = Scene()
        s.contexte.renommer(s.id, "   ")
        #expect(s.catalogue[s.id]?.titre == "Point budget")
        s.contexte.renommer(s.id, " Budget 2027 ")
        #expect(s.catalogue[s.id]?.titre == "Budget 2027")
    }

    @Test func flechesDansLaListe() {
        let c = Contexte.exemple()
        let ids = c.catalogue.reunions.map(\.id)
        #expect(c.voisine(1) == ids.first)
        c.choisir(ids[1])
        #expect(c.voisine(1) == ids[2])
        #expect(c.voisine(-1) == ids[0])
        c.choisir(ids[2])
        #expect(c.voisine(1) == nil)
    }

    @Test func cliquerLaReunionOuverteGardeSonOnglet() {
        let c = Contexte.exemple()
        c.aiguillage.montrer(Exemples.prete.id, .taches)
        c.choisir(Exemples.prete.id)
        #expect(c.aiguillage.onglet == .taches)
        c.choisir(Exemples.enPreparation.id)
        #expect(c.aiguillage.onglet == .resume)
    }
}
