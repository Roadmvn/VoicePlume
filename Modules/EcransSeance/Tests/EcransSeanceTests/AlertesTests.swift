import BancSeance
import Doublures
import EcranInvisible
import EcransSeance
import Foundation
import Noyau
import Testing

@MainActor @Suite struct AlertesTests {
    let banc = Banc()

    private func recevoir(_ evenement: EvenementCapture, attendue: Alerte?) async {
        banc.enregistreur.signaler(evenement)
        #expect(await banc.attendre { banc.seance.alerte == attendue }, "\(evenement) : \(String(describing: banc.seance.alerte))")
    }

    @Test func laPlusGraveDAbord() async {
        await banc.enregistrer()
        #expect(banc.seance.alerte == nil)
        banc.atelier.memoire = .forte
        #expect(banc.seance.alerte == .memoire)
        await recevoir(.pisteMuette(.moi, silence: 10), attendue: .microMuet)
        await recevoir(.disquePresquePlein(minutes: 10), attendue: .disque(minutes: 10))
        await recevoir(.pisteMuette(.autres, silence: 60), attendue: .visioMuette)
        await recevoir(.microAbsent, attendue: .microAbsent)
        // Le nouveau micro règle les deux alertes du micro, pas les autres.
        await recevoir(.micro(Micro(id: "casque", nom: "Casque")), attendue: .visioMuette)
        await recevoir(.pisteRetablie(.autres), attendue: .disque(minutes: 10))
    }

    /// Le temps de répondre à macOS, puis une seule réponse, jusqu'à ce qu'un son arrive ou que l'appel finisse.
    @Test(arguments: ["un son", "la fin de l'appel", "un autre appel"]) func uneRelanceSansEffetLeDitUneSeuleFois(fin: String) async {
        await banc.commencerUneVisio()
        let id = await banc.enregistrer()
        func incident(ouvert: Bool) async {
            #expect(await banc.attendre { id.flatMap { banc.catalogue[$0]?.incidents.last }.map { $0.fin == nil } == ouvert })
        }
        banc.enregistreur.regler(Niveaux(moi: 0.6, duree: 400))
        await recevoir(.pisteMuette(.autres, silence: 60), attendue: .visioMuette)
        banc.seance.relancerLaVisio()
        #expect(await banc.attendre { banc.enregistreur.relances == [.autres] })
        await banc.passer(secondes: 59)
        #expect(banc.seance.alerte == .visioRelancee)
        await banc.passer(secondes: 1)
        #expect(banc.seance.alerte == .visioBloquee && banc.seance.alerte?.bouton == nil)
        // L'application lâche la sortie un instant, puis l'enregistreur redit que rien n'arrive.
        for evenement in [EvenementCapture.pisteRetablie(.autres), .pisteMuette(.autres, silence: 180)] {
            banc.enregistreur.signaler(evenement)
            await incident(ouvert: evenement != .pisteRetablie(.autres))
            await banc.passer(secondes: 60)
            #expect(banc.seance.alerte == .visioBloquee)
        }
        switch fin {
        case "un son":
            banc.enregistreur.regler(Niveaux(autres: 0.4, duree: 700))
            await banc.passer(secondes: 1)
            #expect(banc.seance.alerte == nil)
            banc.enregistreur.regler(Niveaux(duree: 800))
            await recevoir(.pisteMuette(.autres, silence: 60), attendue: .visioMuette)
        case "la fin de l'appel":
            banc.enregistreur.signaler(.pisteRetablie(.autres))
            await banc.finirLaVisio()
            #expect(await banc.attendre { banc.seance.alerte == nil })
        default:
            banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
            #expect(await banc.attendre { banc.seance.alerte == .visioMuette })
        }
    }

    /// L'écoute des visios ne connaît pas cette application : seul l'enregistreur dit qu'elle a lâché le micro.
    @Test func laRelancePourUneApplicationInconnueFinitAvecElle() async {
        await banc.enregistrer()
        banc.enregistreur.regler(Niveaux(moi: 0.6, duree: 400))
        await recevoir(.pisteMuette(.autres, silence: 60), attendue: .visioMuette)
        banc.seance.relancerLaVisio()
        await banc.passer(secondes: 60)
        #expect(banc.seance.alerte == .visioBloquee)
        await recevoir(.pisteRetablie(.autres), attendue: nil)
    }

