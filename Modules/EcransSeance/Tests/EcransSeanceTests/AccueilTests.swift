import BancSeance
import Doublures
import EcranInvisible
import EcransSeance
import Foundation
import Noyau
import Testing

@MainActor @Suite struct AccueilTests {
    private func reglages(_ accueil: Int, essai: Reglages.EssaiVisio? = nil) -> Reglages {
        var r = Reglages()
        (r.accueil, r.essaiVisio) = (accueil, essai)
        return r
    }

    @Test func laFenetreReprendALaPremierePageNonFinie() {
        #expect(Accueil(Banc(reglages: reglages(0)).contexte).page == .bienvenue)
        #expect(Accueil(Banc(reglages: reglages(1)).contexte).page == .regles)
        #expect(Accueil(Banc(reglages: reglages(2)).contexte).page == .micro)
        #expect(Accueil(Banc(reglages: reglages(3)).contexte).page == .visio)
        #expect(Accueil(Banc().contexte).page == .pret)
        #expect(!PremierLancement.estAFaire(Banc().contexte) && PremierLancement.estAFaire(Banc(reglages: reglages(4)).contexte))
        // L'accès au micro perdu ramène à sa page, mais ne fait sauter aucune de celles qui restent à lire.
        let refuse = FaussesAutorisations(micro: .refuse)
        for (faites, page) in [(1, Accueil.Page.regles), (3, .micro), (5, .micro)] {
            let contexte = Banc(reglages: reglages(faites), autorisations: refuse).contexte
            #expect(Accueil(contexte).page == page && PremierLancement.estAFaire(contexte))
        }
    }

    /// Les suppressions à date fixe supposent l'application ouverte : la personne qui décoche la case doit le savoir.
    @Test func sansOuvertureAvecLaSessionLesSuppressionsAttendent() {
        let banc = Banc(), accueil = Accueil(banc.contexte)
        let textes = {
            EcranInvisible(PremierLancement(
                banc.contexte, accueil: accueil, machine: Machine(memoireGo: 16, puceApple: true), notice: nil) {}).textes
        }
        accueil.ouvrirALaSession = true
        #expect(accueil.page == .pret && !textes().contains(TextesConformite.sansOuverture))
        accueil.ouvrirALaSession = false
        #expect(textes().contains(TextesConformite.sansOuverture))
    }

    @Test func reculerNEffaceRien() {
        let banc = Banc(reglages: reglages(0)), accueil = Accueil(banc.contexte)
        accueil.avancer()
        accueil.avancer()
        #expect(accueil.page == .micro && banc.catalogue.reglages.accueil == 2)
        accueil.reculer()
        accueil.avancer()
        #expect(banc.catalogue.reglages.accueil == 2)
    }

    /// Le son du Mac est facultatif : la page se passe, et rien ne le redemande ensuite.
    @Test(arguments: [nil, false]) func laPageDuSonDuMacSePasse(essai: Bool?) async throws {
        let banc = Banc(reglages: reglages(3), autorisations: FaussesAutorisations(visioRecue: false)), accueil = Accueil(banc.contexte)
        if essai != nil { await accueil.essayerLaVisio() }
        #expect(accueil.page == .visio && !accueil.finie(.visio) && accueil.essai == (essai == nil ? .aFaire : .nonRecu))
        let ecran = EcranInvisible(PremierLancement(
            banc.contexte, accueil: accueil, machine: Machine(memoireGo: 16, puceApple: true), notice: nil) {})
        try ecran.cliquer("Plus tard")
        #expect(accueil.page == .pret && banc.catalogue.reglages.accueil == 4)
        #expect(banc.catalogue.reglages.essaiVisio?.recu == essai)
        #expect(accueil.terminer() && !PremierLancement.estAFaire(banc.contexte))
    }

