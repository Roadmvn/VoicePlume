import BancSeance
import Doublures
import EcransSeance
import Foundation
import Noyau
import Testing

@MainActor @Suite struct SeanceTests {
    let banc = Banc()
    var seance: SeanceLocale { banc.seance }

    private func fiche(_ id: UUID?) throws -> Reunion {
        let id = try #require(id)
        return try #require(banc.catalogue[id])
    }

    private func signaler(_ evenement: EvenementCapture, _ condition: () -> Bool) async {
        banc.enregistreur.signaler(evenement)
        #expect(await banc.attendre(condition))
    }

    private func visio(_ evenement: EvenementVisio, _ condition: () -> Bool) async {
        banc.ecoute.signaler(evenement)
        #expect(await banc.attendre(condition))
    }

    /// La personne a coché la proposition dans les réglages.
    private func proposer() { banc.catalogue.regler { $0.proposerADistance = true } }

    // MARK: Rappel

    @Test func accordPersonnelRedemandePourChaquePrise() async {
        let b = Banc(usage: .personnel)
        b.seance.demander(suiteDe: nil)
        #expect(!b.seance.accordSuffisant)
        await b.seance.confirmer()
        #expect(b.enregistreur.demarrages.isEmpty && b.catalogue.reunions.isEmpty)
        b.seance.accordPersonnel = true
        b.seance.renoncer()
        b.seance.demander(suiteDe: nil)
        #expect(!b.seance.accordSuffisant)
        b.seance.accordPersonnel = true
        #expect(b.seance.accordSuffisant)
        #expect(b.enregistreur.demarrages.isEmpty)
        await b.seance.confirmer()
        #expect(b.enregistreur.demarrages.count == 1 && b.catalogue.reunions.count == 1)
    }

    @Test func rienNeDemarreSansLeRappel() async {
        proposer()
        await seance.confirmer()
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .proposee(application: "us.zoom.xos") }
        await seance.confirmer()
        #expect(banc.enregistreur.demarrages.isEmpty && banc.catalogue.reunions.isEmpty)