    @Test func leMicroDebrancheEstNommePendantHuitSecondes() async {
        await banc.enregistrer()
        let interne = banc.enregistreur.micros()[0], casque = Micro(id: "casque", nom: "Casque")
        await recevoir(.micro(casque), attendue: .information("L'enregistrement continue avec «\u{A0}Casque\u{A0}»."))
        banc.enregistreur.brancher([interne])
        await recevoir(
            .micro(interne),
            attendue: .information("«\u{A0}Casque\u{A0}» débranché. L'enregistrement continue avec «\u{A0}Micro du MacBook Air\u{A0}»."))
        await banc.passer(secondes: 7)
        #expect(banc.seance.alerte != nil)
        await banc.passer(secondes: 1)
        #expect(banc.seance.alerte == nil)
    }

    @Test func lAlerteDuDisqueCompteLesMinutesEtDisparaitAvecDeLaPlace() async {
        await banc.enregistrer()
        banc.disque.octets = 50_000_000
        await recevoir(.disquePresquePlein(minutes: 10), attendue: .disque(minutes: 10))
        await banc.passer(secondes: 240)
        #expect(banc.seance.alerte == .disque(minutes: 6))
        await banc.passer(secondes: 600)
        #expect(banc.seance.alerte == .disque(minutes: 1))
        banc.disque.octets = 100_000_000_000
        await banc.passer(secondes: 1)
        #expect(banc.seance.alerte == nil)
    }

    /// Rien ne doit dire « C'est noté » quand le disque refuse : la trace de cette information manquerait ensuite.
    @Test func ceQuiNeSEcritPasSeDitDansLaPetiteFenetre() async throws {
        let id = try #require(await banc.enregistrer())
        banc.rangement.simulerDisquePlein(true)
        #expect(!banc.seance.noterUneArrivee() && banc.seance.derniereArrivee == nil)
        #expect(banc.seance.alerte == .ecritureRefusee(disquePlein: true))
        #expect(banc.seance.alerte?.bouton == "Réessayer")
        // Un arrêt qui approche passe avant.
        await recevoir(.disquePresquePlein(minutes: 10), attendue: .disque(minutes: 10))
        banc.disque.octets = 100_000_000_000
        await banc.passer(secondes: 1)
        banc.rangement.simulerDisquePlein(false)
        banc.catalogue.reessayer()
        #expect(banc.seance.alerte == nil && banc.seance.noterUneArrivee())
        #expect(banc.catalogue[id]?.incidents.map(\.genre) == [.rappel])
        banc.catalogue.signaler(.ecritureImpossible)
        #expect(banc.seance.alerte == .ecritureRefusee(disquePlein: false))
    }

    // MARK: Une visio pendant l'enregistrement