    /// Le Mac répond à la demande du test, sans minuterie ni véritable autorisation audio.
    @Test(arguments: [true, false]) func leSonSeVerifieAvantDeContinuer(recu: Bool) async throws {
        struct SonDiffere: Autorisations {
            let reponses: AsyncStream<Bool>
            func micro() -> EtatMicro { .autorise }
            func demanderMicro() async -> EtatMicro { .autorise }
            func ecouter(_ micro: Micro?) -> AsyncStream<Float> { AsyncStream { $0.finish() } }
            func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool {
                niveau(0)
                for await reponse in reponses { return reponse }
                return false
            }
        }

        let (reponses, suite) = AsyncStream<Bool>.makeStream()
        defer { suite.finish() }
        let banc = Banc(reglages: reglages(3), autorisations: SonDiffere(reponses: reponses))
        let accueil = Accueil(banc.contexte)
        let ecran = EcranInvisible(PremierLancement(
            banc.contexte, accueil: accueil, machine: Machine(memoireGo: 16, puceApple: true), notice: nil) {})
        let attente = "Un instant, VoicePlume vérifie le son du Mac…"
        let suiteAttendue = "Le bouton « Continuer » apparaîtra dès que le son sera reçu."
        let confirmation = "Le son du Mac est bien reçu."
        #expect(ecran.noms(.button).contains("Plus tard") && !ecran.textes.contains(attente))
        try ecran.cliquer("Autoriser")

        func verifierAttente() async {
            let enCours = await banc.attendre {
                let boutons = ecran.noms(.button)
                return accueil.essai == .enCours && boutons.contains("Retour")
                    && !boutons.contains("Autoriser") && !boutons.contains("Vérifier à nouveau")
            }
            #expect(enCours)
            #expect(ecran.textes.contains(attente) && ecran.textes.contains(suiteAttendue))
            #expect(!ecran.textes.contains(confirmation))
            #expect(!ecran.tout.contains("Son du Mac : son reçu"))
            #expect(!ecran.noms(.button).contains("Plus tard") && !ecran.noms(.button).contains("Continuer"))
            #expect(accueil.page == .visio && banc.catalogue.reglages.accueil == 3)
        }

        await verifierAttente()
        suite.yield(recu)
        if !recu {
            try #require(await banc.attendre { ecran.noms(.button).contains("Vérifier à nouveau") })
            #expect(!ecran.textes.contains(attente) && !ecran.textes.contains(suiteAttendue))
            #expect(ecran.noms(.button).contains("Plus tard") && !ecran.noms(.button).contains("Continuer"))
            try ecran.cliquer("Vérifier à nouveau")
            await verifierAttente()
            suite.yield(true)
        }
        try #require(await banc.attendre { ecran.noms(.button).contains("Continuer") })
        #expect(ecran.textes.contains(confirmation) && !ecran.textes.contains(attente) && !ecran.textes.contains(suiteAttendue))
        #expect(ecran.textes.contains("Cliquez sur « Continuer » pour passer à la dernière étape."))
        #expect(!ecran.textes.contains("Les participants à distance seront enregistrés aussi."))
        #expect(!ecran.noms(.button).contains("Plus tard") && banc.catalogue.sonDuMacRecu)
        try ecran.cliquer("Continuer")
        #expect(accueil.page == .pret && banc.catalogue.reglages.accueil == 4)
    }

    @Test func unSonRecuFinitLaPage() async {
        let banc = Banc(reglages: reglages(3)), accueil = Accueil(banc.contexte)
        await accueil.essayerLaVisio()
        #expect(accueil.finie(.visio) && banc.catalogue.sonDuMacRecu)
    }

    /// L'accès a pu se perdre : l'essai se refait, mais rien n'empêche d'enregistrer.
    @Test func uneMiseAJourDemandeUnNouvelEssaiSansRienBloquer() {
        let banc = Banc(reglages: reglages(5, essai: .init(date: Exemples.jour, recu: true, versions: "ancienne")))
        let accueil = Accueil(banc.contexte)
        #expect(accueil.accesPerdu && accueil.essai == .aFaire && !banc.catalogue.sonDuMacRecu)
        #expect(!PremierLancement.estAFaire(banc.contexte))
    }