        seance.demander(suiteDe: nil)
        #expect(banc.enregistreur.demarrages.isEmpty && banc.catalogue.reunions.isEmpty)
        await seance.confirmer()
        #expect(banc.enregistreur.demarrages.count == 1)
    }

    @Test func leClicEntreDansLaPrise() async throws {
        let avant = Date.now
        let r = try fiche(await banc.enregistrer())
        #expect(r.statut == .enregistrement && r.prises.map(\.numero) == [1] && r.noms.isEmpty && r.participantsPrevus == nil)
        #expect((avant...Date.now).contains(r.prises[0].prevenusLe))
    }

    @Test func leNombreEstFacultatifEtPropreALaReunion() async throws {
        seance.demander(suiteDe: nil)
        #expect(seance.nombreSaisi.isEmpty)
        seance.nombreSaisi = "5"
        seance.renoncer()
        seance.demander(suiteDe: nil)
        #expect(seance.nombreSaisi.isEmpty)
        for valeur in ["0", "-1", "3,2", "abc", "99999999999999999999999999"] {
            seance.nombreSaisi = valeur
            await seance.confirmer()
            #expect(banc.enregistreur.demarrages.isEmpty && banc.catalogue.reunions.isEmpty)
        }
        seance.nombreSaisi = " 3 "
        await seance.confirmer()
        #expect(banc.catalogue.reunions.first?.participantsPrevus == 3)
    }

    @Test func reprendreGardeLeNombreEtPermetDeLeModifier() async {
        var avant = Exemples.interrompue
        avant.participantsPrevus = 2
        let banc = Banc(reunions: [avant])
        banc.seance.demander(suiteDe: avant.id)
        #expect(banc.seance.nombreSaisi == "2")
        banc.seance.nombreSaisi = "4"
        await banc.seance.confirmer()
        #expect(banc.catalogue[avant.id]?.participantsPrevus == 4)
    }

    @Test func sansNomDansLesReglagesLeNomDeSessionRestePrive() async throws {
        let banc = Banc(reglages: { var r = Banc.miseEnPlaceFinie; r.nom = " "; return r }())
        let id = try #require(await banc.enregistrer())
        #expect(banc.catalogue[id]?.noms.isEmpty == true)
    }

    @Test func leDemarrageDureJusquAuPremierSon() async throws {
        seance.demander(suiteDe: nil)
        await seance.confirmer()
        guard case .demarrage(let id) = seance.etat else {
            Issue.record("État : \(seance.etat)")
            return
        }
        #expect(Panneau(seance) == .rappel)
        await signaler(.demarre) { seance.etat == .enregistre(id) }
        #expect(Panneau(seance) == .petiteFenetre(id))
    }

    @Test func laVisioEtLeMicroChoisiSontTransmis() async {
        let casque = Micro(id: "casque", nom: "Casque")
        banc.catalogue.regler { $0.micro = casque }
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.visioEnCours }
        await banc.enregistrer()
        #expect(banc.enregistreur.demarrages == [.init(prise: 1, micro: casque, visio: "com.microsoft.teams2")])
    }

    /// Un essai absent ou négatif ne doit pas ouvrir une piste que le rappel annonce inactive.
    @Test(arguments: [nil, false, true]) func leSonDuMacExigeUnEssaiReussi(essai: Bool?) async throws {
        banc.catalogue.regler { $0.essaiVisio = nil }
        if let essai { banc.catalogue.noterLEssai(recu: essai) }
        let id = try #require(await banc.enregistrer())
        #expect(banc.enregistreur.demarrages == [.init(prise: 1, micro: nil, visio: nil, sonDuMac: essai == true)])
        #expect(seance.etat == .enregistre(id) && seance.macEnregistre == (essai == true) && seance.alerte == nil)
    }

    @Test func uneAutorisationTardiveNeChangePasLeChoixDuRappel() async {
        banc.catalogue.regler { $0.essaiVisio = nil }
        seance.demander(suiteDe: nil)
        banc.catalogue.noterLEssai(recu: true)
        #expect(!seance.sonDuMacPrevu)
        await seance.confirmer()
        #expect(banc.enregistreur.demarrages.first?.sonDuMac == false)
    }

    @Test func onPeutGarderSeulementLeMicroPourCettePrise() async {
        seance.demander(suiteDe: nil)
        #expect(seance.sonDuMacPrevu)
        seance.inclureSonDuMac = false
        await seance.confirmer()
        #expect(banc.enregistreur.demarrages.first?.sonDuMac == false)
        #expect(banc.catalogue.sonDuMacRecu)
    }

    /// Le message ouvert dans le rappel ne doit pas ouvrir les notes ensuite, ni le rappel suivant.
    @Test func chaquePanneauCommenceReplie() async {
        seance.demander(suiteDe: nil)
        seance.depliee = true
        seance.demander(suiteDe: nil)
        #expect(seance.depliee)
        await banc.enregistrer()
        #expect(!seance.depliee)
        seance.depliee = true
        await seance.arreterEtRediger()
        seance.demander(suiteDe: nil)
        #expect(!seance.depliee)
    }

    @Test func unMicroDebrancheNEstPasDemande() async {
        banc.catalogue.regler { $0.micro = Micro(id: "ancien", nom: "Ancien casque") }
        await banc.enregistrer()
        #expect(banc.enregistreur.demarrages == [.init(prise: 1, micro: nil, visio: nil)])
    }

    @Test func pasDeDemarrageSansPlace() async {
        // 29 minutes, puis 31, préparation comprise.
        let minute = Int64(3 * FormatSon.octetsParSeconde * 60)
        banc.disque.octets = 29 * minute
        seance.demander(suiteDe: nil)
        await seance.confirmer()
        #expect(banc.enregistreur.demarrages.isEmpty && seance.etat == .rappel(suiteDe: nil))
        banc.disque.octets = 31 * minute
        await seance.confirmer()
        #expect(banc.enregistreur.demarrages.count == 1)
    }

    // MARK: Échec du démarrage

    @Test func unDemarrageRefuseNeLaisseAucuneFiche() async {
        banc.enregistreur.refuserDeDemarrer(.aucunMicro)
        seance.demander(suiteDe: nil)
        await seance.confirmer()
        #expect(banc.catalogue.reunions.isEmpty && seance.demarrageRate && seance.etat == .rappel(suiteDe: nil))
        banc.enregistreur.refuserDeDemarrer(nil)
        #expect(await banc.enregistrer() != nil)
        #expect(!seance.demarrageRate && banc.catalogue.reunions.count == 1)
    }

    @Test func unDemarrageSansSonNeLaisseAucuneFiche() async {
        seance.demander(suiteDe: nil)
        await seance.confirmer()
        await banc.passer(secondes: 14)
        #expect(banc.catalogue.reunions.count == 1)
        await banc.passer(secondes: 1)
        #expect(banc.catalogue.reunions.isEmpty && seance.demarrageRate && banc.enregistreur.arrets == 1)
    }

    @Test func unArretAvantLePremierSonNeLaisseAucuneFiche() async {
        seance.demander(suiteDe: nil)
        await seance.confirmer()
        await signaler(.arretForce(.ecritureImpossible)) { seance.demarrageRate && seance.etat == .rappel(suiteDe: nil) }
        #expect(banc.catalogue.reunions.isEmpty)
    }

    @Test func quitterPendantLeDemarrageNeLaisseAucuneFiche() async {
        seance.demander(suiteDe: nil)
        await seance.confirmer()
        await seance.arreter()
        #expect(banc.catalogue.reunions.isEmpty && seance.etat == .repos && banc.enregistreur.arrets == 1)
    }

    // MARK: Proposition

    @Test func laPropositionDisparaitApresUneMinute() async {
        proposer()
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat != .repos }
        await banc.passer(secondes: 59)
        #expect(Panneau(seance) == .proposition(apres: nil))
        await banc.passer(secondes: 1)
        #expect(Panneau(seance) == nil && seance.visioEnCours)
    }

    @Test func pasCetteFoisVautPourCetteVisio() async {
        proposer()
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat != .repos }
        seance.renoncer()
        await banc.passer(secondes: 200)
        #expect(seance.etat == .repos)
        // Le réseau coupe un instant : c'est toujours elle.
        await visio(.terminee) { !seance.visioEnCours }
        await banc.passer(secondes: 16)
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        #expect(seance.etat == .repos)
        await visio(.terminee) { !seance.visioEnCours }
        await banc.passer(secondes: 17)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat != .repos }
    }

    /// Enregistrée puis arrêtée par la personne, elle ne se repropose pas non plus. Une autre application, si.
    @Test func uneVisioDejaEnregistreeNEstPasReproposee() async {
        proposer()
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat != .repos }
        await banc.enregistrer()
        await seance.arreterEtRediger()
        await visio(.terminee) { !seance.visioEnCours }
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        #expect(seance.etat == .repos)
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.etat == .proposee(application: "com.microsoft.teams2") }
    }

    /// `nil` : la personne n'a rien choisi.
    @Test(arguments: [nil, false]) func rienNEstProposeSiLaPersonneNeLaPasDemande(choix: Bool?) async {
        banc.catalogue.regler { $0.proposerADistance = choix }
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        #expect(seance.etat == .repos)
    }

    /// Mêmes cas et mêmes mots que le bandeau de la fenêtre principale.
    @Test(arguments: [
        (Probleme.dossierIntrouvable, "Vos réunions sont introuvables sur ce Mac."),
        (.modelesManquants, "Installation incomplète."), (.modelesAbimes, "Installation abîmée."),
    ])
    func rienNEstProposeQuandLApplicationNePeutPasEnregistrer(probleme: Probleme, debut: String) async throws {
        proposer()
        banc.catalogue.signaler(.suppressionImpossible)
        #expect(banc.catalogue.empechement == nil)
        banc.catalogue.signaler(probleme)
        #expect(try #require(banc.catalogue.empechement).hasPrefix(debut))
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        #expect(seance.etat == .repos)
        await visio(.terminee) { !seance.visioEnCours }
        banc.catalogue.lever(probleme)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat != .repos }
    }

    // MARK: Fin d'une réunion à distance

    /// L'application tient le micro depuis le clic : c'est la réunion qu'on enregistre. Puis tout le monde quitte l'appel.
    private func reunionADistanceFinie(_ application: String = "us.zoom.xos") async throws -> UUID {
        let id = try #require(await banc.enregistrerADistance(application))
        #expect(seance.aDistance)
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        return id
    }

    /// Enregistrement lancé juste avant de rejoindre.
    @Test func laFinDeLaVisioPoseLaQuestionSansArreter() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.regler(Niveaux(duree: 30))
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        await banc.passer(secondes: 180)
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        #expect(banc.enregistreur.arrets == 0)
    }

    /// Le dernier participant à distance part, et la salle continue tout l'après-midi sans regarder le Mac.
    @Test func laSalleQuiParleEncoreNEstPasCoupee() async throws {
        let id = try await reunionADistanceFinie()
        parler(3734)
        await banc.passer(secondes: 599)
        #expect(seance.aDistance)
        await banc.passer(secondes: 1)
        #expect(!seance.aDistance)
        await banc.passer(secondes: 10_000)
        #expect(seance.etat == .arretPropose(id, .visioTerminee) && banc.enregistreur.arrets == 0)
        // Puis elle se vide : seule la règle de la demi-heure s'applique encore.
        await seTaire(de: 1, a: 1799)
        #expect(seance.etat == .arretPropose(id, .visioTerminee) && banc.enregistreur.arrets == 0)
        await seTaire(de: 1800, a: 1800)
        #expect(banc.enregistreur.arrets == 1 && banc.arretSeul == .silence)
    }

    /// Dix minutes après la fin de l'appel, si personne n'a parlé pendant les cinq dernières. Une page web de passage ne redonne pas
    /// dix minutes, et une salle qui se tait plus tard a sa demi-heure.
    @Test(arguments: [(299, false), (300, false), (300, true)])
    func laFinDeLaVisioArreteApresDixMinutesSansParole(silence: Int, passage: Bool) async throws {
        let id = try await reunionADistanceFinie()
        parler(3734)
        await banc.passer(secondes: 600 - silence - 1)
        await seTaire(de: 0, a: silence - 20)
        if passage {
            await visio(.commencee(application: "com.google.Chrome")) { seance.etat == .arretPropose(id, .autreVisio) }
            await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        }
        await seTaire(de: silence - 19, a: silence - 1)
        #expect(seance.etat == .arretPropose(id, .visioTerminee) && banc.enregistreur.arrets == 0)
        await seTaire(de: silence, a: silence)
        #expect(banc.arretSeul == (silence == 300 ? .visioTerminee : nil))
        guard silence == 299 else { return }
        await seTaire(de: 300, a: 1799)
        #expect(banc.enregistreur.arrets == 0)
    }

    /// Le micro ne donne plus rien quand l'appel finit : la carte ne peut pas dire que plus personne ne parlait.
    @Test(arguments: [EvenementCapture.microAbsent, .pisteMuette(.moi, silence: 10)])
    func laFinDeLaVisioSansMicroDitLaPanne(panne: EvenementCapture) async throws {
        _ = try await reunionADistanceFinie()
        await signaler(panne) { seance.alerte == (panne == .microAbsent ? .microAbsent : .microMuet) }
        await seTaire(de: 1, a: 599)
        #expect(banc.enregistreur.arrets == 0)
        await seTaire(de: 600, a: 600)
        #expect(banc.arretSeul == .microEnPanne)
    }

    /// La question est restée à l'écran, et un appel commence autour de la table : ceux qui arrivent sont enregistrés, l'alerte le dit
    /// sous la question. Elle, elle attend toujours sa réponse.
    @Test func unAppelApresLaFinNeRepondPasALaQuestion() async throws {
        let id = try await reunionADistanceFinie()
        parler(3734)
        await banc.passer(secondes: 700)
        await visio(.commencee(application: "us.zoom.xos")) { seance.alerte == .visioAPrevenir }
        #expect(seance.etat == .arretPropose(id, .visioTerminee) && !seance.aDistance)
        await banc.passer(secondes: 400)
        await visio(.terminee) { seance.alerte == nil }
        #expect(seance.etat == .arretPropose(id, .visioTerminee) && banc.enregistreur.arrets == 0)
    }

    /// Les participants à distance sont partis, la réunion se poursuit autour de la table : plus personne ne regarde le Mac.
    @Test func apresContinuerLaReunionSeTientAutourDeLaTable() async throws {
        let id = try await reunionADistanceFinie()
        seance.continuer()
        #expect(!seance.aDistance)
        for application in ["us.zoom.xos", "com.microsoft.teams2"] {
            await banc.passer(secondes: 1200)
            await visio(.commencee(application: application)) { seance.visioEnCours }
            #expect(seance.etat == .enregistre(id))
            await banc.passer(secondes: 300)
            await visio(.terminee) { !seance.visioEnCours }
        }
        await banc.passer(secondes: 4000)
        #expect(seance.etat == .enregistre(id) && banc.enregistreur.arrets == 0)
        await seance.arreterEtRediger()
        #expect(try fiche(id).duree == 3734 && fiche(id).incidents.isEmpty)
    }

    /// L'appel revient dix secondes après « Continuer », puis dure : la personne a déjà dit que la réunion se poursuit ici.
    @Test func unRetourAussitotApresContinuerNeRemetPasADistance() async throws {
        let id = try await reunionADistanceFinie()
        seance.continuer()
        await banc.passer(secondes: 10)
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        await banc.passer(secondes: 400)
        #expect(!seance.aDistance)
        await visio(.terminee) { !seance.visioEnCours }
        #expect(seance.etat == .enregistre(id))
    }

    /// « Arrêter » touché par mégarde pendant l'appel : la réunion reste à distance, et sa fin se propose.
    @Test func continuerPendantLAppelNeChangeRien() async throws {
        let id = try #require(await banc.enregistrerADistance())
        seance.demanderArret()
        seance.continuer()
        await banc.passer(secondes: 60)
        #expect(seance.aDistance && seance.etat == .enregistre(id))
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
    }

    /// La réponse vient après la fin de l'appel : la personne le sait fini.
    @Test func continuerApresLaFinDeLaVisioNeReposePasLaQuestion() async throws {
        let id = try #require(await banc.enregistrerADistance())
        seance.demanderArret()
        await visio(.terminee) { !seance.visioEnCours }
        await banc.passer(secondes: 2)
        #expect(seance.etat == .arretPropose(id, .clic))
        seance.continuer()
        await banc.passer(secondes: 60)
        #expect(seance.etat == .enregistre(id) && !seance.aDistance)
    }

    /// « Arrêter » cliqué, puis l'appel coupe un instant : la personne n'a toujours pas répondu.
    @Test func unRetourDeLAppelNeRepondPasALaPlaceDeLaPersonne() async throws {
        let id = try #require(await banc.enregistrerADistance())
        seance.demanderArret()
        await visio(.terminee) { !seance.visioEnCours }
        await banc.passer(secondes: 10)
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.visioEnCours }
        #expect(seance.etat == .arretPropose(id, .clic))
    }

    /// « Arrêter » cliqué, puis la même application reprend le micro une minute après : sans doute la réunion suivante. L'alerte dit sous
    /// la question que ses participants sont enregistrés, et reste après « Continuer » : personne ne les a prévenus.
    @Test func laReunionSuivanteApresUnClicSurArreterDemandeDePrevenir() async throws {
        let id = try #require(await banc.enregistrerADistance())
        seance.demanderArret()
        await visio(.terminee) { !seance.visioEnCours }
        await banc.passer(secondes: 10)
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.visioEnCours }
        // Une coupure d'un instant : les mêmes participants, prévenus au départ.
        #expect(seance.alerte == nil)
        await visio(.terminee) { !seance.visioEnCours }
        await banc.passer(secondes: 60)
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.alerte == .visioAPrevenir }
        #expect(seance.etat == .arretPropose(id, .clic))
        seance.continuer()
        #expect(seance.etat == .enregistre(id) && seance.alerte == .visioAPrevenir && seance.aDistance)
        seance.prevenir()
        #expect(try seance.alerte == nil && fiche(id).incidents.map(\.genre) == [.autreVisio])
    }

    // MARK: Une visio après l'autre

    /// Coupure de réseau : la même application reprend le micro en dix secondes, vue six secondes plus tard. Un navigateur change
    /// alors parfois d'identifiant.
    @Test(arguments: [("us.zoom.xos", "us.zoom.xos"), ("com.google.Chrome", "com.google.Chrome.app.abc")], [true, false])
    func laMemeVisioQuiRevientAussitotRetireLaQuestion(applications: (String, String), sonDuMac: Bool) async throws {
        if !sonDuMac { banc.catalogue.regler { $0.essaiVisio = nil } }
        let id = try await reunionADistanceFinie(applications.0)
        await banc.passer(secondes: 16)
        await visio(.commencee(application: applications.1)) { seance.etat == .enregistre(id) }
        #expect(try fiche(id).incidents.isEmpty)
        // Sa vraie fin se propose encore.
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
    }

    /// Une coupure plus longue, ou la réunion suivante dans la même application : la question reste, et tant qu'on parle rien ne
    /// s'arrête. Ce qui est enregistré reste, puisque c'est sans doute la même.
    @Test func laMemeApplicationPlusTardNArreteRien() async throws {
        proposer()
        let id = try await reunionADistanceFinie()
        await banc.passer(secondes: 17)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .visioReprise) }
        parler(4000)
        await banc.passer(secondes: 10_000)
        #expect(seance.etat == .arretPropose(id, .visioReprise) && banc.enregistreur.arrets == 0)
        await seTaire(de: 1, a: 1799)
        #expect(seance.etat == .arretPropose(id, .visioReprise) && banc.enregistreur.arrets == 0)
        await seTaire(de: 1800, a: 1800)
        #expect(try banc.arretSeul == .silence && fiche(id).duree == 5800 && seance.etat == .repos)
    }

    /// Reprise puis lâchée de nouveau : c'est la fin. Une coupure d'un instant ne répond pas à la place de la personne.
    @Test func laRepriseQuiLacheDeNouveauEstUneFin() async throws {
        let id = try await reunionADistanceFinie()
        await banc.passer(secondes: 40)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .visioReprise) }
        await banc.passer(secondes: 500)
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        await banc.passer(secondes: 10)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .visioReprise) }
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        await seTaire(de: 1, a: 599)
        #expect(banc.enregistreur.arrets == 0)
        await seTaire(de: 600, a: 600)
        #expect(banc.arretSeul == .visioTerminee)
    }

    /// « C'est la même réunion » vaut dix minutes : un réseau instable ne redemande pas à chaque coupure.
    @Test func laMemeReunionContinueSansRienNoter() async throws {
        let id = try await reunionADistanceFinie()
        await banc.passer(secondes: 40)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .visioReprise) }
        seance.continuer()
        // Les mêmes participants, prévenus au départ.
        #expect(seance.aDistance && seance.alerte == nil)
        // Une coupure d'un instant ne redemande rien.
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        await banc.passer(secondes: 10)
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        #expect(seance.etat == .enregistre(id))
        for etat in [EtatSeance.enregistre(id), .arretPropose(id, .visioReprise)] {
            await banc.passer(secondes: 500)
            await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
            await banc.passer(secondes: 40)
            await visio(.commencee(application: "us.zoom.xos")) { seance.etat == etat }
        }
        #expect(try fiche(id).incidents.isEmpty && banc.enregistreur.arrets == 0)
    }

    /// Les participants de la suivante n'étaient pas prévenus : le son s'arrête où elle commence, huit secondes avant d'être vue.
    @Test func laReunionSuivanteDansLaMemeApplicationNEstPasGardee() async throws {
        proposer()
        let id = try await reunionADistanceFinie()
        await banc.passer(secondes: 40)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .visioReprise) }
        banc.enregistreur.regler(Niveaux(duree: 3800))
        await seance.arreterEtRediger()
        #expect(try fiche(id).statut == .acceptee && fiche(id).duree == 3734 - 8)
        #expect(seance.etat == .proposee(application: "us.zoom.xos"))
    }

    /// Une page web prend le micro cinquante secondes : la question s'en va avec elle, rien ne s'arrête et rien n'est coupé.
    @Test func uneAutreVisioQuiLacheAvantLaMinuteNArreteRien() async throws {
        let id = try await reunionADistanceFinie()
        await banc.passer(secondes: 60)
        await visio(.commencee(application: "com.google.Chrome")) { seance.etat == .arretPropose(id, .autreVisio) }
        await banc.passer(secondes: 50)
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        await banc.passer(secondes: 400)
        #expect(banc.enregistreur.arrets == 0)
        // Elle revient plus tard : ses participants ne sont toujours pas prévenus.
        await visio(.commencee(application: "com.google.Chrome")) { seance.etat == .arretPropose(id, .autreVisio) }
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        await seance.arreterEtRediger()
        #expect(try fiche(id).duree == 3734)
    }

    /// L'écoute voit la première application reprendre le micro sans annoncer la fin de l'autre.
    @Test func laPremiereQuiReprendLeMicroRetireLaQuestionDeLAutre() async throws {
        let id = try #require(await banc.enregistrerADistance("us.zoom.xos"))
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.etat == .arretPropose(id, .autreVisio) }
        await banc.passer(secondes: 30)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .visioReprise) }
        await banc.passer(secondes: 1000)
        #expect(banc.enregistreur.arrets == 0)
    }

    /// Les participants de la seconde réunion n'ont pas été prévenus : rien ne continue en silence, sans réponse tout s'arrête, et
    /// leur minute n'est pas gardée.
    @Test func uneAutreVisioPoseLaQuestionPuisArrete() async throws {
        proposer()
        let id = try await reunionADistanceFinie(), application = "com.microsoft.teams2"
        await visio(.commencee(application: application)) { seance.etat == .arretPropose(id, .autreVisio) }
        banc.enregistreur.regler(Niveaux(duree: 3794))
        await banc.passer(secondes: 59)
        #expect(banc.enregistreur.arrets == 0)
        await banc.passer(secondes: 1)
        #expect(banc.enregistreur.arrets == 1)
        #expect(try fiche(id).statut == .acceptee && fiche(id).incidents.isEmpty && fiche(id).duree == 3734 - 8)
        // La nouvelle réunion est proposée à part, avec son propre rappel. Le message de l'arrêt vient ensuite.
        #expect(seance.etat == .proposee(application: application) && Panneau(seance) == .proposition(apres: seance.suite))
        seance.renoncer()
        #expect(seance.etat == .repos && banc.arretSeul == .autreVisio)
    }

    /// Seul le micro est enregistré : ses participants ne le sont pas, l'alerte suffit.
    @Test(arguments: [true, false]) func sansLeSonDuMacUneAutreVisioNeDemandeRien(finVue: Bool) async throws {
        banc.catalogue.regler { $0.essaiVisio = nil }
        let id = try #require(await banc.enregistrerADistance("us.zoom.xos"))
        if finVue { await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) } }
        let avant = seance.etat
        banc.ecoute.signaler(.commencee(application: "com.microsoft.teams2"))
        try await Task.sleep(for: .milliseconds(20))
        await banc.passer(secondes: 700)
        #expect(seance.visioEnCours && seance.etat == avant && banc.enregistreur.arrets == 0 && seance.alerte == .visioSansSon)
        if finVue { seance.continuer() }
        #expect(seance.aDistance != finVue)
    }

    /// Quelle que soit la façon d'arrêter, sans accord rien d'elle ne reste.
    @Test(arguments: ["répondre", "refuser", "quitter", "arrêt forcé"]) func sansAccordLAutreVisioNEstPasGardee(geste: String) async throws {
        let id = try await reunionADistanceFinie()
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.etat == .arretPropose(id, .autreVisio) }
        banc.enregistreur.regler(Niveaux(duree: 3780))
        switch geste {
        case "répondre": await seance.arreterEtRediger()
        case "refuser": seance.refuser()
        case "quitter": await seance.arreter()
        default: banc.enregistreur.signaler(.arretForce(.ecritureImpossible))
        }
        #expect(await banc.attendre { banc.catalogue[id]?.statut != .enregistrement })
        #expect(try fiche(id).duree == 3734 - 8)
    }

    /// Tant que ce son est encore là, la réunion ne part pas à la préparation.
    @Test func uneCoupeRefuseeRetientLaReunion() async throws {
        let id = try await reunionADistanceFinie()
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.etat == .arretPropose(id, .autreVisio) }
        banc.rangement.refuserDeSupprimer(.tout)
        await seance.arreterEtRediger()
        #expect(try fiche(id).statut == .enregistrement && banc.atelier.examinees.isEmpty && seance.suite == .nonRangee)
        banc.rangement.refuserDeSupprimer(nil)
        await banc.passer(secondes: 1)
        #expect(try fiche(id).duree == 3734 - 8 && banc.atelier.examinees == [id] && banc.catalogue.problemes.isEmpty)
    }

    /// L'accord en fait la réunion qu'on enregistre : sa fin se propose, et l'heure est notée.
    @Test func toutLeMondePrevenuContinueAvecLHeureNotee() async throws {
        let id = try await reunionADistanceFinie(), avant = Date.now
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.etat == .arretPropose(id, .autreVisio) }
        seance.continuer()
        await banc.passer(secondes: 1000)
        #expect(seance.etat == .enregistre(id) && seance.alerte == nil && banc.enregistreur.arrets == 0)
        let note = try #require(try fiche(id).incidents.first)
        #expect(try note.genre == .autreVisio && (avant...Date.now).contains(note.debut) && fiche(id).incidents.count == 1)
        await visio(.terminee) { seance.etat == .arretPropose(id, .visioTerminee) }
        await seance.arreterEtRediger()
        #expect(try fiche(id).duree == 3734)
    }

    @Test func quitterPendantLaQuestionNeProposeRien() async throws {
        proposer()
        let id = try await reunionADistanceFinie()
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.etat == .arretPropose(id, .autreVisio) }
        await seance.arreter()
        #expect(try seance.etat == .repos && fiche(id).statut == .acceptee)
    }

    // MARK: Autour d'une table

    /// Personne ne regarde le Mac : une question sans réponse arrêterait une vraie réunion.
    @Test func autourDUneTableAucuneApplicationNArreteNiNeCoupeRien() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.regler(Niveaux(moi: 0.5, duree: 181))
        // Deux applications l'une après l'autre, la première qui revient, puis plus rien.
        for application in ["us.zoom.xos", "com.microsoft.teams2", "us.zoom.xos"] {
            await visio(.commencee(application: application)) { seance.visioEnCours }
            await banc.passer(secondes: 400)
            #expect(seance.etat == .enregistre(id) && !seance.aDistance)
            await visio(.terminee) { !seance.visioEnCours }
            await banc.passer(secondes: 700)
            #expect(seance.etat == .enregistre(id) && banc.enregistreur.arrets == 0)
        }
        banc.enregistreur.regler(Niveaux(moi: 0.5, duree: 2300))
        await seance.arreterEtRediger()
        #expect(try fiche(id).duree == 2300 && fiche(id).incidents.isEmpty && fiche(id).visio == true)
    }

    /// Une page web tient le micro au clic, ou le prend peu après, puis le lâche. À trois minutes, c'est une réunion à distance.
    @Test(arguments: [true, false], [10, 179, 180]) func unePageWebNeFaitPasUneReunionADistance(auClic: Bool, secondes: Int) async throws {
        let page = EvenementVisio.commencee(application: "com.google.Chrome"), distance = secondes >= 180
        if auClic { await visio(page) { seance.visioEnCours } }
        let id = try #require(await banc.enregistrer())
        if !auClic {
            banc.enregistreur.regler(Niveaux(moi: 0.5, duree: 120))
            await visio(page) { seance.visioEnCours }
        }
        await banc.passer(secondes: secondes)
        #expect(try seance.aDistance == distance && fiche(id).visio == distance)
        await visio(.terminee) { !seance.visioEnCours }
        #expect(seance.etat == (distance ? .arretPropose(id, .visioTerminee) : .enregistre(id)))
        if !distance {
            await banc.passer(secondes: 4000)
            #expect(try seance.etat == .enregistre(id) && fiche(id).visio == false)
        }
    }

    /// Au début de la réunion, quelqu'un essaie de joindre un collègue : le micro est pris 20 ou 50 secondes, lâché, repris. L'écoute
    /// voit le début six secondes après, et la fin seize secondes après : elle compte dix secondes de trop à chaque fois.
    @Test(arguments: [(essais: 6, tenu: 20, lache: 20), (3, 50, 20), (3, 50, 40), (12, 20, 20)])
    func seulLeTempsOuLeMicroEstTenuCompte(essais: Int, tenu: Int, lache: Int) async throws {
        let id = try #require(await banc.enregistrer()), teams = EvenementVisio.commencee(application: "com.microsoft.teams2")
        parler(20)
        for _ in 0..<essais {
            await visio(teams) { seance.visioEnCours }
            await banc.passer(secondes: tenu - 6 + 16)
            await visio(.terminee) { !seance.visioEnCours }
            await banc.passer(secondes: lache - 16 + 6)
        }
        // Douze essais de vingt secondes font quatre minutes en tout.
        let distance = essais * tenu >= 180
        #expect(try seance.aDistance == distance && fiche(id).visio == distance)
        #expect(seance.etat == (distance ? .arretPropose(id, .visioTerminee) : .enregistre(id)))
        await banc.passer(secondes: 80 * 60)
        #expect(seance.enCours == id && banc.enregistreur.arrets == 0 && !seance.aDistance)
    }

    /// Deux applications d'une minute et demie n'en font pas une de trois minutes.
    @Test func chaqueApplicationASonPropreCompte() async throws {
        let id = try #require(await banc.enregistrer())
        parler(20)
        for application in ["us.zoom.xos", "com.microsoft.teams2"] {
            await visio(.commencee(application: application)) { seance.visioEnCours }
            // Rien à l'écran ne dit que la seconde a remplacé la première.
            try await Task.sleep(for: .milliseconds(20))
            await banc.passer(secondes: 100)
        }
        await visio(.terminee) { !seance.visioEnCours }
        #expect(try seance.etat == .enregistre(id) && fiche(id).visio == false)
    }

    /// Arrivée après trois minutes, une application n'est pas la réunion, même si elle dure.
    @Test(arguments: [180.0, 181]) func laPremiereVisioDecideDansLesTroisPremieresMinutes(duree: Double) async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.regler(Niveaux(duree: duree))
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        await banc.passer(secondes: 600)
        #expect(seance.etat == .enregistre(id) && seance.aDistance == (duree <= 180))
        await visio(.terminee) { !seance.visioEnCours }
        #expect(seance.etat == (duree <= 180 ? .arretPropose(id, .visioTerminee) : .enregistre(id)))
    }

    /// Le bouton est cliqué, l'enregistreur n'a encore rien écrit.
    @Test func uneVisioPendantLeDemarrageCompteAussi() async throws {
        banc.enregistreur.regler(Niveaux())
        seance.demander(suiteDe: nil)
        await seance.confirmer()
        await visio(.commencee(application: "us.zoom.xos")) { seance.visioEnCours }
        banc.enregistreur.signaler(.demarre)
        #expect(await banc.attendre { seance.enCours != nil })
        await banc.passer(secondes: 180)
        #expect(try seance.aDistance && fiche(seance.enCours).visio == true)
    }

    /// Ce qui vaut pour une réunion ne vaut pas pour la suivante : ni la distance, ni l'heure du clic sur « Arrêter ».
    @Test func chaqueEnregistrementDecideASonTour() async throws {
        _ = try #require(await banc.enregistrerADistance())
        seance.demanderArret()
        await visio(.terminee) { !seance.visioEnCours }
        await seance.arreterEtRediger()
        let suivante = try #require(await banc.enregistrer())
        await banc.passer(secondes: 700)
        #expect(!seance.aDistance)
        seance.demanderArret()
        await banc.passer(secondes: 1)
        #expect(seance.etat == .arretPropose(suivante, .clic))
    }

    /// Une réunion coupée pendant une visio, puis continuée autour d'une table, en a quand même eu une.
    @Test(arguments: [true, false]) func laSuiteNOubliePasLaVisio(avant: Bool) async throws {
        var coupee = Exemples.interrompue
        coupee.visio = avant
        let banc = Banc(reunions: [coupee])
        await banc.enregistrer(suiteDe: coupee.id)
        await banc.passer(secondes: 200)
        #expect(banc.catalogue[coupee.id]?.visio == avant)
        await banc.seance.arreterEtRediger()

        let suivant = Banc(reunions: [coupee])
        await suivant.commencerUneVisio()
        await suivant.enregistrer(suiteDe: coupee.id)
        await suivant.passer(secondes: 180)
        #expect(suivant.catalogue[coupee.id]?.visio == true)
    }

    // MARK: Silence et arrêt sans réponse

    /// Quelqu'un parle au micro ou dans le son du Mac.
    private func parler(_ duree: Double) { banc.enregistreur.regler(Niveaux(moi: 0.5, duree: duree)) }

    /// Le silence avance comme sur un vrai Mac, à partir de la seconde donnée.
    private func seTaire(de debut: Int, a fin: Int) async {
        for s in debut...fin {
            banc.enregistreur.regler(Niveaux(duree: 4000 + Double(s), silence: Double(s)))
            await banc.passer(secondes: 1)
        }
    }

    @Test func cinqMinutesSansParolePosentLaQuestionUneVoixLaRetire() async throws {
        let id = try #require(await banc.enregistrer())
        await seTaire(de: 1, a: 299)
        #expect(seance.etat == .enregistre(id))
        await seTaire(de: 300, a: 300)
        #expect(seance.etat == .arretPropose(id, .silence))
        parler(4301)
        await banc.passer(secondes: 1)
        #expect(seance.etat == .enregistre(id))
    }

    /// Une pause café de vingt-cinq minutes ne coupe pas la réunion. Une salle vide depuis une demi-heure, si.
    @Test func leSilenceArreteApresTrenteMinutes() async throws {
        let id = try #require(await banc.enregistrer())
        await seTaire(de: 1, a: 1500)
        #expect(seance.etat == .arretPropose(id, .silence))
        parler(5501)
        await banc.passer(secondes: 60)
        #expect(seance.etat == .enregistre(id))
        await seTaire(de: 1, a: 1799)
        #expect(banc.enregistreur.arrets == 0)
        let avant = Date.now
        await seTaire(de: 1800, a: 1800)
        #expect(try banc.enregistreur.arrets == 1 && fiche(id).statut == .acceptee && banc.atelier.examinees == [id])
        guard case .arretDeSecours(id, .silence, let heure)? = seance.suite else {
            Issue.record("Suite : \(String(describing: seance.suite))")
            return
        }
        #expect((avant...Date.now).contains(heure))
    }

    /// Elle n'a jamais entendu personne : l'heure et la raison de l'arrêt passent avant « Aucune parole entendue ».
    @Test func uneDemiHeureSansAucuneParoleDitPourquoiElleSArrete() async throws {
        _ = try #require(await banc.enregistrer())
        for s in 1...1800 {
            banc.enregistreur.regler(Niveaux(duree: Double(s), silence: Double(s)))
            await banc.passer(secondes: 1)
        }
        #expect(banc.arretSeul == .silence)
    }

    /// « Continuer » vaut une parole : la question revient cinq minutes après le clic, l'arrêt une demi-heure après.
    @Test func continuerRemetLeSilenceAZero() async throws {
        let id = try #require(await banc.enregistrer())
        await seTaire(de: 1, a: 1740)
        seance.continuer()
        #expect(seance.etat == .enregistre(id) && seance.silence == 0)
        await seTaire(de: 1741, a: 1740 + 299)
        #expect(seance.etat == .enregistre(id))
        await seTaire(de: 1740 + 300, a: 1740 + 1799)
        #expect(seance.etat == .arretPropose(id, .silence) && seance.silence == 1799 && banc.enregistreur.arrets == 0)
        await seTaire(de: 1740 + 1800, a: 1740 + 1800)
        #expect(banc.arretSeul == .silence)
    }

    /// L'application n'entend plus la salle, et ne sait pas si l'on parle : l'alerte du micro et son bouton restent. Rien n'est perdu
    /// à s'arrêter après une demi-heure.
    @Test(arguments: [EvenementCapture.microAbsent, .pisteMuette(.moi, silence: 10)], [true, false])
    func sansMicroLaQuestionDuSilenceNeRemplacePasLAlerte(panne: EvenementCapture, dejaPosee: Bool) async throws {
        let id = try #require(await banc.enregistrer()), alerte: Alerte = panne == .microAbsent ? .microAbsent : .microMuet
        if dejaPosee {
            await seTaire(de: 1, a: 300)
            #expect(seance.etat == .arretPropose(id, .silence))
        }
        await signaler(panne) { seance.alerte == alerte }
        await seTaire(de: 301, a: 1799)
        #expect(seance.etat == .enregistre(id) && seance.alerte == alerte && banc.enregistreur.arrets == 0)
        await seTaire(de: 1800, a: 1800)
        #expect(banc.arretSeul == .microEnPanne)
    }

    /// Le micro revient : la question redevient possible.
    @Test func leMicroRevenuRendLaQuestionDuSilence() async throws {
        let id = try #require(await banc.enregistrer())
        await signaler(.microAbsent) { seance.alerte == .microAbsent }
        await seTaire(de: 1, a: 400)
        await signaler(.micro(banc.enregistreur.micros()[0])) { seance.alerte == nil }
        await seTaire(de: 401, a: 401)
        #expect(seance.etat == .arretPropose(id, .silence))
    }

    /// Un Mac oublié n'enregistre pas toute la nuit, même si des collègues parlent au loin, et quelle que soit la question.
    @Test(arguments: [true, false]) func huitHeuresArretentLEnregistrement(question: Bool) async throws {
        let id = try #require(await banc.enregistrer())
        if question { seance.demanderArret() }
        parler(28_799)
        await banc.passer(secondes: 1)
        #expect(seance.enCours == id)
        parler(28_800)
        await banc.passer(secondes: 1)
        #expect(try banc.arretSeul == .dureeMaximale && fiche(id).duree == 28_800 && fiche(id).statut == .acceptee)
    }

    /// « Arrêter » cliqué, puis aucune réponse : dix minutes après le clic, même si l'on parle, et quoi que fassent les applications.
    /// La personne est peut-être déjà dans son appel suivant.
    @Test(arguments: [
        "rien autour d'une table", "un appel commence autour d'une table", "l'appel continue", "l'appel finit",
        "la même application reprend", "une autre réunion passe", "une autre réunion passe, puis la première reprend",
    ])
    func arreterSansReponseArreteDixMinutesApresLeClic(ensuite: String) async throws {
        let teams = EvenementVisio.commencee(application: "com.microsoft.teams2"), zoom = EvenementVisio.commencee(application: "us.zoom.xos")
        let id = try #require(ensuite.hasSuffix("table") ? await banc.enregistrer() : await banc.enregistrerADistance())
        parler(4000)
        seance.demanderArret()
        await banc.passer(secondes: 120)
        var reste = 479
        switch ensuite {
        case "un appel commence autour d'une table": await visio(teams) { seance.alerte == .visioAPrevenir }
        case "l'appel finit": await visio(.terminee) { !seance.visioEnCours }
        case "la même application reprend":
            await visio(.terminee) { !seance.visioEnCours }
            await banc.passer(secondes: 40)
            reste -= 40
            await visio(teams) { seance.visioEnCours }
        case "une autre réunion passe", "une autre réunion passe, puis la première reprend":
            await visio(zoom) { seance.etat == .arretPropose(id, .autreVisio) }
            await banc.passer(secondes: 40)
            reste -= 40
            await visio(ensuite.hasSuffix("reprend") ? teams : .terminee) { seance.etat != .arretPropose(id, .autreVisio) }
        default: break
        }
        await banc.passer(secondes: reste)
        #expect(seance.etat == .arretPropose(id, .clic) && banc.enregistreur.arrets == 0)
        await banc.passer(secondes: 1)
        #expect(try banc.arretSeul == .clic && fiche(id).statut == .acceptee && fiche(id).duree == 4000)
    }

    /// Un clic auquel la personne a répondu ne compte plus : le suivant a ses dix minutes.
    @Test func unSecondClicSurArreterASesDixMinutes() async throws {
        let id = try #require(await banc.enregistrer())
        parler(4000)
        for secondes in [500, 599] {
            seance.demanderArret()
            await banc.passer(secondes: secondes)
            #expect(seance.etat == .arretPropose(id, .clic))
            seance.continuer()
            await banc.passer(secondes: 60)
        }
        #expect(seance.etat == .enregistre(id) && banc.enregistreur.arrets == 0)
    }

    /// « C'est la même réunion » vaut encore quand une autre application passe : la coupure d'un instant ne répond pas à « Arrêter ».
    @Test func unRetourAttenduRendLaQuestionDuClic() async throws {
        let id = try await reunionADistanceFinie()
        await banc.passer(secondes: 40)
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .visioReprise) }
        seance.continuer()
        seance.demanderArret()
        await visio(.commencee(application: "com.microsoft.teams2")) { seance.etat == .arretPropose(id, .autreVisio) }
        await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .clic) }
    }

    @Test func sansQuestionAucunArretSeul() async throws {
        let id = try #require(await banc.enregistrer())
        await banc.passer(secondes: 5000)
        #expect(seance.etat == .enregistre(id) && banc.enregistreur.arrets == 0)
    }

    // MARK: Le Mac s'endort

    /// Le Mac s'endort à la seconde 2700. Le premier son du réveil arrive deux secondes plus tard.
    private func dormir(_ secondes: Double, silence: Double = 0, jusqua condition: () -> Bool) async -> Date {
        banc.enregistreur.regler(Niveaux(duree: 2700, silence: silence))
        await banc.passer(secondes: 1)
        let reveil = Date.now, debut = reveil - secondes
        banc.enregistreur.regler(Niveaux(duree: 2702))
        await signaler(.veille(debut: debut, fin: reveil), condition)
        return debut
    }

    /// Fermer son Mac est le geste de fin de réunion : rouvert plus tard, il ne se remet pas à enregistrer.
    @Test func uneLongueVeilleFinitLEnregistrementLaOuLeMacSEstEndormi() async throws {
        let id = try #require(await banc.enregistrer())
        let debut = await dormir(601) { seance.suite != nil }
        #expect(seance.suite == .coupee(id, endormiLe: debut) && seance.etat == .repos && banc.enregistreur.arrets == 1)
        #expect(try fiche(id).statut == .interrompue && fiche(id).duree == 2700 && fiche(id).incidents.isEmpty)
        #expect(banc.atelier.examinees.isEmpty)
        // Les deux boutons de la carte.
        seance.demander(suiteDe: id)
        #expect(seance.etat == .rappel(suiteDe: id))
        seance.renoncer()
        seance.garder(id)
        #expect(try fiche(id).statut == .acceptee && banc.atelier.examinees == [id])
    }

    @Test func uneVeilleDeDixMinutesOuMoinsGardeLaSuite() async throws {
        let id = try #require(await banc.enregistrer())
        let debut = await dormir(600) { banc.catalogue[id]?.incidents.isEmpty == false }
        let incident = try #require(try fiche(id).incidents.first)
        #expect(incident.genre == .veille && incident.debut == debut && incident.fin != nil)
        await banc.passer(secondes: 60)
        #expect(seance.etat == .enregistre(id) && banc.enregistreur.arrets == 0)
    }

    /// Deux sommeils de huit minutes. Personne n'a parlé entre les deux : c'est le même, quelle que soit la durée du réveil. Quelqu'un
    /// a parlé : ce sont deux petits, et la suite est enregistrée.
    @Test(arguments: [5, 50, 1200], [true, false])
    func deuxSommeilsNeSAdditionnentQueSiPersonneNAParle(eveille: Int, parole: Bool) async throws {
        let id = try #require(await banc.enregistrer())
        let debut = await dormir(480) { banc.catalogue[id]?.incidents.isEmpty == false }
        for s in 1...eveille {
            banc.enregistreur.regler(Niveaux(moi: 0.6, duree: 2702 + Double(s), silence: parole ? 1 : 2 + Double(s)))
            await banc.passer(secondes: 1)
        }
        let second = debut + 480 + Double(eveille)
        await signaler(.veille(debut: second, fin: second + 480)) { parole ? banc.catalogue[id]?.incidents.count == 2 : seance.suite != nil }
        if parole {
            #expect(seance.enCours == id && banc.enregistreur.arrets == 0)
        } else {
            #expect(try seance.suite == .coupee(id, endormiLe: debut) && fiche(id).duree == 2700 && fiche(id).incidents.isEmpty)
        }
    }

    /// Une date relue du disque a perdu ses dernières décimales : ce qui suit la fin du son se reconnaît à sa place, dans une suite
    /// aussi. Ce qui la précède reste.
    @Test(arguments: [-0.001, 0, 0.001]) func leReveilNeLaissePasDeLigneApresLaFin(ecart: Double) async throws {
        let banc = Banc(reunions: [Exemples.interrompue]), id = Exemples.interrompue.id
        await banc.enregistrer(suiteDe: id)
        banc.enregistreur.regler(Niveaux(duree: 60))
        banc.seance.noterUneArrivee()
        banc.enregistreur.regler(Niveaux(duree: 2700))
        await banc.passer(secondes: 1)
        let debut = Date.now
        banc.enregistreur.signaler(.veille(debut: debut, fin: debut + 480))
        #expect(await banc.attendre { banc.catalogue[id]?.incidents.last?.genre == .veille })
        banc.catalogue.modifier(id) { r in
            let ligne = r.incidents.removeLast()
            r.incidents.append(Incident(.veille, debut: ligne.debut + ecart, fin: ligne.fin, position: ligne.position))
        }
        banc.enregistreur.regler(Niveaux(duree: 2705, silence: 5))
        await banc.passer(secondes: 5)
        banc.enregistreur.signaler(.veille(debut: debut + 485, fin: debut + 965))
        #expect(await banc.attendre { banc.seance.suite == .coupee(id, endormiLe: debut) })
        #expect(banc.catalogue[id]?.incidents.map(\.genre) == [.coupure, .rappel])
    }

    /// Personne ne répondra plus à la question : même fin, et sans accord rien de l'autre réunion ne reste.
    @Test(arguments: [CauseArret.clic, .silence, .visioTerminee, .autreVisio, .visioReprise])
    func uneLongueVeillePendantUneQuestion(cause: CauseArret) async throws {
        proposer()
        let id = try #require(cause == .clic || cause == .silence ? await banc.enregistrer() : await banc.enregistrerADistance())
        switch cause {
        case .clic: seance.demanderArret()
        case .silence:
            banc.enregistreur.regler(Niveaux(duree: 900, silence: 300))
            await banc.passer(secondes: 1)
        case .visioTerminee: await visio(.terminee) { !seance.visioEnCours }
        case .autreVisio:
            banc.enregistreur.regler(Niveaux(duree: 2650))
            await visio(.commencee(application: "us.zoom.xos")) { seance.etat == .arretPropose(id, .autreVisio) }
        case .visioReprise:
            await visio(.terminee) { !seance.visioEnCours }
            await banc.passer(secondes: 40)
            await visio(.commencee(application: "com.microsoft.teams2")) { seance.etat == .arretPropose(id, .visioReprise) }
        }
        #expect(seance.etat == .arretPropose(id, cause))
        let debut = await dormir(3 * 3600, silence: cause == .silence ? 400 : 0) { seance.suite != nil }
        #expect(seance.etat == .repos && seance.suite == .coupee(id, endormiLe: debut))
        #expect(try fiche(id).duree == (cause == .autreVisio ? 2650 - 18 : 2700))
    }

    /// Une veille courte ne répond pas à la place de la personne, et ne compte pas dans son délai.
    @Test func uneQuestionAttendLeReveil() async throws {
        let id = try #require(await banc.enregistrer())
        seance.demanderArret()
        _ = await dormir(480) { banc.catalogue[id]?.incidents.isEmpty == false }
        await banc.passer(secondes: 598)
        #expect(seance.etat == .arretPropose(id, .clic) && banc.enregistreur.arrets == 0)
        await banc.passer(secondes: 1)
        #expect(banc.enregistreur.arrets == 1)
    }

    // MARK: Arrêt

    @Test func lArretRangeLaDureePuisLancePreparation() async throws {
        let id = try #require(await banc.enregistrer())
        seance.demanderArret()
        await seance.arreterEtRediger()
        let r = try fiche(id)
        #expect(r.statut == .acceptee && r.duree == 3734 && r.versionVoulue == 1)
        #expect(banc.atelier.examinees == [id] && seance.suite == .enPreparation(id))
        await banc.passer(secondes: 5)
        #expect(seance.suite == nil)
    }

    @Test func quitterArreteEtGardeLeSon() async throws {
        let id = try #require(await banc.enregistrer())
        await seance.arreter()
        #expect(try fiche(id).statut == .acceptee && banc.enregistreur.arrets == 1 && seance.etat == .repos)
    }

    @Test func quitterPendantUnArretAttendQueLeSonSoitSauf() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.retenirLArret()
        seance.demanderArret()
        let premier = Task { await seance.arreterEtRediger() }
        #expect(await banc.attendre { seance.arretEnCours })
        let second = Task { await seance.arreter() }
        banc.enregistreur.lacher()
        await second.value
        #expect(try fiche(id).statut == .acceptee && banc.enregistreur.arrets == 1)
        await premier.value
    }

    @Test func uneReunionTropCourteGardeLaTranscriptionSeule() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.regler(Niveaux(duree: 59))
        await seance.arreterEtRediger()
        #expect(seance.suite == .tropCourte(id) && banc.atelier.examinees.isEmpty)
        // Déjà vrai sans réponse : fermer l'application ici ne lance pas de compte rendu.
        #expect(try fiche(id).versionVoulue == 0 && fiche(id).statut == .acceptee)
        seance.garderLaTranscriptionSeule(id)
        #expect(banc.atelier.examinees == [id] && seance.suite == nil)
    }

    /// Un micro très faible peut tromper l'enregistreur : le son est gardé et préparé, la personne est prévenue.
    @Test func unEnregistrementSilencieuxEstGardeEtPrepare() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.regler(Niveaux(duree: 300, silence: 300))
        await seance.arreterEtRediger()
        #expect(banc.atelier.examinees == [id])
        #expect(try fiche(id).sonSupprimeLe == nil && fiche(id).versionVoulue == 1)
        await banc.passer(secondes: 60)
        #expect(seance.suite == .sansParole(id))
    }

    @Test func uneVoixAuDebutSuffitPourNePasParlerDeSilence() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.regler(Niveaux(duree: 300, silence: 290))
        await seance.arreterEtRediger()
        #expect(seance.suite == .enPreparation(id))
    }

    @Test func uneReunionSupprimeeAilleursNeLaisseAucunMessage() async throws {
        let id = try #require(await banc.enregistrer())
        seance.demanderArret()
        await banc.passer(secondes: 600)
        #expect(banc.arretSeul == .clic)
        banc.catalogue.supprimer(id)
        #expect(seance.suite == nil && Panneau(seance) == nil)
    }

    @Test func unArretInvolontaireLaisseLeChoix() async throws {
        let id = try #require(await banc.enregistrer())
        await signaler(.arretForce(.ecritureImpossible)) { seance.suite == .coupee(id) }
        #expect(try fiche(id).statut == .interrompue && fiche(id).duree == 3734 && banc.atelier.examinees.isEmpty)
        seance.garder(id)
        #expect(try fiche(id).statut == .acceptee && banc.atelier.examinees == [id])
    }

    @Test func unFluxQuiFinitSeulNePasseJamaisPourUnEnregistrement() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.disparaitre()
        #expect(await banc.attendre { seance.suite == .coupee(id) })
        #expect(seance.etat == .repos)
    }

    @Test func unDisquePleinPasseALaPreparation() async throws {
        let id = try #require(await banc.enregistrer())
        await signaler(.arretForce(.disquePlein)) { seance.suite == .disquePlein(id) }
        #expect(try fiche(id).statut == .acceptee && banc.atelier.examinees == [id])
    }

    // MARK: Refus

    @Test func unRefusArreteAvantDePoserLaQuestion() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.retenirLArret()
        seance.refuser()
        #expect(await banc.attendre { seance.arretEnCours })
        try await Task.sleep(for: .milliseconds(20))
        #expect(seance.etat == .enregistre(id) && banc.enregistreur.arrets == 0)
        banc.enregistreur.lacher()
        #expect(await banc.attendre { seance.etat == .refus(id) })
        #expect(banc.enregistreur.arrets == 1 && banc.atelier.examinees.isEmpty)
        #expect(try fiche(id).statut == .refusee && fiche(id).duree == 3734)
    }

    private func refuser() async throws -> UUID {
        let id = try #require(await banc.enregistrer())
        seance.refuser()
        #expect(await banc.attendre { seance.etat == .refus(id) })
        return id
    }

    @Test func toutSupprimerApresUnRefus() async throws {
        let id = try await refuser()
        seance.toutSupprimer(id)
        #expect(banc.catalogue[id] == nil && seance.etat == .repos && seance.suite == .supprimee)
        #expect(banc.atelier.examinees.isEmpty)
    }

    @Test func uneSuppressionRefuseeResteAfficheeSansBloquerLaSuite() async throws {
        let id = try await refuser()
        banc.rangement.refuserDeSupprimer(.tout)
        seance.toutSupprimer(id)
        await banc.passer(secondes: 60)
        #expect(seance.suite == .suppressionRefusee(id) && banc.atelier.examinees.isEmpty)
        #expect(try fiche(id).statut == .aSupprimer)
        // La question a sa réponse : une autre réunion peut s'enregistrer.
        #expect(await banc.enregistrer() != nil)
        await seance.arreterEtRediger()

        banc.rangement.refuserDeSupprimer(nil)
        seance.toutSupprimer(id)
        #expect(banc.catalogue[id] == nil && seance.suite == .supprimee)
    }

    @Test func uneSuppressionReussieAilleursFermeLeMessage() async throws {
        let id = try await refuser()
        banc.rangement.refuserDeSupprimer(.tout)
        seance.toutSupprimer(id)
        banc.rangement.refuserDeSupprimer(nil)
        banc.catalogue.reessayer()
        #expect(banc.catalogue[id] == nil && seance.suite == nil)
    }

    @Test func garderCeQuiPrecedeLeRefus() async throws {
        let id = try await refuser()
        seance.garder(id)
        #expect(try fiche(id).statut == .acceptee && banc.atelier.examinees == [id] && seance.suite == .enPreparation(id))
    }

    @Test func laQuestionDuRefusRevientALaReouverture() async {
        var refusee = Exemples.prete
        refusee.statut = .refusee
        let suivant = Banc(reunions: [refusee, Exemples.enPreparation])
        #expect(suivant.seance.etat == .refus(refusee.id))
        // La purge, ou la fenêtre principale, peut répondre à la place de la personne.
        suivant.catalogue.supprimer(refusee.id)
        #expect(suivant.seance.etat == .repos && Panneau(suivant.seance) == nil)
    }

    @Test func unRefusPendantUnArretLEmporte() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.retenirLArret()
        seance.demanderArret()
        let arret = Task { await seance.arreterEtRediger() }
        #expect(await banc.attendre { seance.arretEnCours })
        seance.refuser()
        try await Task.sleep(for: .milliseconds(20))
        banc.enregistreur.lacher()
        await arret.value
        #expect(seance.etat == .refus(id) && banc.atelier.examinees.isEmpty)
        #expect(try fiche(id).statut == .refusee)
    }

    // MARK: Disque plein au moment de ranger

    /// Sans la durée, une heure de réunion passerait pour trop courte, avec un bouton pour la supprimer.
    @Test func unArretQueLeDisqueRefuseDEcrireEstRetente() async throws {
        let id = try #require(await banc.enregistrer())
        banc.rangement.simulerDisquePlein(true)
        await seance.arreterEtRediger()
        #expect(seance.suite != .tropCourte(id) && banc.atelier.examinees.isEmpty)
        await banc.passer(secondes: 30)
        #expect(banc.atelier.examinees.isEmpty)
        banc.rangement.simulerDisquePlein(false)
        await banc.passer(secondes: 1)
        #expect(try fiche(id).statut == .acceptee && fiche(id).duree == 3734)
        #expect(banc.atelier.examinees == [id] && seance.suite == .enPreparation(id))
    }

    /// Le dossier des réunions manquait à l'arrêt : l'enregistreur n'a pas pu lire la durée, et tout le son est revenu avec lui.
    @Test func laDureeSeRelitQuandLeSonRevient() async throws {
        let id = try #require(await banc.enregistrer()), dossier = banc.rangement.dossier(id)
        defer { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
        banc.rangement.simulerDisquePlein(true)
        banc.enregistreur.regler(Niveaux(duree: 0))
        await seance.arreterEtRediger()
        try Disque.ecrire(FormatSon.enTete + Data(count: 94 * FormatSon.octetsParSeconde), dossier.url(.son(.autres, prise: 1)))
        banc.rangement.simulerDisquePlein(false)
        await banc.passer(secondes: 1)
        #expect(try fiche(id).duree == 94 && fiche(id).versionVoulue == 1 && banc.atelier.examinees == [id])
    }

    /// Un rappel ou une proposition à l'écran ne retient pas ce qui attendait, et n'en est pas raccourci.
    @Test(arguments: [true, false]) func ceQuiAttendSEcritDerriereUnAutrePanneau(proposition: Bool) async throws {
        proposer()
        let id = try #require(await banc.enregistrer())
        banc.rangement.simulerDisquePlein(true)
        await seance.arreterEtRediger()
        if proposition {
            await visio(.commencee(application: "us.zoom.xos")) { seance.etat != .repos }
        } else {
            seance.demander(suiteDe: nil)
        }
        let etat = seance.etat
        banc.rangement.simulerDisquePlein(false)
        await banc.passer(secondes: 1)
        #expect(try fiche(id).statut == .acceptee && fiche(id).duree == 3734)
        await banc.passer(secondes: 30)
        #expect(seance.etat == etat && etat != .repos)
    }

    /// L'application peut disparaître entre le clic et l'arrêt du son : le refus est déjà dans la fiche.
    @Test func leRefusEstEcritAvantLArretDuSon() async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.retenirLArret()
        seance.refuser()
        #expect(try fiche(id).refuseLe != nil && fiche(id).statut == .enregistrement && banc.enregistreur.arrets == 0)
        #expect(await banc.attendre { seance.arretEnCours })
        banc.enregistreur.lacher()
        #expect(await banc.attendre { seance.etat == .refus(id) })
        #expect(try fiche(id).statut == .refusee)
    }

    /// Dernière occasion : plus aucun essai n'aura lieu une fois l'application fermée.
    @Test(arguments: [false, true]) func quitterRangeCeQuiAttendaitDeLaPlace(refus: Bool) async throws {
        let id = try #require(await banc.enregistrer())
        banc.rangement.simulerDisquePlein(true)
        if refus { seance.refuser() } else { await seance.arreterEtRediger() }
        #expect(await banc.attendre { seance.enCours == nil && !seance.arretEnCours })
        #expect(try fiche(id).statut == .enregistrement)
        banc.rangement.simulerDisquePlein(false)
        await seance.arreter()
        #expect(try fiche(id).statut == (refus ? .refusee : .acceptee) && fiche(id).duree == 3734)
        #expect(try (fiche(id).refuseLe != nil) == refus)
    }

    /// Un refus perdu ici serait pris pour une coupure au lancement suivant, puis préparé.
    @Test func unRefusQueLeDisqueRefuseDEcrireEstRetente() async throws {
        let id = try #require(await banc.enregistrer())
        banc.rangement.simulerDisquePlein(true)
        seance.refuser()
        #expect(await banc.attendre { seance.etat == .refus(id) })
        // Garder n'est pas possible sans place : la question reste.
        seance.garder(id)
        #expect(seance.etat == .refus(id) && banc.atelier.examinees.isEmpty)
        banc.rangement.simulerDisquePlein(false)
        await banc.passer(secondes: 1)
        #expect(try fiche(id).statut == .refusee && fiche(id).duree == 3734 && seance.etat == .refus(id))
        seance.garder(id)
        #expect(banc.atelier.examinees == [id] && seance.suite == .enPreparation(id))
    }

    /// La demande de suppression ne doit pas être remplacée par la fin de l'enregistrement, qui attendait de la place.
    @Test func supprimerPendantLAttenteLEmporte() async throws {
        let id = try #require(await banc.enregistrer())
        banc.rangement.simulerDisquePlein(true)
        await seance.arreterEtRediger()
        banc.rangement.refuserDeSupprimer(.tout)
        banc.catalogue.supprimer(id)
        banc.rangement.simulerDisquePlein(false)
        await banc.passer(secondes: 2)
        #expect(try fiche(id).statut == .aSupprimer && banc.atelier.examinees.isEmpty)
    }

    @Test func laReunionSuivanteNeFaitPasOublierLaFinDeLaPrecedente() async throws {
        let id = try #require(await banc.enregistrer())
        banc.rangement.simulerDisquePlein(true)
        await seance.arreterEtRediger()
        seance.demander(suiteDe: nil)
        // La personne libère de la place, puis enregistre aussitôt.
        banc.rangement.simulerDisquePlein(false)
        await seance.confirmer()
        #expect(try fiche(id).statut == .acceptee && fiche(id).duree == 3734)
        #expect(banc.enregistreur.demarrages.count == 2)
    }

    // MARK: Suite d'une réunion coupée

    @Test func laSuiteDevientUneNouvellePrise() async throws {
        let avant = Exemples.interrompue, banc = Banc(reunions: [avant])
        await banc.enregistrer(suiteDe: avant.id)
        var r = try #require(banc.catalogue[avant.id])
        #expect(r.statut == .enregistrement && r.prises.map(\.numero) == [1, 2] && banc.catalogue.reunions.count == 1)
        #expect(banc.enregistreur.demarrages.map(\.prise) == [2])
        let trou = try #require(r.incidents.first)
        #expect(trou.genre == .coupure && trou.debut == avant.fin && trou.fin == r.prises[1].debut && trou.position == 1921)
        await banc.seance.arreterEtRediger()
        r = try #require(banc.catalogue[avant.id])
        #expect(r.duree == 1920 + 3734 && r.statut == .acceptee)
    }

    /// Supprimée depuis la liste pendant que le rappel était ouvert : elle ne doit pas revenir.
    @Test func laSuiteDUneReunionSupprimeeEstUneAutreReunion() async throws {
        let banc = Banc(reunions: [Exemples.interrompue])
        banc.seance.demander(suiteDe: Exemples.interrompue.id)
        banc.catalogue.supprimer(Exemples.interrompue.id)
        #expect(banc.seance.etat == .rappel(suiteDe: nil))
        await banc.seance.confirmer()
        #expect(banc.catalogue.reunions.count == 1 && banc.catalogue[Exemples.interrompue.id] == nil)
        #expect(banc.enregistreur.demarrages.map(\.prise) == [1])
    }

    @Test func uneSuiteQuiNeDemarrePasRendLaReunionIntacte() async {
        let avant = Exemples.interrompue, banc = Banc(reunions: [avant])
        banc.enregistreur.refuserDeDemarrer(.aucunMicro)
        banc.seance.demander(suiteDe: avant.id)
        await banc.seance.confirmer()
        #expect(banc.catalogue[avant.id] == avant && banc.seance.etat == .rappel(suiteDe: avant.id))
    }

    /// L'enregistreur refuse d'écraser un fichier : sans cela, plus aucun essai ne pourrait réussir.
    @Test func uneSuiteRateeQuiLaisseUnFichierPasseAuNumeroSuivant() async throws {
        let avant = Exemples.interrompue, banc = Banc(reunions: [avant])
        defer { try? FileManager.default.removeItem(at: banc.rangement.dossier(avant.id).url.deletingLastPathComponent()) }
        banc.enregistreur.laisserUnFichier()
        banc.enregistreur.refuserDeDemarrer(.aucunMicro)
        banc.seance.demander(suiteDe: avant.id)
        await banc.seance.confirmer()
        banc.enregistreur.refuserDeDemarrer(nil)
        await banc.enregistrer(suiteDe: avant.id)
        let r = try #require(banc.catalogue[avant.id])
        #expect(banc.enregistreur.demarrages.map(\.prise) == [2, 3] && r.prises.map(\.numero) == [1, 2, 3])
    }

    @Test func seuleUneReunionInterrompueSeContinue() {
        let banc = Banc(reunions: [Exemples.prete])
        banc.seance.demander(suiteDe: Exemples.prete.id)
        #expect(banc.seance.etat == .repos)
    }

    // MARK: Horloge

    @Test func leTempsAvanceUneFoisParSeconde() async {
        let banc = Banc(battement: .seconds(1)), debut = ContinuousClock.now
        await banc.enregistrer()
        #expect(await banc.attendre { banc.seance.duree == 3734 })
        #expect(ContinuousClock.now - debut >= .seconds(1))
    }

    /// Le temps s'arrête quand plus rien ne l'attend : il doit repartir à chaque nouvelle proposition.
    @Test func lHorlogeRepartApresUnRepos() async {
        let banc = Banc(reglages: Banc.quiPropose, battement: .milliseconds(1))
        for _ in 0..<2 {
            banc.ecoute.signaler(.commencee(application: "us.zoom.xos"))
            #expect(await banc.attendre { Panneau(banc.seance) == .proposition(apres: nil) })
            #expect(await banc.attendre { Panneau(banc.seance) == nil })
            banc.ecoute.signaler(.terminee)
            #expect(await banc.attendre { !banc.seance.visioEnCours })
        }
    }

    // MARK: Incidents

    @Test func lesIncidentsEntrentDansLaFiche() async throws {
        let id = try #require(await banc.enregistrer())
        func genres() -> [Incident.Genre] { banc.catalogue[id]?.incidents.map(\.genre) ?? [] }
        #expect(genres().isEmpty)  // le premier micro n'est pas un changement
        await signaler(.pisteMuette(.autres, silence: 0)) { genres() == [.pisteMuette(.autres)] }
        banc.enregistreur.signaler(.pisteMuette(.autres, silence: 60))  // redit après une relance : une seule ligne
        await signaler(.pisteRetablie(.autres)) { banc.catalogue[id]?.incidents.first?.fin != nil }
        await signaler(.microAbsent) { genres().count == 2 }
        let casque = Micro(id: "casque", nom: "Casque")
        await signaler(.micro(casque)) { genres().last == .micro(nom: "Casque") }
        #expect(try fiche(id).incidents[1].fin != nil)
        let debut = Date.now - 600
        await signaler(.veille(debut: debut, fin: debut + 480)) { genres().last == .veille }
        #expect(seance.noterUneArrivee() && seance.derniereArrivee != nil)
        #expect(genres() == [.pisteMuette(.autres), .microAbsent, .micro(nom: "Casque"), .veille, .rappel])
        #expect(try fiche(id).incidents.allSatisfy { $0.position == 3734 && $0.fin != nil })
    }

    /// L'application de la réunion lâche et reprend son micro toutes les vingt secondes : la fiche garde une ligne par micro.
    @Test func unChangementDeMicroSEcritUneFoisParMicro() async throws {
        let id = try #require(await banc.enregistrer()), casque = Micro(id: "casque", nom: "Casque")
        let interne = banc.enregistreur.micros()[0]
        for _ in 0..<20 {
            for micro in [casque, interne] {
                await signaler(.micro(micro)) { seance.alerte == .information("L'enregistrement continue avec «\u{A0}\(micro.nom)\u{A0}».") }
            }
        }
        #expect(try fiche(id).incidents.map(\.genre) == [.micro(nom: casque.nom), .micro(nom: interne.nom)])
    }

    /// L'alerte vient après coup : l'heure et la place dans le texte sont celles du début du silence.
    @Test(arguments: [(60.0, 1921 + 40.0), (130, 1921)]) func unSilenceEstDateDeSonDebut(silence: Double, place: Double) async throws {
        let banc = Banc(reunions: [Exemples.interrompue]), id = Exemples.interrompue.id
        await banc.enregistrer(suiteDe: id)
        banc.enregistreur.regler(Niveaux(duree: 100))
        banc.enregistreur.signaler(.pisteMuette(.autres, silence: silence))
        #expect(await banc.attendre { banc.catalogue[id]?.incidents.last?.genre == .pisteMuette(.autres) })
        let incident = try #require(banc.catalogue[id]?.incidents.last)
        #expect(abs(incident.debut.timeIntervalSinceNow + silence) < 5 && incident.fin == nil)
        // Jamais avant le début de cette prise.
        #expect(incident.position == place)
    }

    /// Une application absente de la liste connue tenait le micro et la sortie. Sans cela, la transcription cacherait l'incident.
    /// Même règle que pour les autres : trois minutes en tout, dont celle que l'enregistreur a attendue, comptée une seule fois.
    @Test(arguments: [Piste.autres, .moi]) func leSonDuMacMuetProuveUneVisio(piste: Piste) async throws {
        let id = try #require(await banc.enregistrer())
        banc.enregistreur.regler(Niveaux(moi: 0.6, duree: 3734))
        await signaler(.pisteMuette(piste, silence: 60)) { banc.catalogue[id]?.incidents.isEmpty == false }
        banc.enregistreur.signaler(.pisteMuette(piste, silence: 60))  // redit après une relance
        await banc.passer(secondes: 59)
        await signaler(.pisteRetablie(piste)) { seance.alerte == nil }
        await banc.passer(secondes: 600)
        #expect(try fiche(id).visio == false)
        await signaler(.pisteMuette(piste, silence: 0)) { seance.alerte != nil }
        await banc.passer(secondes: 60)
        #expect(try fiche(id).visio == false)
        await banc.passer(secondes: 1)
        #expect(try fiche(id).visio == (piste == .autres) && !seance.aDistance)
    }

    @Test func unIncidentOuvertSeFermeALArret() async throws {
        let id = try #require(await banc.enregistrer())
        await signaler(.microAbsent) { seance.alerte == .microAbsent }
        await seance.arreterEtRediger()
        #expect(try fiche(id).incidents.map(\.fin).allSatisfy { $0 != nil })
    }
}