    /// Ceux qui viennent d'arriver ne savent pas qu'un enregistrement tourne : un clic, ou la fin de l'appel.
    @Test(arguments: [30.0, 3734], [true, false]) func uneVisioQuiCommenceDemandeDePrevenir(duree: Double, clic: Bool) async throws {
        let id = try #require(await banc.enregistrer()), avant = Date.now
        banc.enregistreur.regler(Niveaux(moi: 0.6, duree: duree))
        await banc.commencerUneVisio("us.zoom.xos")
        await banc.passer(secondes: 120)
        #expect(banc.seance.alerte == .visioAPrevenir && banc.seance.etat == .enregistre(id))
        if clic {
            let ecran = EcranInvisible(VueDePanneau(banc.contexte, banc.seance, try #require(Panneau(banc.seance))))
            try ecran.cliquer("C'est fait")
            #expect(await banc.attendre { banc.seance.alerte == nil })
            let notes = try #require(banc.catalogue[id]?.incidents)
            #expect(notes.map(\.genre) == [.autreVisio] && (avant...Date.now).contains(notes[0].debut))
        }
        // Une coupure de réseau : les mêmes participants.
        await banc.finirLaVisio()
        #expect(banc.seance.alerte == nil)
        await banc.commencerUneVisio("us.zoom.xos")
        #expect(banc.seance.alerte == (clic ? nil : .visioAPrevenir))
        // Un autre appel, plus tard : d'autres personnes.
        await banc.finirLaVisio()
        await banc.passer(secondes: 60)
        await banc.commencerUneVisio("us.zoom.xos")
        #expect(banc.seance.alerte == .visioAPrevenir)
        #expect(banc.catalogue[id]?.incidents.count == (clic ? 1 : 0))
    }

    /// Sans trace dans la fiche, l'alerte ne s'en va pas.
    @Test func cEstFaitAttendQueLeDisqueLeNote() async throws {
        let id = try #require(await banc.enregistrer())
        await banc.commencerUneVisio()
        banc.rangement.simulerDisquePlein(true)
        banc.seance.prevenir()
        #expect(banc.seance.alerte == .ecritureRefusee(disquePlein: true))
        banc.rangement.simulerDisquePlein(false)
        banc.catalogue.reessayer()
        #expect(banc.seance.alerte == .visioAPrevenir)
        banc.seance.prevenir()
        #expect(banc.seance.alerte == nil && banc.catalogue[id]?.incidents.map(\.genre) == [.autreVisio])
    }

    /// Une information de quelques secondes passe devant, puis l'alerte revient.
    @Test func lAlerteAPrevenirRevientApresUneInformation() async {
        await banc.enregistrer()
        await banc.commencerUneVisio()
        let casque = Micro(id: "casque", nom: "Casque")
        await recevoir(.micro(casque), attendue: .information("L'enregistrement continue avec «\u{A0}Casque\u{A0}»."))
        await banc.passer(secondes: 8)
        #expect(banc.seance.alerte == .visioAPrevenir)
        await recevoir(.pisteMuette(.moi, silence: 10), attendue: .microMuet)
    }

    @Test func uneVisioDejaLaAuClicNeRappelleRien() async {
        await banc.enregistrerADistance()
        #expect(banc.seance.alerte == nil && banc.seance.aDistance)
    }

    /// Le son du Mac n'a jamais été autorisé : l'écran le dit, et ne prétend pas l'enregistrer avant de l'avoir entendu.
    @Test func leSonDuMacSOuvrePendantLaReunion() async throws {
        let banc = Banc(reglages: Banc.microSeul), seance = banc.seance
        await banc.enregistrer()
        #expect(seance.alerte == nil && !seance.macEnregistre)
        await banc.commencerUneVisio()
        await banc.passer(secondes: 40)
        #expect(seance.alerte == .visioSansSon && seance.alerte?.bouton == "Enregistrer aussi le son du Mac")
        #expect(banc.enregistreur.relances.isEmpty && banc.catalogue.reglages.essaiVisio == nil)

        let ecran = EcranInvisible(VueDePanneau(banc.contexte, seance, try #require(Panneau(seance))))
        try ecran.cliquer("Enregistrer aussi le son du Mac")
        #expect(await banc.attendre { banc.enregistreur.relances == [.autres] })
        #expect(banc.catalogue.reglages.essaiVisio?.recu == false && seance.alerte == .visioRelancee)
        banc.enregistreur.regler(Niveaux(moi: 0.6, duree: 3740))
        banc.enregistreur.signaler(.ecoute(.toutLeMac))
        #expect(await banc.attendre { seance.signaux.macOuvert })
        await banc.passer(secondes: 3)
        #expect(!seance.macEnregistre && seance.alerte == .visioRelancee)

        // Quelqu'un parle à distance.
        banc.enregistreur.regler(Niveaux(moi: 0.6, autres: 0.4, duree: 3741))
        await banc.passer(secondes: 1)
        #expect(seance.macEnregistre && seance.alerte == .visioEntendue && banc.catalogue.sonDuMacRecu)
        let phrase = "Le son du Mac est maintenant reçu. Prévenez les participants à distance."
        #expect(await banc.attendre { ecran.textes.contains(phrase) })
        try ecran.cliquer("C'est fait")
        #expect(await banc.attendre { seance.alerte == nil })
        // L'appel suivant commence quand le son du Mac est déjà enregistré.
        await banc.finirLaVisio()
        await banc.passer(secondes: 60)
        await banc.commencerUneVisio()
        #expect(seance.alerte == .visioAPrevenir)
    }

    /// Une visio enregistrée depuis le clic sans le son du Mac : l'ouvrir enregistre de nouvelles personnes.
    @Test func leSonDuMacOuvertEnRouteDemandeDePrevenir() async throws {
        let banc = Banc(reglages: Banc.microSeul), seance = banc.seance
        let id = try #require(await banc.enregistrerADistance())
        #expect(seance.alerte == .visioSansSon)
        seance.relancerLaVisio()
        #expect(await banc.attendre { banc.enregistreur.relances == [.autres] })
        banc.enregistreur.signaler(.ecoute(.toutLeMac))
        #expect(await banc.attendre { seance.signaux.macOuvert })
        await banc.passer(secondes: 1)
        #expect(seance.alerte == .visioEntendue)
        seance.prevenir()
        #expect(seance.alerte == nil && seance.aDistance && seance.etat == .enregistre(id))
        await banc.finirLaVisio()
        #expect(seance.etat == .arretPropose(id, .visioTerminee))
    }

    /// Déjà refusé : un clic a une réponse, qui reste jusqu'à la fin de l'appel.
    @Test func leSonDuMacRefuseSeDit() async {
        banc.catalogue.noterLEssai(recu: false)
        banc.enregistreur.regler(Niveaux(moi: 0.6, duree: 60))
        let id = await banc.enregistrer()
        await banc.commencerUneVisio()
        #expect(banc.seance.alerte == .visioSansSon)
        banc.seance.relancerLaVisio()
        await banc.passer(secondes: 60)
        #expect(banc.seance.alerte == .visioBloquee && banc.catalogue.reglages.essaiVisio?.recu == false)
        for evenement in [EvenementCapture.pisteMuette(.autres, silence: 60), .pisteRetablie(.autres)] { banc.enregistreur.signaler(evenement) }
        #expect(await banc.attendre { id.flatMap { banc.catalogue[$0]?.incidents.last?.fin } != nil })
        #expect(banc.seance.alerte == .visioBloquee)
        await banc.finirLaVisio()
        #expect(banc.seance.alerte == nil)
    }

    @Test func uneAutreVisioAutourDUneTableRetrouveSonBouton() async {
        let banc = Banc(reglages: Banc.microSeul)
        await banc.enregistrer()
        await banc.commencerUneVisio("us.zoom.xos")
        banc.seance.relancerLaVisio()
        banc.enregistreur.regler(Niveaux(moi: 0.6, duree: 3750))
        await banc.passer(secondes: 60)
        #expect(banc.seance.alerte == .visioBloquee)
        await banc.finirLaVisio()
        #expect(banc.seance.alerte == nil)
        await banc.commencerUneVisio("com.microsoft.teams2")
        #expect(banc.seance.alerte == .visioSansSon)
    }

    /// Le disque refuse l'essai : l'écran doit quand même dire que le son du Mac est enregistré.
    @Test func unSonEntenduCompteMemeSansPlacePourLeNoter() async {
        let banc = Banc(reglages: Banc.microSeul)
        await banc.enregistrer()
        banc.seance.relancerLaVisio()
        #expect(await banc.attendre { banc.enregistreur.relances == [.autres] })
        banc.enregistreur.signaler(.ecoute(.toutLeMac))
        #expect(await banc.attendre { banc.seance.signaux.macOuvert })
        banc.rangement.simulerDisquePlein(true)
        await banc.passer(secondes: 1)
        #expect(banc.seance.macEnregistre && !banc.catalogue.sonDuMacRecu)
    }
}