    @Test func seulLeMicroEstObligatoire() {
        #expect(Accueil.microAAutoriser(Banc(autorisations: FaussesAutorisations(micro: .refuse)).contexte))
        #expect(!Accueil.microAAutoriser(Banc(reglages: Banc.microSeul).contexte))
        // Un micro absent se branche : ce n'est pas une autorisation.
        #expect(!Accueil.microAAutoriser(Banc(autorisations: FaussesAutorisations(micro: .absent)).contexte))
    }

    @Test func verifierSansChangementSeDit() {
        let accueil = Accueil(Banc(autorisations: FaussesAutorisations(micro: .refuse)).contexte)
        #expect(accueil.verifieLe == nil)
        accueil.verifierLeMicro()
        #expect(accueil.verifieLe != nil)
    }

    @Test func leMicroDoitFaireBougerLaBarre() async {
        let accueil = Accueil(Banc().contexte)
        let ecoute = Task { await accueil.ecouterLeMicro() }
        #expect(await attendre { accueil.entendu })
        ecoute.cancel()

        struct Muet: Autorisations {
            func micro() -> EtatMicro { .autorise }
            func demanderMicro() async -> EtatMicro { .autorise }
            func ecouter(_ micro: Micro?) -> AsyncStream<Float> { AsyncStream { $0.yield(0.05) } }
            func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool { false }
        }
        let sourd = Accueil(Banc(autorisations: Muet()).contexte, patience: .milliseconds(5))
        let silence = Task { await sourd.ecouterLeMicro() }
        #expect(await attendre { sourd.rienEntendu })
        #expect(!sourd.entendu)
        silence.cancel()
    }

    /// Rien n'est coché d'avance. Ensuite, la case montre ce que le Mac fait vraiment.
    @Test func laCaseDeLOuvertureMontreLEtatDuMac() {
        #expect(!Accueil(Banc(reglages: reglages(0)).contexte).ouvrirALaSession)
        let sans = Banc(reglages: reglages(4)), refus = Accueil(sans.contexte)
        #expect(refus.terminer() && !sans.contexte.gestes.ouvreALaSession)
        let banc = Banc(reglages: reglages(4)), accueil = Accueil(banc.contexte)
        accueil.ouvrirALaSession = true
        #expect(accueil.terminer() && banc.contexte.gestes.ouvreALaSession && banc.catalogue.reglages.accueil == 5)
        #expect(Accueil(banc.contexte).ouvrirALaSession)
    }

    @Test(arguments: [false, true]) func unRefusDuMacNeBloquePasLaDernierePage(ouverte: Bool) {
        final class Refus: GestesSysteme {
            let ouvreALaSession: Bool
            init(_ ouverte: Bool) { ouvreALaSession = ouverte }
            func ouvrirReglagesDuMac(_ autorisation: Autorisation) {}
            func ouvrirALaSession(_ actif: Bool) throws { throw ErreurReunions.ecritureImpossible }
        }
        let accueil = Accueil(Banc(gestes: Refus(ouverte)).contexte)
        accueil.ouvrirALaSession = !ouverte
        #expect(!accueil.terminer() && accueil.ouvertureRefusee)
        #expect(accueil.terminer())
    }

    /// Le même geste, dans la proposition et dans la barre de menus.
    @Test(arguments: 0...4) func laMiseEnPlaceNonFinieRouvreSaFenetre(pagesFinies: Int) async {
        var reglages = reglages(pagesFinies)
        reglages.proposerADistance = true
        let banc = Banc(reglages: reglages, autorisations: FaussesAutorisations(micro: .jamaisDemande))
        var ouvertures = 0
        banc.contexte.aiguillage.ouvrirMiseEnPlace = { ouvertures += 1 }
        banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
        #expect(await banc.attendre { Panneau(banc.seance) == .proposition(apres: nil) })
        banc.contexte.terminerLaMiseEnPlace()
        #expect(ouvertures == 1 && banc.seance.etat == .repos)
    }

