import AppKit
import BancSeance
import Doublures
import EcranInvisible
@testable import EcransSeance
import Foundation
import Noyau
import SwiftUI
import Synchronization
import Testing

@MainActor @Suite struct PanneauxTests {
    private let ecran = CGRect(x: 0, y: 0, width: 1440, height: 875)

    @Test func lePanneauAccepteLeClavierAuDessusDuPleinEcran() {
        let f = FenetreFlottante()
        #expect(f.canBecomeKey && !f.isVisible && !f.hidesOnDeactivate)
        #expect(f.styleMask.contains(.nonactivatingPanel) && f.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        #expect(f.level > .floating)
    }

    @Test func lePanneauGrandiVersLeBasSansSortirDeLEcran() {
        let reduite = CGRect(x: 1088, y: 763, width: 340, height: 100)
        #expect(FenetreFlottante.cadre(CGSize(width: 340, height: 500), depuis: reduite, dans: ecran)
            == CGRect(x: 1088, y: 363, width: 340, height: 500))
        let enBas = CGRect(x: 20, y: 10, width: 340, height: 100)
        #expect(FenetreFlottante.cadre(CGSize(width: 340, height: 500), depuis: enBas, dans: ecran).minY == 0)
        let ecranRetire = CGRect(x: 3000, y: 2000, width: 340, height: 100)
        #expect(ecran.contains(FenetreFlottante.cadre(CGSize(width: 340, height: 100), depuis: ecranRetire, dans: ecran)))
    }

    /// Le rappel avec son message, puis la petite fenêtre avec ses notes.
    @Test(arguments: [false, true]) func unPanneauPlusHautQueLEcranSeReduit(pendant: Bool) async throws {
        let banc = Banc()
        if pendant { await banc.enregistrer() } else { banc.seance.demander(suiteDe: nil) }
        banc.seance.depliee = true
        let panneau = try #require(Panneau(banc.seance))
        func taille(_ hauteur: Double) -> CGSize {
            NSHostingView(rootView: VueDePanneau(banc.contexte, banc.seance, panneau, hauteurMaximale: hauteur)).fittingSize
        }
        let naturelle = taille(.infinity)
        #expect(naturelle.height > 500 && taille(naturelle.height) == naturelle)
        #expect(taille(400) == CGSize(width: naturelle.width, height: 400))
    }

    /// VoiceOver entendait « Enregistrement arrêté » pour tout, même après une suppression qui a échoué.
    @Test func chaqueSuiteSAnnonceAvecSesMots() {
        let id = UUID(), seul = SeanceLocale.Suite.arretDeSecours(id, .silence, heure: .now)
        let suites: [SeanceLocale.Suite] = [
            .enPreparation(id), seul, .coupee(id), .tropCourte(id), .sansParole(id), .supprimee, .suppressionRefusee(id),
        ]
        let panneaux = suites.map(Panneau.suite) + [.refus(id)] + [.clic, .visioTerminee, .silence, .autreVisio, .visioReprise].map(Panneau.fin)
            + [.proposition(apres: nil), .proposition(apres: seul)]
        let annonces = panneaux.map(\.annonce)
        #expect(annonces.allSatisfy { $0 != nil } && Set(annonces).count == annonces.count)
        // Trois arrêts involontaires qui ne demandent rien disent la même chose : la carte porte le détail.
        for suite in [SeanceLocale.Suite.disquePlein(id), .nonRangee] {
            #expect(Panneau.suite(suite).annonce == Panneau.suite(seul).annonce)
        }
        for suite in [SeanceLocale.Suite.coupee(id), .tropCourte(id)] { #expect(Panneau.suite(suite).annonce?.hasSuffix("?") == true) }
    }

    /// L'arrêt seul, puis la proposition qui le recouvre : chacun est dit une fois, quand il s'affiche.
    @Test func chaquePanneauVenuSeulEstAnnonce() async throws {
        let banc = Banc(reglages: Banc.quiPropose)
        var dites: [String] = []
        let panneaux = PanneauxDeSeance(banc.contexte, etroit: Temoin(), centre: Temoin()) { dites.append($0) }
        await banc.enregistrerADistance()
        #expect(await banc.attendre { dites.last == "Enregistrement en cours" })
        dites = [dites.last!]
        banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
        #expect(await banc.attendre { dites.last == Panneau.fin(.autreVisio).annonce })
        await banc.passer(secondes: 60)
        let suite = try #require(banc.seance.suite)
        #expect(await banc.attendre { dites.last == Panneau.proposition(apres: suite).annonce })
        #expect(dites.last?.hasPrefix("Votre enregistrement précédent s'est arrêté.") == true)
        banc.seance.renoncer()
        #expect(await banc.attendre { dites.last == Panneau.suite(suite).annonce } && dites.count == 4)
        withExtendedLifetime(panneaux) {}
    }

    /// Un clic sur « Enregistrer » efface la carte de l'arrêt : la proposition doit l'avoir dit avant.
    @Test(arguments: [3734.0, 40]) func laPropositionDitLArretQuElleCache(duree: Double) async throws {
        let banc = Banc(reglages: Banc.quiPropose)
        await banc.enregistrerADistance()
        banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
        #expect(await banc.attendre { Panneau(banc.seance) == .fin(.autreVisio) })
        banc.enregistreur.regler(Niveaux(duree: duree))
        await banc.passer(secondes: 60)
        let ecran = EcranInvisible(VueDePanneau(banc.contexte, banc.seance, try #require(Panneau(banc.seance))))
        #expect(ecran.textes.contains("Une réunion à distance a commencé") && ecran.noms(.button).contains("Enregistrer cette réunion…"))
        #expect(ecran.textes.contains { $0.contains(duree > 60 ? "précédent s'est arrêté" : "précédent est trop court") })
    }

    /// La même réunion peut reprendre après une coupure : rien ne dit « une autre », et chaque bouton dit ce qu'il fait.
    @Test func laVisioRepriseDemandeSiCEstLaMeme() async throws {
        let banc = Banc()
        await banc.enregistrerADistance()
        await banc.finirLaVisio()
        await banc.passer(secondes: 17)
        await banc.commencerUneVisio()
        #expect(await banc.attendre { Panneau(banc.seance) == .fin(.visioReprise) })
        let ecran = EcranInvisible(VueDePanneau(banc.contexte, banc.seance, .fin(.visioReprise)))
        #expect(ecran.textes == [
            "La réunion à distance a repris",
            "Est-ce la même réunion ? Sans réponse, la suite est gardée aussi. "
                + "Si c'est une autre, arrêtez : seule la première sera gardée.",
        ])
        #expect(ecran.noms(.button) == ["C'est la même réunion, continuer", "C'est une autre réunion, arrêter"])
    }

    /// Un seul clic efface tout : la carte doit le dire quand des notes ont été prises.
    @Test func laCarteTropCourtePrevientPourLesNotes() async throws {
        func ecran(notes: String) async throws -> EcranInvisible {
            let banc = Banc(), id = try #require(await banc.enregistrer())
            banc.catalogue.noter(notes, pour: id)
            banc.enregistreur.regler(Niveaux(duree: 40))
            await banc.seance.arreterEtRediger()
            return EcranInvisible(VueDePanneau(banc.contexte, banc.seance, try #require(Panneau(banc.seance))))
        }
        let sans = try await ecran(notes: " \n"), avec = try await ecran(notes: "Rappeler Karim avant vendredi.")
        #expect(sans.noms(.button).contains("Supprimer cet enregistrement") && !sans.textes.contains { $0.contains("notes") })
        #expect(avec.noms(.button).contains("Supprimer l'enregistrement et mes notes"))
        #expect(avec.textes.contains { $0.contains("supprime aussi vos notes privées") })
    }

    /// La phrase dit ce que fait le code.
    @Test func laQuestionDeFinDitQuandElleArrete() async throws {
        let banc = Banc()
        await banc.enregistrerADistance()
        banc.seance.demanderArret()
        let clic = ["La réunion est finie ?", "L'enregistrement continue. Sans réponse pendant 10 minutes, il s'arrête."]
        #expect(try ecran(banc).textes == clic)
        banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
        #expect(await banc.attendre { Panneau(banc.seance) == .fin(.autreVisio) })
        // La question demande déjà de prévenir ses participants : l'alerte ne le redit pas.
        #expect(try ecran(banc).textes == [
            "Une autre réunion à distance a commencé",
            "Elle s'enregistre aussi. Avez-vous prévenu tout le monde ? Sans réponse dans la minute, l'enregistrement s'arrête. "
                + "Sans votre accord, elle n'est pas gardée.",
        ])
        await banc.finirLaVisio()
        #expect(try ecran(banc).textes == clic)
    }

    // MARK: Une alerte sous une question

    /// La table continue après la fin de l'appel, et la question reste des heures à l'écran. Ce qui arrête ou vide l'enregistrement s'y
    /// lit, et VoiceOver le dit une fois.
    @Test(arguments: [
        (EvenementCapture.microAbsent, "Plus aucun micro : les voix autour de vous ne sont plus enregistrées. Branchez un micro."),
        (.disquePresquePlein(minutes: 10), "Disque presque plein. L'enregistrement s'arrêtera dans environ 10 minutes."),
    ])
    func uneAlerteSeVoitSousLaQuestion(evenement: EvenementCapture, phrase: String) async throws {
        let banc = Banc(), question = ["La réunion à distance semble terminée", "L'enregistrement continue tant que quelqu'un parle."]
        var dites: [String] = []
        let panneaux = PanneauxDeSeance(banc.contexte, etroit: Temoin(), centre: Temoin()) { dites.append($0) }
        await banc.enregistrerADistance()
        banc.disque.octets = 50_000_000
        await banc.finirLaVisio()
        let vue = try ecran(banc), boutons = vue.noms(.button)
        #expect(vue.textes == question && boutons.count == 2)
        #expect(await banc.attendre { dites.last == Panneau.fin(.visioTerminee).annonce })
        banc.enregistreur.signaler(evenement)
        #expect(await banc.attendre { vue.textes == question + [phrase] } && vue.noms(.button) == boutons)
        #expect(await banc.attendre { dites.last == phrase })
        await banc.passer(secondes: 2)
        try await Task.sleep(for: .milliseconds(20))
        #expect(dites.count { $0 == phrase } == 1)
        withExtendedLifetime(panneaux) {}
    }

    /// Le micro change au moment où l'appel finit : une ligne de huit secondes déplacerait les boutons sous la souris.
    @Test func unMessagePassagerNeDeplacePasLesBoutonsDUneQuestion() async throws {
        let banc = Banc()
        await banc.enregistrerADistance()
        await banc.finirLaVisio()
        banc.enregistreur.signaler(.micro(Micro(id: "casque", nom: "Casque")))
        #expect(await banc.attendre { banc.seance.signaux.micro?.id == "casque" })
        #expect(banc.seance.alerte == nil && banc.seance.etat != .repos)
        banc.seance.continuer()
        #expect(banc.seance.alerte == .information("L'enregistrement continue avec «\u{A0}Casque\u{A0}»."))
    }

    /// La question d'« Arrêter » revient seule quand l'autre réunion s'en va : elle ne prend pas la frappe destinée à l'appel, et VoiceOver
    /// la dit. Après le clic lui-même, il n'y a rien à apprendre à la personne.
    @Test(.enabled(if: NSScreen.main != nil)) func laQuestionDuClicQuiRevientLaisseLeClavierEtSAnnonce() async throws {
        let banc = Banc(), etroit = Temoin(), question = "La réunion est finie ? L'enregistrement continue."
        var dites: [String] = []
        let panneaux = PanneauxDeSeance(banc.contexte, etroit: etroit, centre: Temoin()) { dites.append($0) }
        await banc.enregistrerADistance()
        banc.seance.demanderArret()
        #expect(await banc.attendre { etroit.prendLeClavier } && !dites.contains(question))
        banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
        #expect(await banc.attendre { !etroit.prendLeClavier })
        await banc.finirLaVisio()
        #expect(Panneau(banc.seance) == .fin(.clic))
        #expect(await banc.attendre { dites.last == question } && !etroit.prendLeClavier)
        withExtendedLifetime(panneaux) {}
    }

    /// Tout en bas de l'écran, la question grandit vers le haut : ses boutons restent à portée.
    @Test(.enabled(if: NSScreen.main != nil)) func laQuestionQuiGranditResteDansLEcran() async throws {
        let ecran = try #require(NSScreen.main?.visibleFrame), banc = Banc(), etroit = Temoin()
        var dite = ""
        let panneaux = PanneauxDeSeance(banc.contexte, etroit: etroit, centre: Temoin()) { dite = $0 }
        await banc.enregistrerADistance()
        await banc.finirLaVisio()
        #expect(await banc.attendre { dite == Panneau.fin(.visioTerminee).annonce })
        etroit.setFrameOrigin(CGPoint(x: ecran.minX + 100, y: ecran.minY))
        let avant = etroit.frame
        banc.enregistreur.signaler(.microAbsent)
        #expect(await banc.attendre {
            etroit.contentView?.layoutSubtreeIfNeeded()
            return etroit.frame.height > avant.height + 30
        })
        #expect(ecran.contains(etroit.frame) && etroit.frame.minY == ecran.minY && etroit.frame.maxX == avant.maxX)
        withExtendedLifetime(panneaux) {}
    }

    /// L'application dit ce qu'elle sait, avec la durée réelle, qui avance sous les yeux de la personne.
    @Test func laQuestionDuSilenceDitDepuisQuand() async throws {
        let banc = Banc(), suite = "L'enregistrement continue. Il s'arrêtera au bout de 30 minutes sans parole."
        await banc.enregistrer()
        banc.enregistreur.regler(Niveaux(duree: 5000, silence: 300))
        await banc.passer(secondes: 1)
        let ecran = try ecran(banc)
        #expect(ecran.textes == ["L'application n'entend plus personne", "Depuis 5 minutes. \(suite)"])
        #expect(ecran.noms(.button) == ["Arrêter et rédiger le compte rendu", "Continuer l'enregistrement"])
        banc.enregistreur.regler(Niveaux(duree: 5450, silence: 750))
        await banc.passer(secondes: 1)
        #expect(await banc.attendre { ecran.textes.last == "Depuis 12 minutes. \(suite)" })
    }

    /// La personne revient devant le Mac : la carte dit quand et pourquoi, pour chaque arrêt que personne n'a demandé.
    @Test(arguments: [
        (ArretSeul.silence, "Personne n'avait parlé depuis 30 minutes."), (.microEnPanne, "Le micro ne recevait plus aucun son."),
        (.visioTerminee, "La réunion à distance était finie et plus personne ne parlait."),
        (.autreVisio, "Une autre réunion à distance avait commencé. Elle n'est pas gardée."),
        (.clic, "Vous aviez cliqué sur Arrêter."), (.dureeMaximale, "Un enregistrement dure 8 heures au plus."),
    ])
    func laCarteDitQuandEtPourquoi(cause: ArretSeul, raison: String) async throws {
        let banc = Banc()
        _ = [.visioTerminee, .autreVisio].contains(cause) ? await banc.enregistrerADistance() : await banc.enregistrer()
        var niveaux = Niveaux(duree: 4200)
        switch cause {
        case .silence: niveaux.silence = 1800
        case .microEnPanne:
            banc.enregistreur.signaler(.pisteMuette(.moi, silence: 10))
            #expect(await banc.attendre { banc.seance.alerte == .microMuet })
            niveaux.silence = 1800
        case .visioTerminee:
            await banc.finirLaVisio()
            niveaux.silence = 600
        case .autreVisio:
            banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
            #expect(await banc.attendre { Panneau(banc.seance) == .fin(.autreVisio) })
        case .clic: banc.seance.demanderArret()
        case .dureeMaximale: niveaux.duree = 28_800
        }
        banc.enregistreur.regler(niveaux)
        await banc.passer(secondes: 600)
        guard case .arretDeSecours(_, cause, let heure)? = banc.seance.suite else {
            Issue.record("Suite : \(String(describing: banc.seance.suite))")
            return
        }
        let carte = try ecran(banc)
        #expect(carte.textes == [
            "L'enregistrement s'est arrêté", "Arrêté à \(Horaire.heure(heure)). \(raison) \(banc.contexte.preparationEnMots)",
        ])
        #expect(carte.noms(.button) == ["Voir l'avancement", "Fermer"])
    }

    /// Une minute avant minuit, c'était hier, même si vingt minutes seulement ont passé.
    @Test func lHeureDitLeJourQuandIlAChange() throws {
        let minuit = Calendar.current.startOfDay(for: .now)
        let hier = try #require(Calendar.current.date(byAdding: .day, value: -1, to: minuit))
        #expect(Horaire.quand(minuit) == "à 00:00" && Horaire.quand(minuit - 60) == "hier à 23:59" && Horaire.quand(hier) == "hier à 00:00")
        #expect(Horaire.quand(hier - 60) == "le \(Horaire.jourEtMois(hier - 60)) à 23:59")
    }

    /// Le micro est débranché et personne n'est entendu : l'alerte et ses boutons restent, à la place de la question.
    @Test func lAlerteDuMicroResteALEcran() async throws {
        let banc = Banc()
        await banc.enregistrer()
        banc.enregistreur.signaler(.pisteMuette(.moi, silence: 10))
        #expect(await banc.attendre { banc.seance.alerte == .microMuet })
        banc.enregistreur.regler(Niveaux(duree: 5000, silence: 900))
        await banc.passer(secondes: 60)
        #expect(try ecran(banc).textes.contains("Le micro ne reçoit aucun son."))
        #expect(try ecran(banc).noms(.button).contains("Changer de micro"))
    }

    /// Le Mac fermé, la réunion est sans doute finie : rédiger d'abord. Une panne, elle, demande de reprendre d'abord.
    @Test func laCarteDuReveilDitQuandLeMacSEstEndormi() async throws {
        let banc = Banc()
        await banc.enregistrer()
        banc.enregistreur.regler(Niveaux(duree: 45 * 60 + 20))
        await banc.passer(secondes: 1)
        let debut = Calendar.current.startOfDay(for: .now) - 6 * 3600
        banc.enregistreur.signaler(.veille(debut: debut, fin: .now))
        #expect(await banc.attendre { banc.seance.suite != nil })
        let reveil = try ecran(banc)
        #expect(reveil.textes == [
            "L'enregistrement s'est arrêté",
            "Le Mac s'est mis en veille hier à \(Horaire.heure(debut)). Les 45 premières minutes sont gardées.",
        ])
        #expect(reveil.noms(.button) == ["Rédiger le compte rendu", "Reprendre l'enregistrement…"])
        let panne = Banc()
        await panne.enregistrer()
        panne.enregistreur.signaler(.arretForce(.ecritureImpossible))
        #expect(await panne.attendre { panne.seance.suite != nil })
        #expect(try ecran(panne).noms(.button) == ["Reprendre l'enregistrement…", "Rédiger le compte rendu"])
        #expect(try !ecran(panne).textes.contains { $0.contains("veille") })
    }

    /// Sur un disque plein, le bouton ne dit pas « C'est noté ».
    @Test func rienNEstConfirmeQuandRienNEstNote() async throws {
        let banc = Banc()
        await banc.enregistrer()
        banc.seance.depliee = true
        let ecran = EcranInvisible(VueDePanneau(banc.contexte, banc.seance, try #require(Panneau(banc.seance))))
        banc.rangement.simulerDisquePlein(true)
        try ecran.cliquer(SeanceLocale.texteDArrivee)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!ecran.noms(.button).contains("C'est noté"))
        #expect(ecran.textes.contains { $0.contains("le disque est plein") })
        banc.rangement.simulerDisquePlein(false)
        try ecran.cliquer(SeanceLocale.texteDArrivee)
        try await Task.sleep(for: .milliseconds(50))
        #expect(ecran.noms(.button).contains("C'est noté"))
    }

    // MARK: D'un panneau à l'autre

    /// Une fenêtre qui se croit montrée.
    private final class Temoin: FenetreFlottante {
        private(set) var prendLeClavier = false
        // L'écran principal peut changer entre le début du test et la présentation de chaque panneau.
        private(set) var ecranALOuverture: CGRect?
        private var montree = false, nom = ""

        override var isVisible: Bool { montree }
        override var frameAutosaveName: NSWindow.FrameAutosaveName { nom }
        override func setFrameUsingName(_ name: NSWindow.FrameAutosaveName) -> Bool { false }
        override func setFrameAutosaveName(_ name: NSWindow.FrameAutosaveName) -> Bool {
            nom = name
            return true
        }
        private func montrer(avecClavier: Bool) {
            ecranALOuverture = NSScreen.main?.visibleFrame
            (montree, prendLeClavier) = (true, avecClavier)
        }
        override func orderFrontRegardless() { montrer(avecClavier: false) }
        override func makeKeyAndOrderFront(_ sender: Any?) { montrer(avecClavier: true) }
        override func orderOut(_ sender: Any?) { montree = false }
    }

    @Test(.enabled(if: NSScreen.main != nil)) func chaqueEtapeAmeneSonPanneau() async throws {
        let banc = Banc(reglages: Banc.quiPropose)
        let etroit = Temoin(), centre = Temoin()
        let panneaux = PanneauxDeSeance(banc.contexte, etroit: etroit, centre: centre) { _ in }
        #expect(!etroit.isVisible && !centre.isVisible)

        // La personne écrit peut-être dans sa visio : une proposition ne prend pas le clavier.
        banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
        #expect(await banc.attendre { etroit.isVisible } && !etroit.prendLeClavier)
        let premier = try #require(etroit.ecranALOuverture)
        #expect(CGPoint(x: etroit.frame.maxX, y: etroit.frame.maxY) == CGPoint(x: premier.maxX - 12, y: premier.maxY - 12))

        banc.seance.demander(suiteDe: nil)
        #expect(await banc.attendre { centre.isVisible } && centre.prendLeClavier && !etroit.isVisible)
        let second = try #require(centre.ecranALOuverture)
        #expect(second.contains(centre.frame) && abs(centre.frame.midX - second.midX) <= 1)

        await banc.enregistrer()
        #expect(await banc.attendre { etroit.isVisible } && !etroit.prendLeClavier && !centre.isVisible)
        banc.seance.demanderArret()
        #expect(await banc.attendre { etroit.prendLeClavier })
        await banc.seance.arreterEtRediger()
        #expect(await banc.attendre { !etroit.prendLeClavier } && etroit.isVisible)
        await banc.passer(secondes: 5)
        #expect(await banc.attendre { !etroit.isVisible } && !centre.isVisible)
        withExtendedLifetime(panneaux) {}
    }

    /// Déplacée, ouverte en grand, réduite, puis fermée jusqu'à la réunion suivante.
    @Test(.enabled(if: NSScreen.main != nil)) func laPetiteFenetreResteOuLaPersonneLaMise() async throws {
        let ecran = try #require(NSScreen.main?.visibleFrame), banc = Banc(), etroit = Temoin(), centre = Temoin()
        let panneaux = PanneauxDeSeance(banc.contexte, etroit: etroit, centre: centre) { _ in }
        await banc.enregistrer()
        #expect(await banc.attendre { etroit.isVisible })
        let taille = etroit.frame.size, coin = CGPoint(x: ecran.minX + 400, y: ecran.maxY - 30)
        etroit.setFrameOrigin(CGPoint(x: coin.x - taille.width, y: coin.y - taille.height))
        func hauteur(_ condition: (CGFloat) -> Bool) async -> Bool {
            await banc.attendre {
                etroit.contentView?.layoutSubtreeIfNeeded()
                return condition(etroit.frame.height)
            } && CGPoint(x: etroit.frame.maxX, y: etroit.frame.maxY) == coin
        }
        banc.seance.depliee = true
        #expect(await hauteur { $0 > taille.height + 300 })
        banc.seance.depliee = false
        #expect(await hauteur { $0 == taille.height })
        await banc.seance.arreterEtRediger()
        banc.seance.fermerLaSuite()
        #expect(await banc.attendre { !etroit.isVisible })
        await banc.enregistrer()
        #expect(await banc.attendre { etroit.isVisible })
        #expect(await hauteur { $0 == taille.height })
        withExtendedLifetime(panneaux) {}
    }

    // MARK: Ce que dit chaque panneau

    private func ecran(_ banc: Banc) throws -> EcranInvisible {
        EcranInvisible(VueDePanneau(banc.contexte, banc.seance, try #require(Panneau(banc.seance))))
    }

    @Test func champDesParticipantsDuRappel() throws {
        let banc = Banc(reglages: Banc.microSeul)
        banc.seance.demander(suiteDe: nil)
        let principal = "Tout le monde est prévenu, enregistrer"
        let rappel = try ecran(banc)
        #expect(rappel.noms(.textField).contains("Nombre de participants, vous compris, facultatif"))
        #expect(rappel.textes.contains("Nombre de participants"))
        #expect(rappel.textes.contains("Facultatif. Comptez-vous aussi. Vous pourrez nommer les voix après la réunion."))
        #expect(rappel.noms(.button).contains(principal))
        try rappel.taper("0", dans: "")
        #expect(banc.seance.nombreInvalide)
        let refus = try ecran(banc)
        #expect(!refus.noms(.button).contains(principal))
        #expect(refus.textes.contains("Indiquez un nombre entier positif ou laissez le champ vide."))
        banc.seance.nombreSaisi = "2"
        #expect(try ecran(banc).noms(.button).contains(principal))
        #expect(banc.enregistreur.demarrages.isEmpty)
    }

    /// Le chemin de tous les jours, sans rien avoir autorisé d'autre que le micro : un clic dans le rappel, et la petite fenêtre.
    @Test func unSeulClicEntreLeRappelEtLaPetiteFenetre() async throws {
        let banc = Banc(reglages: Banc.microSeul)
        banc.seance.demander(suiteDe: nil)
        let rappel = try ecran(banc)
        #expect(rappel.noms(.button).contains("Autoriser le son du Mac"))
        #expect(rappel.textes.contains("Micro seul"))
        #expect(rappel.noms(.button).contains("Annuler") && rappel.noms(.button).contains("Message à lire ou à envoyer"))
        try rappel.cliquer("Tout le monde est prévenu, enregistrer")
        #expect(await banc.attendre { banc.enregistreur.demarrages.count == 1 })
        for e in [EvenementCapture.ecoute(.microSeul), .micro(banc.enregistreur.micros()[0]), .demarre] { banc.enregistreur.signaler(e) }
        #expect(await banc.attendre { if case .petiteFenetre = Panneau(banc.seance) { true } else { false } })
        #expect(try ecran(banc).textes.contains("Seul le micro est enregistré."))
    }

    @Test func leMessageSOuvreDUnClic() async throws {
        let banc = Banc()
        banc.seance.demander(suiteDe: nil)
        let rappel = try ecran(banc), message = TextesConformite.messageAuxParticipants(Exemples.conformite)
        #expect(!rappel.textes.contains(message) && !rappel.noms(.button).contains("Copier ce message"))
        try rappel.cliquer("Message à lire ou à envoyer")
        #expect(await banc.attendre { rappel.textes.contains(message) } && rappel.noms(.button).contains("Copier ce message"))
    }

    /// Une seule ligne sous le micro, selon ce qui se passe sur le Mac.
    @Test func leRappelSuitLaVisio() async throws {
        let table = "Autour d'une table, posez le Mac au milieu et laissez-le ouvert."
        let distance = "Un casque limite les répétitions dans le texte."
        let banc = Banc()
        banc.seance.demander(suiteDe: nil)
        #expect(try ecran(banc).textes.contains(table))
        await banc.commencerUneVisio()
        let textes = try ecran(banc).textes
        #expect(textes.contains(distance) && !textes.contains(table))
        let avertissement = "Tous les sons du Mac seront inclus, même les notifications."
        #expect(textes.filter { $0 == avertissement }.count == 1)
        banc.seance.depliee = true
        #expect(try ecran(banc).textes.contains(avertissement))
        banc.seance.inclureSonDuMac = false
        #expect(try !ecran(banc).textes.contains(avertissement))
    }

    /// Le son du Mac manque pendant une visio : l'autoriser se fait dans le même panneau, et enregistrer sans lui reste possible.
    @Test func leSonDuMacSAutoriseDepuisLeRappel() async throws {
        let banc = Banc(reglages: Banc.microSeul)
        await banc.commencerUneVisio()
        banc.seance.demander(suiteDe: nil)
        let rappel = try ecran(banc), principal = "Tout le monde est prévenu, enregistrer"
        #expect(rappel.textes.contains { $0.contains("Les voix à distance risquent de manquer") })
        #expect(rappel.noms(.button).contains("Enregistrer le micro seul") && !rappel.noms(.button).contains(principal))
        try rappel.cliquer("Autoriser le son du Mac")
        // L'essai part tout seul : la personne vient de le demander.
        #expect(await banc.attendre { rappel.textes.contains("Le son du Mac est bien reçu.") } && banc.catalogue.sonDuMacRecu)
        #expect(!rappel.textes.contains { $0.contains("dernière étape") })
        try rappel.cliquer("Continuer")
        #expect(await banc.attendre { rappel.noms(.button).contains(principal) })
        #expect(!rappel.textes.contains { $0.contains("Les voix à distance risquent de manquer") })
        #expect(rappel.textes.contains("Micro et son du Mac"))
    }

    @Test func unAncienEssaiNeProuvePasLeSonDeLaPrise() async throws {
        let banc = Banc()
        banc.enregistreur.regler(Niveaux(moi: 0.6, autres: 0, duree: 2))
        await banc.enregistrer()
        await banc.seance.battre()
        let silence = try ecran(banc).textes
        #expect(silence.contains { $0.contains("Aucun son du Mac reçu pour l’instant") })
        #expect(!silence.contains("Le micro et le son du Mac sont enregistrés."))
        banc.enregistreur.regler(Niveaux(moi: 0.4, autres: 0.5, duree: 3))
        await banc.seance.battre()
        #expect(try ecran(banc).textes.contains("Le micro et le son du Mac sont enregistrés."))
        banc.enregistreur.signaler(.ecoute(.microSeul))
        #expect(await banc.attendre { !banc.seance.macEnregistre })
        banc.enregistreur.regler(Niveaux(moi: 0.6, autres: 0, duree: 4))
        banc.enregistreur.signaler(.ecoute(.toutLeMac))
        #expect(await banc.attendre { banc.seance.signaux.macOuvert })
        #expect(try ecran(banc).textes.contains { $0.contains("Aucun son du Mac reçu pour l’instant") })
    }

    @Test func laPetiteFenetreDitCeQuiEstEnregistre() async throws {
        let banc = Banc(reglages: Banc.microSeul)
        await banc.enregistrer()
        #expect(try ecran(banc).textes.contains("Seul le micro est enregistré."))
        #expect(try !ecran(banc).tout.contains { $0.hasPrefix("Son du Mac") })
        await banc.seance.arreterEtRediger()

        banc.catalogue.noterLEssai(recu: true)
        await banc.enregistrer()
        await banc.seance.battre()
        #expect(try ecran(banc).textes.contains("Le micro et le son du Mac sont enregistrés."))
        #expect(try ecran(banc).tout.contains("Son du Mac : son reçu") && ecran(banc).tout.contains("Micro : son reçu"))
        banc.enregistreur.signaler(.autreSon(application: "Musique"))
        #expect(await banc.attendre { banc.seance.signaux.autreSon != nil })
        #expect(try ecran(banc).textes.contains("Le micro et le son du Mac sont enregistrés, dont «\u{A0}Musique\u{A0}»."))
    }

    /// L'alerte dit que le micro manque : la ligne au-dessus ne doit pas dire le contraire, ni la répéter.
    @Test(arguments: [true, false]) func sansMicroLaPetiteFenetreNeDitPasQuIlEstEnregistre(mac: Bool) async throws {
        let banc = Banc(reglages: mac ? Banc.miseEnPlaceFinie : Banc.microSeul)
        await banc.enregistrer()
        await banc.seance.battre()
        banc.enregistreur.signaler(.microAbsent)
        #expect(await banc.attendre { banc.seance.alerte == .microAbsent })
        let textes = try ecran(banc).textes
        #expect(!textes.contains("Seul le micro est enregistré.") && !textes.contains("Le micro et le son du Mac sont enregistrés."))
        #expect(textes.contains("Seul le son du Mac est enregistré.") == mac)
    }

    /// L'alerte dit qu'une piste n'apporte rien : la ligne au-dessus s'efface, même si une alerte plus grave prend la place.
    @Test(arguments: [Piste.moi, .autres], [true, false]) func unePisteMuetteEffaceLaLigneDesSources(piste: Piste, disque: Bool) async throws {
        let banc = Banc()
        await banc.enregistrer()
        banc.enregistreur.signaler(.pisteMuette(piste, silence: 60))
        if disque { banc.enregistreur.signaler(.disquePresquePlein(minutes: 10)) }
        #expect(await banc.attendre { banc.seance.signaux.pisteMuette && banc.seance.signaux.disquePresquePlein == disque })
        #expect(try !ecran(banc).textes.contains { $0.hasSuffix("enregistré.") || $0.hasSuffix("enregistrés.") })
        banc.enregistreur.signaler(.pisteRetablie(piste))
        #expect(await banc.attendre { !banc.seance.signaux.pisteMuette })
        // Un retour d’écoute ne prouve pas qu’un signal a été reçu.
        if piste == .autres {
            #expect(try !ecran(banc).textes.contains("Le micro et le son du Mac sont enregistrés."))
        }
        await banc.seance.battre()
        #expect(try ecran(banc).textes.contains("Le micro et le son du Mac sont enregistrés."))
    }

    /// Chaque barre suit sa piste : sinon un micro coupé passerait inaperçu dès que le Mac joue du son.
    @Test(arguments: [true, false]) func chaqueBarreSuitSaPiste(micro: Bool) async throws {
        let banc = Banc()
        await banc.enregistrer()
        banc.enregistreur.regler(Niveaux(moi: micro ? 0.6 : 0, autres: micro ? 0 : 0.4, duree: 60))
        let tout = try ecran(banc).tout
        #expect(tout.contains(micro ? "Micro : son reçu" : "Micro : aucun son"))
        #expect(tout.contains(micro ? "Son du Mac : aucun son" : "Son du Mac : son reçu"))
    }

    /// Sans micro, un casque n'est pas un bon conseil : il n'entend que celui qui le porte.
    @Test func sansMicroLeConseilEstDeBrancherUnMicro() async throws {
        let banc = Banc(autorisations: FaussesAutorisations(micro: .absent))
        banc.seance.demander(suiteDe: nil)
        #expect(try ecran(banc).textes.contains("Aucun micro trouvé. Branchez un micro."))
    }

    /// Une fois l'autre réunion passée, celle de la table redevient une réunion comme les autres.
    @Test func apresUneVisioDePassageRienNeParlePlusDeDistance() async throws {
        let banc = Banc()
        await banc.enregistrer()
        await banc.commencerUneVisio()
        await banc.passer(secondes: 30)
        await banc.finirLaVisio()
        banc.seance.depliee = true
        #expect(try !ecran(banc).tout.contains { $0.contains("à distance") })
        banc.seance.demanderArret()
        #expect(Panneau(banc.seance) == .fin(.clic))
        #expect(try !ecran(banc).tout.contains { $0.contains("à distance") })
    }

    /// Sans visio, il n'y a pas de micro à couper.
    @Test func laPhraseSurLeMicroCoupeAttendUneVisio() async throws {
        let banc = Banc()
        await banc.enregistrer()
        banc.seance.depliee = true
        #expect(try !ecran(banc).textes.contains { $0.contains("même si vous coupez votre micro") })
        await banc.commencerUneVisio()
        #expect(try ecran(banc).textes.contains { $0.contains("même si vous coupez votre micro") })
    }

    // MARK: Ce que seule la vue décide

    /// Dessine sans jamais montrer de fenêtre.
    private func fenetreCachee(_ hote: NSView) -> NSWindow {
        let f = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 460, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        f.isReleasedWhenClosed = false
        f.contentView = hote
        hote.layoutSubtreeIfNeeded()
        return f
    }

    /// Le rappel dit de brancher un micro : une fois branché, le bouton doit revenir sans rien fermer.
    @Test func unMicroBranchePendantLeRappelRendLeBouton() async {
        final class Prise: Autorisations {
            let branche = Mutex(false)
            func micro() -> EtatMicro { branche.withLock { $0 } ? .autorise : .absent }
            func demanderMicro() async -> EtatMicro { micro() }
            func ecouter(_ micro: Micro?) -> AsyncStream<Float> { AsyncStream { $0.finish() } }
            func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool { true }
        }
        let prise = Prise(), banc = Banc(autorisations: prise)
        banc.seance.demander(suiteDe: nil)
        let rappel = EcranInvisible(VueDePanneau(banc.contexte, banc.seance, .rappel), taille: CGSize(width: 460, height: 700))
        let bouton = "Tout le monde est prévenu, enregistrer"
        let manque = "Aucun micro trouvé. Branchez un micro."
        #expect(!rappel.noms(.button).contains(bouton) && rappel.textes.contains(manque))
        prise.branche.withLock { $0 = true }
        #expect(await banc.attendre { rappel.noms(.button).contains(bouton) && !rappel.textes.contains(manque) })
        #expect(banc.enregistreur.demarrages.isEmpty)
    }

    /// Le titre peut changer dans la fenêtre principale pendant que la petite fenêtre est ouverte.
    @Test func fermerLesDetailsNEcrasePasUnTitreChangeAilleurs() async throws {
        let banc = Banc()
        let id = try #require(await banc.enregistrer())
        banc.seance.depliee = true
        let hote = NSHostingView(rootView: VueDePanneau(banc.contexte, banc.seance, .petiteFenetre(id)))
        let fenetre = fenetreCachee(hote)
        func laisserVivre() async throws {
            hote.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            hote.layoutSubtreeIfNeeded()
        }
        try await laisserVivre()
        let ouverte = hote.fittingSize.height
        banc.catalogue.modifier(id) { $0.titre = "Point budget" }
        try await laisserVivre()
        banc.seance.depliee = false
        try await laisserVivre()
        #expect(hote.fittingSize.height < ouverte && !fenetre.isVisible)
        #expect(banc.catalogue[id]?.titre == "Point budget")
    }
}
