import Accelerate
import Doublures
import Foundation
import Noyau
import Testing

@testable import Coquille
@testable import EcransSeance
@testable import Simulation

/// De vraies situations, jouées en entier : la vraie prise de son, la vraie séance, de vrais fichiers. Une seule règle avant toutes les
/// autres : tant que quelqu'un parle, l'enregistrement continue.
@MainActor @Suite(.serialized, .timeLimit(.minutes(3))) struct SituationsTests {
    private let teams = "com.microsoft.teams2", zoom = "us.zoom.xos", chrome = "com.google.Chrome"
    private let seulLeMicro = "Seul le micro est enregistré.", lesDeux = "Le micro et le son du Mac sont enregistrés."
    private let arrivee = "Un appel a commencé. Prévenez les participants que vous enregistrez."
    private let sansMicro = "Plus aucun micro : les voix autour de vous ne sont plus enregistrées. Branchez un micro."
    private let appelFini = ["La réunion à distance semble terminée", "L'enregistrement continue tant que quelqu'un parle."]

    private func voix(_ minutes: Int) -> String { String(repeating: "#", count: minutes) }

    /// Une réunion à distance enregistrée pendant dix minutes, la personne au casque.
    private func aDistance(_ s: Scene, pendant duree: Int = 600) async throws -> UUID {
        (s.distance, s.casquePorte) = (true, true)
        s.mac.tenir("casque", par: teams)
        await s.passer(10)
        let id = try await s.enregistrer()
        await s.passer(duree)
        #expect(s.seance.aDistance && s.panneaux == [.petiteFenetre(id)])
        return id
    }

    /// L'application lâche le micro, et la personne pose son casque.
    private func finir(_ s: Scene) {
        (s.distance, s.casquePorte) = (false, false)
        s.mac.tenir(nil)
    }

    private func duree(_ s: Scene, _ id: UUID, vaut secondes: Double, a marge: Double = 1) -> Bool {
        abs((s.a.catalogue[id]?.duree ?? 0) - secondes) <= marge
    }

    /// L'enregistrement s'est arrêté pour cette raison, et la carte dit quand et pourquoi.
    private func arrete(_ s: Scene, _ cause: ArretSeul, _ phrase: String) -> Bool {
        s.arretSeul == cause && s.ecran.count == 2 && s.ecran[0] == "L'enregistrement s'est arrêté"
            && s.ecran[1].hasPrefix("Arrêté à ") && s.ecran[1].contains(". \(phrase) ")
    }

    // MARK: Autour d'une table

    @Test func quatrePersonnesAutourDUneTable() async throws {
        let s = try Scene(), id = try await s.enregistrer()
        await s.passer(1200)
        #expect(s.panneaux == [.petiteFenetre(id)] && s.phrases == [seulLeMicro])
        await s.seance.arreterEtRediger()
        #expect(duree(s, id, vaut: 1200) && s.seance.suite == .enPreparation(id))
        #expect(try s.minutes(id, .moi) == voix(20) && s.minutes(id, .autres) == String(repeating: "0", count: 20))
        #expect(s.a.catalogue[id]?.visio == false && s.a.catalogue[id]?.incidents == [])
        await s.a.arreter()
    }

    /// Une page web prend le micro dix secondes au moment du clic. Quelqu'un essaie six fois de joindre un collègue, vingt secondes à
    /// chaque fois. Puis la table parle sans regarder le Mac.
    @Test(arguments: [(nil, 10), (true, 80)]) func desApplicationsDePassageNArretentNiNeCoupent(sonDuMac: Bool?, minutes: Int) async throws {
        let s = try Scene(sonDuMac: sonDuMac)
        s.distance = true
        s.mac.tenir("interne", par: chrome)
        let id = try await s.enregistrer()
        await s.passer(10)
        for _ in 0..<6 {
            s.mac.tenir(nil)
            await s.passer(20)
            s.mac.tenir("interne", par: teams)
            await s.passer(20)
        }
        s.mac.tenir(nil)
        await s.passer(50 + 60 * minutes)
        #expect(s.panneaux == [.petiteFenetre(id)] && !s.seance.aDistance)
        await s.seance.arreterEtRediger()
        #expect(try duree(s, id, vaut: 60 * Double(5 + minutes)) && s.minutes(id, .moi) == voix(5 + minutes))
        #expect(s.a.catalogue[id]?.visio == false && s.a.catalogue[id]?.incidents == [])
        await s.a.arreter()
    }

    /// Un casque resté connecté dans un sac, micro par défaut du Mac. Une page web prend son micro quatre secondes, puis une minute.
    @Test func leCasqueOublieNEstJamaisPris() async throws {
        let s = try Scene()
        s.mac.changer { $0.microParDefaut = "casque" }
        let id = try await s.enregistrer()
        for duree in [4, 60] {
            await s.passer(300)
            s.mac.tenir("casque", par: chrome)
            await s.passer(duree)
            s.mac.tenir(nil)
        }
        await s.passer(600)
        #expect(s.mac.actuel.ouvertures == ["moi interne"] && s.panneaux == [.petiteFenetre(id)])
        #expect(try s.minutes(id, .moi) == voix(22))
        await s.a.arreter()
    }

    /// Une pause de vingt minutes. Puis la salle se vide, et la personne revenue chercher son Mac clique sur « Continuer ».
    @Test func unePauseNeCoupePasLaReunionUneSalleVideLArrete() async throws {
        let s = try Scene(), id = try await s.enregistrer()
        await s.passer(300)
        s.salle = false
        await s.passer(750)
        s.relire()
        #expect(s.ecran == [
            "L'application n'entend plus personne",
            "Depuis 12 minutes. L'enregistrement continue. Il s'arrêtera au bout de 30 minutes sans parole.",
        ])
        await s.passer(450)
        s.salle = true
        await s.passer(300)
        #expect(s.panneaux == [.petiteFenetre(id), .fin(.silence), .petiteFenetre(id)])
        #expect(try s.minutes(id, .moi) == voix(5) + String(repeating: ".", count: 20) + voix(5))
        s.salle = false
        await s.passer(900)
        s.seance.continuer()
        await s.passer(1790)
        #expect(s.seance.etat == .arretPropose(id, .silence))
        await s.passer(15)
        #expect(arrete(s, .silence, "Personne n'avait parlé depuis 30 minutes.") && duree(s, id, vaut: 4500, a: 2))
        await s.a.arreter()
    }

    /// Un exercice de quarante minutes : une phrase de quatre secondes par minute, dite loin du Mac. Puis tout le monde discute.
    @Test func unExerciceOuLOnParlePeuResteEnregistre() async throws {
        let s = try Scene(), id = try await s.enregistrer()
        await s.passer(60)
        let calme = SonFabrique.ventilation.a(-65), longueur = 4 * FormatSon.cadence
        let phrase = vDSP.add(calme.prefix(longueur), SonFabrique.voix.a(-42).prefix(longueur))
        for _ in 0..<40 {
            s.mac.changer { $0.sons[.moi] = phrase }
            await s.passer(4)
            s.mac.changer { $0.sons[.moi] = calme }
            await s.passer(56)
        }
        s.mac.changer { $0.sons = [:] }
        await s.passer(120)
        #expect(s.seance.etat == .enregistre(id))
        await s.seance.arreterEtRediger()
        #expect(try duree(s, id, vaut: 2580) && s.minutes(id, .moi).hasSuffix(voix(2)))
        await s.a.arreter()
    }

    /// Dans la salle vide, une ventilation marche cinq minutes sur quinze, et le Mac reçoit une notification chaque quart d'heure.
    @Test func lesBruitsDUneSalleVideNEmpechentPasLArret() async throws {
        let s = try Scene(sonDuMac: true), id = try await s.enregistrer()
        await s.passer(300)
        s.salle = false
        let calme = SonFabrique.ventilation.a(-65), marche = vDSP.multiply(pow(10, 17 / 20), calme)
        for _ in 0..<2 {
            s.mac.changer { $0.sons[.moi] = calme }
            await s.passer(600)
            s.mac.changer { $0.sons[.moi] = marche }
            await s.passer(290)
            s.distance = true
            await s.passer(1)
            s.distance = false
            await s.passer(9)
        }
        await s.passer(5)
        #expect(s.arretSeul == .silence && duree(s, id, vaut: 2100, a: 2))
        #expect(s.panneaux.dropLast() == [.petiteFenetre(id), .fin(.silence)])
        await s.a.arreter()
    }

    /// Une personne seule, loin du Mac, sous une ventilation deux fois plus forte que sa voix.
    @Test func uneVoixLointaineDansLeBruitNEstPasUnSilence() async throws {
        let s = try Scene()
        s.mac.changer { $0.sons = [.moi: vDSP.add(SonFabrique.voix.a(-42), SonFabrique.ventilation.a(-36))] }
        let id = try await s.enregistrer()
        await s.passer(1200)
        #expect(s.panneaux == [.petiteFenetre(id)])
        await s.a.arreter()
    }

    /// Le seul micro est débranché sept minutes pendant que la salle parle, puis pour de bon.
    @Test func unMicroDebrancheGardeSonAlerte() async throws {
        let s = try Scene(), interne = s.mac.actuel.micros[0]
        func brancher(_ oui: Bool) { s.mac.changer { ($0.micros, $0.microParDefaut) = (oui ? [interne] : [], oui ? "interne" : nil) } }
        brancher(true)
        let id = try await s.enregistrer()
        await s.passer(300)
        brancher(false)
        await s.passer(420)
        #expect(s.panneaux == [.petiteFenetre(id)] && s.ecran == [sansMicro])
        brancher(true)
        await s.passer(180)
        #expect(s.seance.etat == .enregistre(id))
        #expect(try s.minutes(id, .moi) == voix(5) + ".000000" + voix(3))
        brancher(false)
        await s.passer(1790)
        #expect(s.seance.etat == .enregistre(id) && s.ecran == [sansMicro])
        await s.passer(15)
        #expect(arrete(s, .microEnPanne, "Le micro ne recevait plus aucun son."))
        #expect(s.a.catalogue[id]?.incidents.map(\.genre) == [.microAbsent, .microAbsent])
        await s.a.arreter()
    }

    /// « Arrêter », puis personne ne répond : la personne a demandé l'arrêt, dix minutes, même si l'on parle. Deux minutes plus tard, elle
    /// est parfois déjà dans son appel suivant.
    @Test(arguments: [false, true]) func unClicSurArreterSansReponseArrete(appelSuivant: Bool) async throws {
        let s = try Scene(sonDuMac: true), id = try await s.enregistrer()
        await s.passer(120)
        s.seance.demanderArret()
        await s.passer(120)
        if appelSuivant { (s.distance, _) = (true, s.mac.tenir("interne", par: teams)) }
        await s.passer(475)
        #expect(s.seance.etat == .arretPropose(id, .clic) && s.ecran.contains(arrivee) == appelSuivant)
        await s.passer(10)
        #expect(arrete(s, .clic, "Vous aviez cliqué sur Arrêter.") && duree(s, id, vaut: 720))
        await s.a.arreter()
    }

    /// De la musique joue sur le Mac dans une salle vide. Elle compte comme une voix : seule la durée arrête l'enregistrement.
    @Test func unMacOublieEnMusiqueSArreteApresHuitHeures() async throws {
        let s = try Scene(sonDuMac: true), id = try await s.enregistrer()
        await s.passer(60)
        (s.salle, s.distance) = (false, true)
        await s.passer(1860)
        let jouees = s.prise.niveaux.duree
        s.prise.sautees.withLock { $0 = 28_790 - jouees }
        await s.passer(5)
        #expect(s.panneaux == [.petiteFenetre(id)])
        await s.passer(10)
        #expect(arrete(s, .dureeMaximale, "Un enregistrement dure 8 heures au plus.") && duree(s, id, vaut: 1930, a: 2))
        await s.a.arreter()
    }

    /// Le ménage de chaque heure passe alors que l'horloge du Mac vient de sauter de huit jours.
    @Test func leMenageNeTouchePasLaReunionEnCours() async throws {
        let s = try Scene(), id = try await s.enregistrer()
        await s.passer(300)
        try s.a.contexte.rangement.purger(maintenant: .now + 8 * 86_400, s.a.contexte.conformite)
        s.a.catalogue.recharger()
        await s.passer(60)
        #expect(s.a.catalogue[id]?.statut == .enregistrement)
        await s.seance.arreterEtRediger()
        #expect(try s.a.catalogue[id]?.statut == .acceptee && duree(s, id, vaut: 360) && s.minutes(id, .moi) == voix(6))
        await s.a.arreter()
    }

    // MARK: À distance

    @Test func uneReunionADistanceFinieSArreteQuandPlusPersonneNeParle() async throws {
        let s = try Scene(sonDuMac: true), id = try await aDistance(s)
        finir(s)
        s.salle = false
        await s.passer(610)
        #expect(s.panneaux == [.petiteFenetre(id), .fin(.visioTerminee)] && s.seance.enCours == id)
        await s.passer(30)
        // Seize secondes pour voir la fin, puis dix minutes.
        #expect(arrete(s, .visioTerminee, "La réunion à distance était finie et plus personne ne parlait."))
        #expect(duree(s, id, vaut: 1217, a: 3))
        #expect(s.mac.actuel.ouvertures.filter { $0.hasPrefix("moi") } == ["moi casque", "moi interne"])
        #expect(try s.minutes(id, .moi).hasPrefix(voix(10)) && s.minutes(id, .autres).hasPrefix(voix(10)))
        #expect(s.a.catalogue[id]?.visio == true)
        await s.a.arreter()
    }

    /// Un appel de cinq minutes au début, puis la table parle quatre-vingts minutes sans regarder le Mac. Elle se tient alors autour
    /// d'une table : quand elle se tait, l'arrêt attend une demi-heure.
    @Test func laSalleQuiParleEncoreResteEnregistree() async throws {
        let s = try Scene(sonDuMac: true), id = try await aDistance(s, pendant: 300)
        finir(s)
        await s.passer(4800)
        #expect(s.seance.etat == .arretPropose(id, .visioTerminee) && s.mac.actuel.ouvertures.last == "moi interne")
        s.salle = false
        await s.passer(1790)
        #expect(s.seance.enCours == id && s.panneaux == [.petiteFenetre(id), .fin(.visioTerminee)])
        await s.passer(15)
        #expect(s.arretSeul == .silence && duree(s, id, vaut: 6900, a: 3))
        #expect(try s.minutes(id, .moi) == voix(85) + String(repeating: ".", count: 30))
        await s.a.arreter()
    }

    /// « Arrêter » sans réponse, la fin de l'appel, puis la réunion suivante dans la même application : l'alerte demande de prévenir ses
    /// participants, et l'arrêt demandé vient à l'heure.
    @Test func laReunionSuivanteNeRetientPasLArretDemande() async throws {
        let s = try Scene(sonDuMac: true), id = try await aDistance(s, pendant: 200)
        s.seance.demanderArret()
        await s.passer(30)
        (s.distance, _) = (false, s.mac.tenir(nil))
        await s.passer(120)
        (s.distance, _) = (true, s.mac.tenir("casque", par: teams))
        await s.passer(445)
        #expect(s.seance.etat == .arretPropose(id, .clic) && s.panneaux == [.petiteFenetre(id), .fin(.clic)] && s.ecran.contains(arrivee))
        await s.passer(10)
        #expect(arrete(s, .clic, "Vous aviez cliqué sur Arrêter.") && duree(s, id, vaut: 800))
        await s.a.arreter()
    }

    /// L'appel est fini, la table continue, et la question reste à l'écran. Douze minutes plus tard, le seul micro est débranché :
    /// l'alerte se lit sous la question, et la carte de l'arrêt dit vrai.
    @Test func unMicroDebrancheSeVoitSousLaQuestionDeFin() async throws {
        let s = try Scene(sonDuMac: true), id = try await aDistance(s, pendant: 200)
        finir(s)
        await s.passer(720)
        #expect(s.ecran == appelFini && s.seance.etat == .arretPropose(id, .visioTerminee))
        s.mac.changer { ($0.micros, $0.microParDefaut) = ([], nil) }
        await s.passer(60)
        #expect(s.ecran == appelFini + [sansMicro])
        await s.passer(1730)
        #expect(s.seance.etat == .arretPropose(id, .visioTerminee))
        await s.passer(15)
        #expect(arrete(s, .microEnPanne, "Le micro ne recevait plus aucun son."))
        await s.a.arreter()
    }

    /// « Continuer », puis la même application reprend le micro un instant, vingt minutes plus tard.
    @Test func apresContinuerPlusRienNArreteLaReunion() async throws {
        let s = try Scene(sonDuMac: true), id = try await aDistance(s)
        finir(s)
        await s.passer(30)
        s.seance.continuer()
        await s.passer(1200)
        s.mac.tenir("interne", par: teams)
        await s.passer(10)
        s.mac.tenir(nil)
        await s.passer(720)
        #expect(s.panneaux == [.petiteFenetre(id), .fin(.visioTerminee), .petiteFenetre(id)])
        await s.seance.arreterEtRediger()
        #expect(try duree(s, id, vaut: 2560) && s.minutes(id, .moi) == voix(43))
        await s.a.arreter()
    }

    /// Deux réunions à distance de suite. Les participants de la seconde ne sont pas prévenus : sans réponse, rien d'eux ne reste.
    @Test func laReunionSuivanteNEstPasGardeeSansAccord() async throws {
        let s = try Scene(sonDuMac: true), id = try await aDistance(s, pendant: 300)
        s.mac.tenir(nil)
        await s.passer(40)
        s.mac.tenir("casque", par: zoom)
        await s.passer(75)
        #expect(s.panneaux.dropLast() == [.petiteFenetre(id), .fin(.visioTerminee), .fin(.autreVisio)])
        #expect(arrete(s, .autreVisio, "Une autre réunion à distance avait commencé. Elle n'est pas gardée."))
        #expect(duree(s, id, vaut: 340, a: 3))
        for piste in Piste.allCases { #expect(try s.minutes(id, piste) == voix(6)) }
        await s.a.arreter()
    }

    /// La seconde lâche le micro après quarante secondes : rien ne s'arrête, rien n'est coupé. Une troisième arrive bien plus tard,
    /// quand la réunion se tient autour de la table : l'alerte se lit sous la question restée à l'écran.
    @Test func laReunionSuivanteQuiRepartNArreteRien() async throws {
        let s = try Scene(sonDuMac: true), id = try await aDistance(s, pendant: 300)
        s.mac.tenir(nil)
        await s.passer(40)
        s.mac.tenir("casque", par: zoom)
        await s.passer(40)
        finir(s)
        await s.passer(720)
        #expect(s.panneaux == [.petiteFenetre(id), .fin(.visioTerminee), .fin(.autreVisio), .fin(.visioTerminee)])
        s.mac.tenir("interne", par: chrome)
        await s.passer(30)
        #expect(s.seance.etat == .arretPropose(id, .visioTerminee) && s.ecran == appelFini + [arrivee])
        await s.seance.arreterEtRediger()
        #expect(try duree(s, id, vaut: 1130) && s.minutes(id, .moi) == voix(19))
        await s.a.arreter()
    }

    /// Le son du Mac n'est pas enregistré : les participants de la seconde ne le sont pas non plus.
    @Test func sansLeSonDuMacLaReunionSuivanteNeDemandeRien() async throws {
        let s = try Scene(), id = try await aDistance(s, pendant: 300)
        s.mac.tenir("casque", par: zoom)
        await s.passer(720)
        #expect(s.panneaux == [.petiteFenetre(id)])
        #expect(s.ecran == ["Une réunion à distance est en cours, mais seul le micro est enregistré."])
        await s.a.arreter()
    }

    /// Le réseau coupe quarante secondes, deux fois, et la même réunion reprend. Personne ne répond : rien ne s'arrête, rien n'est
    /// coupé, et la fiche ne note chaque micro qu'une fois.
    @Test func uneCoupureDeReseauGardeTout() async throws {
        let s = try Scene(sonDuMac: true), id = try await aDistance(s)
        for _ in 0..<2 {
            (s.distance, _) = (false, s.mac.tenir(nil))
            await s.passer(40)
            (s.distance, _) = (true, s.mac.tenir("casque", par: teams))
            await s.passer(680)
            #expect(s.seance.etat == .arretPropose(id, .visioReprise))
        }
        #expect(s.panneaux == [.petiteFenetre(id)] + [.fin(.visioTerminee), .fin(.visioReprise), .fin(.visioTerminee), .fin(.visioReprise)])
        s.seance.continuer()
        await s.seance.arreterEtRediger()
        #expect(try duree(s, id, vaut: 2040) && s.minutes(id, .moi) == voix(34))
        #expect(s.a.catalogue[id]?.incidents.map(\.genre) == [.micro(nom: "interne"), .micro(nom: "casque")])
        await s.a.arreter()
    }

    // MARK: Le Mac s'endort, le disque se remplit

    @Test func unMacEndormiCinqMinutesEnregistreLaSuite() async throws {
        let s = try Scene(), id = try await s.enregistrer()
        await s.passer(300)
        s.dormir(300)
        await s.passer(300)
        #expect(s.panneaux == [.petiteFenetre(id)] && s.phrases.contains { $0.hasPrefix("Le Mac était en veille de ") })
        await s.seance.arreterEtRediger()
        #expect(try duree(s, id, vaut: 600) && s.minutes(id, .moi) == voix(10))
        #expect(s.a.catalogue[id]?.incidents.map(\.genre) == [.veille])
        await s.a.arreter()
    }

    /// Fermé sept minutes, rouvert cinquante secondes, refermé quatre minutes. Si l'on a parlé entre les deux, la réunion continue.
    /// Sinon c'est un seul sommeil : elle finit où il a commencé, et la fiche ne garde rien de ce qui suit.
    @Test(arguments: [true, false]) func deuxSommeilsCourts(onParle: Bool) async throws {
        let s = try Scene(), id = try await s.enregistrer()
        await s.passer(300)
        s.dormir(420)
        s.salle = onParle
        await s.passer(50)
        s.dormir(240)
        s.salle = true
        await s.passer(250)
        #expect((s.seance.enCours == id) == onParle)
        await s.seance.arreterEtRediger()
        #expect(duree(s, id, vaut: onParle ? 600 : 300) && s.a.catalogue[id]?.statut == (onParle ? .acceptee : .interrompue))
        #expect(s.a.catalogue[id]?.incidents.map(\.genre) == (onParle ? [.veille, .veille] : []))
        await s.a.arreter()
    }

    /// Fermer son Mac est le geste de fin de réunion. La suite reste possible, même le lendemain.
    @Test(arguments: [720.0, 86_400]) func unMacEndormiPlusDeDixMinutesFinitLaReunion(_ sommeil: Double) async throws {
        let s = try Scene(), id = try await s.enregistrer()
        await s.passer(300)
        s.dormir(sommeil)
        await s.passer(5)
        #expect(s.seance.enCours == nil && duree(s, id, vaut: 300) && s.a.catalogue[id]?.statut == .interrompue)
        let carte = s.ecran, quand = Calendar.current.isDateInYesterday(.now - sommeil) ? "hier à " : "à "
        #expect(carte.first == "L'enregistrement s'est arrêté" && carte.count == 2)
        #expect(carte[1].hasPrefix("Le Mac s'est mis en veille \(quand)") && carte[1].hasSuffix(" Les 5 premières minutes sont gardées."))
        #expect(s.boutons == ["Rédiger le compte rendu", "Reprendre l'enregistrement…"])

        #expect(try await s.enregistrer(suiteDe: id) == id)
        await s.passer(60)
        await s.seance.arreterEtRediger()
        #expect(try s.a.catalogue[id]?.prises.count == 2 && duree(s, id, vaut: 360) && s.minutes(id, .moi, prise: 2) == voix(1))
        await s.a.arreter()
    }

    /// Un autre programme prend toute la place : la réserve laisse le temps de prévenir, et de tout garder.
    @Test func unDisqueQuiSeRemplitPrevientPuisGardeTout() async throws {
        let disque = try await DisqueDEssai(megaoctets: 150)
        do {
            let s = try Scene(dans: disque.racine.appending(path: "reunions")), id = try await s.enregistrer()
            await s.passer(120)
            disque.remplir()
            s.libre.octets = 0
            await s.passer(60)
            #expect(s.ecran.contains { $0.hasPrefix("Disque presque plein. L'enregistrement s'arrêtera dans environ ") })
            await s.passer(840)
            #expect(s.seance.suite == .disquePlein(id) && s.ecran.first == "L'enregistrement s'est arrêté")
            let gardee = try #require(s.a.catalogue[id]?.duree)
            #expect(try gardee > 600 && s.minutes(id, .moi) == voix(Int((gardee / 60).rounded(.up))))
            await s.a.arreter()
        } catch { Issue.record(error) }
        try await disque.demonter()
    }

    @Test func uneApplicationDisparueSeReprend() async throws {
        let s = try Scene(), id = try await s.enregistrer()
        await s.passer(300)
        try await s.disparaitre()
        #expect(s.a.attendUneReponse && s.a.catalogue[id]?.statut == .interrompue && duree(s, id, vaut: 300))
        #expect(try await s.enregistrer(suiteDe: id) == id)
        await s.passer(60)
        await s.seance.arreterEtRediger()
        #expect(s.a.catalogue[id]?.statut == .acceptee && duree(s, id, vaut: 360))
        #expect(s.a.catalogue[id]?.incidents.map(\.genre) == [.coupure])
        for prise in [1, 2] { #expect(try s.minutes(id, .moi, prise: prise) == voix(prise == 1 ? 5 : 1)) }
        await s.a.arreter()
    }

    // MARK: Le son du Mac

    /// Une réunion à distance commence quatre minutes après le clic. Chaque phrase de l'écran, dans l'ordre.
    private func appelEnRoute(_ s: Scene) async throws -> UUID {
        let id = try await s.enregistrer()
        await s.passer(240)
        (s.distance, _) = (true, s.mac.tenir("interne", par: teams))
        await s.passer(30)
        return id
    }

    private let sansLeSon = "Une réunion à distance est en cours, mais seul le micro est enregistré."
    private let relancee = "Écoute relancée. Si votre Mac le demande, cliquez sur Autoriser."

    @Test func leSonDuMacDejaAutorise() async throws {
        let s = try Scene(sonDuMac: true), id = try await appelEnRoute(s)
        s.seance.prevenir()
        await s.passer(180)
        #expect(s.a.catalogue[id]?.visio == true && s.a.catalogue[id]?.incidents.map(\.genre) == [.autreVisio])
        finir(s)
        await s.passer(60)
        #expect(s.phrases == ["Aucun son du Mac reçu pour l’instant.", lesDeux, arrivee, lesDeux])
        #expect(s.panneaux == [.petiteFenetre(id)])
        await s.a.arreter()
    }

    @Test func leSonDuMacJamaisAutorise() async throws {
        let s = try Scene(), id = try await appelEnRoute(s)
        await s.passer(300)
        finir(s)
        await s.passer(60)
        #expect(s.phrases == [seulLeMicro, sansLeSon, seulLeMicro] && s.panneaux == [.petiteFenetre(id)])
        #expect(s.a.catalogue[id]?.visio == true)
        await s.a.arreter()
    }

    /// macOS ne livre que des zéros : une relance, puis une seule réponse jusqu'à la fin de l'appel.
    @Test func leSonDuMacRefuse() async throws {
        let s = try Scene(sonDuMac: false)
        s.autorise = false
        _ = try await appelEnRoute(s)
        #expect(s.phrases == [seulLeMicro, sansLeSon])
        s.seance.relancerLaVisio()
        await s.passer(300)
        finir(s)
        await s.passer(60)
        #expect(s.phrases == [
            seulLeMicro, sansLeSon, relancee,
            "Toujours aucun son des participants à distance. Le micro, lui, est enregistré. Vérifiez l'autorisation après la réunion.",
            "Aucun son du Mac reçu pour l’instant.",
        ])
        await s.a.arreter()
    }

    /// macOS demande, la personne répond quinze secondes plus tard, puis prévient les participants.
    @Test func leSonDuMacAutorisePendantLAppel() async throws {
        let s = try Scene()
        s.autorise = false
        let id = try await appelEnRoute(s)
        s.seance.relancerLaVisio()
        await s.passer(15)
        s.autorise = true
        await s.passer(60)
        s.seance.prevenir()
        await s.passer(60)
        finir(s)
        await s.passer(60)
        #expect(s.phrases == [
            seulLeMicro, sansLeSon, relancee, lesDeux,
            "Le son du Mac est maintenant reçu. Prévenez les participants à distance.", lesDeux,
        ])
        await s.seance.arreterEtRediger()
        #expect(try s.minutes(id, .autres) == "0000###0" && s.a.catalogue[id]?.incidents.map(\.genre) == [.autreVisio])
        await s.a.arreter()
    }
}