    @Test func uneAutorisationPerdueSeRedonneDansLePanneau() {
        let banc = Banc(autorisations: FaussesAutorisations(micro: .refuse))
        banc.contexte.aiguillage.ouvrirMiseEnPlace = { Issue.record("Le premier lancement est fini") }
        banc.contexte.terminerLaMiseEnPlace()
        #expect(Panneau(banc.seance) == .rappel)
    }

    private func attendre(_ condition: () -> Bool) async -> Bool { await Banc().attendre(condition) }
}

@MainActor @Suite struct BarreTests {
    /// Un clic sur l'icône, un clic ici, puis le rappel. Rien d'autre à autoriser ni à choisir.
    @Test func leMenuOuvreLeRappel() throws {
        let banc = Banc(reglages: Banc.microSeul)
        try EcranInvisible(MenuDeBarre(banc.contexte)).cliquer("Enregistrer une réunion…")
        #expect(Panneau(banc.seance) == .rappel)
        // Avant la fin de la mise en place, le même menu y ramène.
        let neuf = Banc(reglages: Reglages())
        #expect(EcranInvisible(MenuDeBarre(neuf.contexte)).noms(.button).contains("Terminer la mise en place…"))
    }

    @Test func lIconeDitLEtat() async {
        #expect(SigneDeBarre(Banc().contexte) == .repos)
        let attente = [Exemples.enPreparation.id: EtatPreparation(etape: .rediger, activite: .enAttente(.memoire))]
        #expect(SigneDeBarre(Banc(reunions: [Exemples.enPreparation], etats: attente).contexte) == .action)
        let calcul = [Exemples.enPreparation.id: EtatPreparation(etape: .rediger, activite: .enCours(part: 0.5, resteSecondes: nil))]
        let banc = Banc(reunions: [Exemples.enPreparation], etats: calcul)
        #expect(SigneDeBarre(banc.contexte) == .preparation)
        #expect(banc.contexte.preparationAMontrer?.1 == "Compte rendu en préparation : étape 3 sur 3")
        #expect(SigneDeBarre(Banc(reunions: [Exemples.interrompue]).contexte) == .action)
        // L'enregistrement passe avant tout le reste.
        await banc.enregistrer()
        await banc.passer(secondes: 1)
        #expect(SigneDeBarre(banc.contexte) == .enregistrement(duree: 3734))
    }

    @Test func unePreparationArreteePasseAvantCelleQuiAvance() {
        let banc = Banc(reunions: [Exemples.enPreparation, Exemples.prete], etats: [
            Exemples.enPreparation.id: EtatPreparation(etape: .separer, activite: .enCours(part: 0.1, resteSecondes: nil)),
            Exemples.prete.id: EtatPreparation(etape: .transcrire, activite: .arretee(.sonIllisible)),
        ])
        #expect(banc.contexte.preparationAMontrer?.0 == Exemples.prete.id)
    }

    /// Sinon la ligne du menu changerait de réunion à chaque avancement.
    @Test func entreDeuxPreparationsArreteesLaPlusRecenteEstMontree() {
        let reunions = (0..<20).map { Reunion(titre: "\($0)", debut: Exemples.jour + Double($0), statut: .acceptee, prises: []) }
        let arretee = EtatPreparation(etape: .transcrire, activite: .arretee(.sonIllisible))
        let banc = Banc(reunions: reunions, etats: Dictionary(uniqueKeysWithValues: reunions.map { ($0.id, arretee) }))
        #expect(banc.contexte.preparationAMontrer?.0 == reunions.last?.id)
    }

    @Test func uneTranscriptionSeuleCompteDeuxEtapes() {
        var courte = Exemples.enPreparation
        courte.versionVoulue = 0
        let banc = Banc(reunions: [courte], etats: [
            courte.id: EtatPreparation(etape: .separer, activite: .enCours(part: 0.1, resteSecondes: nil)),
        ])
        #expect(banc.contexte.preparationAMontrer?.1 == "Transcription en préparation : étape 2 sur 2")
    }
}
