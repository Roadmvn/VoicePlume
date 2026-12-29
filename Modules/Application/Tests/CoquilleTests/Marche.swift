import AppKit
import Doublures
import Foundation

@testable import Coquille
@testable import EcransFiche
@testable import EcransReunions
@testable import EcransSeance
@testable import Noyau
@testable import Preparation

/// Une personne qui se sert de l'application par les mêmes appels que les écrans. Ce qui doit être vrai après chaque geste est dans
/// `Regles.swift`.
@MainActor final class Marche {
    /// Où un texte a été tapé.
    struct Ecrit: Hashable {
        enum Place: Hashable { case titre, notes, decision(Int), replique(Piste, Double) }
        let reunion: UUID
        let place: Place
    }

    let banc: Banc
    let disque: DisqueDEssai?
    private var hasard: Hasard
    private(set) var a: Application
    private(set) var dossier: URL
    private(set) var ouverture = Date.now
    private(set) var journal: [String] = []
    var fautes: [String] = []
    var reglesTombees: Set<String> = []
    private var geste = 0, rang = 0, compteur = 0
    /// Un appel n'est pas revenu : la suite ne voudrait plus rien dire.
    private var fige = false

    // Ce que la personne a fait.
    var connues: Set<UUID> = [], supprimees: Set<UUID> = [], refusees: Set<UUID> = [], sonRendu: Set<UUID> = []
    var ecrits: [Ecrit: String] = [:]
    var noms: [UUID: [Int: String]] = [:]
    /// Mots des passages supprimés, pour les réunions dont les mots et les extraits sont complets.
    var paroles: [UUID: [Piste: [Mot]]] = [:]

    /// La personne a autorisé le son du Mac.
    var sonDuMacDemande: Bool

    /// Réunion en cours, tant que la personne ne l'arrête pas et qu'aucune panne ne l'arrête.
    var suivie: UUID?
    /// Durée d'une prise arrêtée sans qu'une autre visio soit en cause : rien ne doit en être coupé.
    var entiere: (reunion: UUID, duree: Double)?
    /// Réunions où une application a tenu le micro trois minutes. Faux : le disque ne répondait pas, et la fiche ne le dit peut-être pas.
    var visios: [UUID: Bool] = [:]

    /// Une application qui tient le micro. `duree` : la place dans le son où elle l'a pris.
    struct Appel { let application: String, numero: Int, duree: Double }

    var appel: Appel?
    /// Secondes où chaque application a tenu le micro dans cet enregistrement, et celles qui le tenaient dans les trois premières minutes.
    private var tenues: [String: Int] = [:], auDepart: Set<String> = []
    /// L'appel qui est la réunion elle-même, et la seconde où il a fini. `nil` : elle se tient autour d'une table.
    var distance: (appel: Appel, fin: Int?)?
    /// Numéros des appels dont les participants savent qu'ils sont enregistrés.
    var prevenues: Set<Int> = []
    private var appels = 0, derniere: String?
    /// Quand la personne a dit « c'est la même réunion ». Le retour suivant ne l'étonne plus, pendant dix minutes.
    private var confirmee: Int?
    /// Visio pour laquelle elle a déjà répondu.
    private var repondue: Int?
    /// Durée de la prise quand une visio y est entrée sans que personne la dise prévenue. `autre` : pas une simple reprise.
    var sansAccord: (reunion: UUID, duree: Double, autre: Bool)?
    /// Secondes passées par la marche, et depuis quand l'écran est dans cet état.
    var horloge = 0
    var question: (etat: EtatSeance, depuis: Int)?
    /// Clic sur « Arrêter » resté sans réponse.
    var arretDemande: Int?
    /// Dernier « Continuer » : il vaut une parole.
    private var reponse: Int?
    /// Secondes depuis que quelqu'un a parlé, ou répondu.
    var silence: Double { min(banc.enregistreur.silence, reponse.map { Double(horloge - $0) } ?? .infinity) }
    /// Secondes que la prise en cours annonce sans leur son.
    private var sautees = 0.0
    /// Secondes de son de cette prise.
    var ecrites: Double { banc.enregistreur.niveaux.duree - sautees }
    /// Place dans le son où le Mac s'est endormi, durée de ce sommeil et place au dernier réveil.
    private var sommeil: (debut: Double, secondes: Double, reveil: Double)?

    // L'état du Mac, et ce que les jours passés ont permis de supprimer.
    var plein = false, muet = false
    var cachette: URL?
    var reunionsEchues: Set<UUID> = [], textesEchus: Set<UUID> = [], avecSon: Set<UUID> = []

    private var fiche: Lecture?, cle: Lecture.Cle?
    private var confirmation: Confirmation?

    init(graine: Int, disque: DisqueDEssai?) throws {
        banc = try Banc()
        // Déjà autorisé une fois sur deux. Sinon, jamais demandé.
        sonDuMacDemande = graine.isMultiple(of: 2)
        banc.sonDuMacAutorise = sonDuMacDemande
        // Le temps n'avance qu'avec la marche : la même graine donne la même suite, même sur un Mac chargé.
        banc.moyens.battement = nil
        self.disque = disque
        hasard = Hasard(graine)
        dossier = (disque?.racine ?? banc.racine).appending(path: "marche-0", directoryHint: .isDirectory)
        a = try banc.ouvrir(dans: dossier)
        regler()
        try banc.consigne(ordinaire)
    }

    /// Ce que rendent les moteurs : une fois sur deux, les voix d'une réunion autour d'une table.
    private var ordinaire: String? { rang % 2 == 0 ? "table" : nil }

    private func regler() {
        a.catalogue.calme = 0.05
        // La mémoire de ce Mac ne doit pas décider du résultat.
        (c.atelier as? AtelierLocal)?.aLaPlace = { _ in true }
    }

    var c: Contexte { a.contexte }
    var seance: SeanceLocale { a.seance }
    var catalogue: Catalogue { a.catalogue }
    var enDemarrage: UUID? { if case .demarrage(let id) = seance.etat { id } else { nil } }
    /// Le disque répond, et l'application le sait.
    var sain: Bool {
        !plein && cachette == nil
            && catalogue.problemes.isDisjoint(with: [.dossierIntrouvable, .disquePlein, .ecritureImpossible, .suppressionImpossible])
    }

    func court(_ id: UUID) -> String { String(id.uuidString.prefix(4)) }
    private func dire(_ texte: String) { journal.append("\(geste) \(texte)") }
    private func choisir<T>(_ liste: [T], _ x: Int) -> T? { liste.isEmpty ? nil : liste[x % liste.count] }
    private func pause(_ secondes: Double) async { try? await Task.sleep(for: .seconds(secondes)) }

    /// Une seule faute par règle : la suivante en découle souvent.
    func exiger(_ regle: String, _ tenue: Bool, _ detail: @autoclosure () -> String) {
        guard !tenue, reglesTombees.insert(regle).inserted else { return }
        fautes.append("[\(regle)] \(detail()) | \(journal.suffix(8).joined(separator: " ; "))")
    }

    @discardableResult func attendre(_ secondes: Double, _ condition: () -> Bool) async -> Bool {
        // Des tours, pas l'heure : le Mac peut se mettre en veille au milieu.
        for _ in 0..<Int(secondes * 100) {
            if condition() { return true }
            controlerLesMoteurs()
            await pause(0.01)
        }
        return condition()
    }

    private func borner(_ secondes: Double, _ nom: String, _ travail: @escaping @MainActor () async -> Void) async {
        var fini = false
        Task {
            await travail()
            fini = true
        }
        fige = !(await attendre(secondes) { fini })
        exiger("attente sans limite", !fige, "\(nom) ne rend pas la main en \(Int(secondes)) s")
    }

    // MARK: Marcher

    /// `gardes` : les autres gestes sont tirés mais pas faits, pour raccourcir une suite qui échoue.
    func marcher(pas: Int, gardes: Set<Int>) async {
        for n in 1...pas {
            let (g, x, y) = (hasard.parmi(100), hasard.parmi(1000), hasard.parmi(1000))
            guard gardes.contains(n) else { continue }
            geste = n
            await suivre { await self.faire(g, x, y) }
        }
        geste += 1
        await suivre { await self.laisserTravailler() }
        await suivre { await self.rouvrir() }
        await suivre { await self.fermer(self.a) }
    }

    private func suivre(_ geste: () async -> Void) async {
        guard !fige else { return }
        await geste()
        await pause(0.02)
        if !fige { await controler() }
    }

    private func faire(_ g: Int, _ x: Int, _ y: Int) async {
        // Un disque plein ou un dossier absent arrête presque tout : pas trop longtemps.
        if cachette != nil, x % 10 == 0 { return await deplacerLeDossier(y) }
        if plein, x % 20 == 0 { return await remplirOuLiberer() }
        // Une réunion à distance finit, reprend ou laisse la place à une autre sans que la personne commande rien.
        if distance != nil, x % 3 == 0 {
            return y % 2 == 0 ? await changerDeVisio(x / 3, y / 2) : await laisserPasser([61, 601, 3601][y / 2 % 3])
        }
        switch g {
        case 0..<11: await enregistrer(y)
        case 11..<14: await enregistrer(y, suiteDe: choisir(catalogue.reunions.filter(peutReprendre), x)?.id)
        case 14..<22: await changerDeVisio(x, y)
        case 22..<24: await laisserPasser([3, 61, 601, 3601][y % 4])
        case 24: await oublierLeMac()
        case 25..<27: await seTaire([240, 900, 2100][y % 3])
        case 27..<33: await arreter(y)
        case 33..<37: await refuser(y)
        case 37..<39: if let r = choisir(catalogue.reunions.filter { $0.statut == .refusee }, x) { repondreAuRefus(r.id, y) }
        case 39..<42: await arreterDeForce()
        case 42..<45: repondreALaCarte(x)
        case 45..<51: ecrire(x, y)
        case 51..<55: supprimer(x, y)
        case 55..<72: seServirDeLaFiche(g, x, y)
        case 72..<76: nommer(x, y)
        case 76..<78: await ajouterUneVoix(x)
        case 78..<80: await exporter(x, y)
        case 80..<82: await chercher(x)
        case 82: commanderAvantLaMiseEnPlace()
        case 83: await reglerLaDistance(y)
        case 84..<86: await purger(x, y)
        case 86..<88: await rouvrir(apres: [0.9, 1, 1, 2, 2, 5, 5, 7, 7, 30, 90, 365][x % 12], y)
        case 88..<90: await rouvrir(y)
        case 90..<92: await rouvrir(coupure: true, y)
        case 92..<94: await remplirOuLiberer()
        case 94..<96: await deplacerLeDossier(y)
        case 96..<97:
            let consigne = ["tombe", "interne", "muet", "disquePlein", "reponseRefusee"][y % 5]
            dire("les prochains moteurs : \(consigne)")
            try? banc.consigne(consigne)
            muet = muet || consigne == "muet"
        default: await laisserTravailler()
        }
    }

    // MARK: Enregistrer

    /// La carte d'une coupure propose toujours la suite. La page, pendant une réunion à distance ou dans l'heure qui suit la coupure.
    private func peutReprendre(_ r: Reunion) -> Bool {
        r.statut == .interrompue && r.duree > 0 && catalogue.presences[r.id]?.son == true
            && (Panneau(seance)?.coupee == r.id || seance.visioEnCours && r.visio != false || Date.now.timeIntervalSince(r.fin) < 3600)
    }

    private func enregistrer(_ y: Int, suiteDe: UUID? = nil) async {
        if seance.etat.libre {
            if appel == nil, y % 3 == 1 { await changerDeVisio(y / 3, 3) }
            seance.demander(suiteDe: suiteDe)
            if y % 4 == 0 { return dire("ouvrir le rappel et le laisser") }
        }
        guard case .rappel(let coupee) = seance.etat else { return }
        let place = plein || disque.map { Machine.octetsLibres($0.racine) > 30_000_000 } ?? true
        guard catalogue.empechement == nil, !seance.place.insuffisante, place, y % 10 != 9 else {
            dire("annuler le rappel")
            repondue = appel?.numero
            return seance.renoncer()
        }
        dire(coupee.map { "enregistrer la suite de \(court($0))" } ?? "enregistrer")
        // Reçu, le rappel vient de dire que les participants à distance seront enregistrés.
        let recu = catalogue.sonDuMacRecu
        await borner(25, "le démarrage") { [seance] in await seance.confirmer() }
        exiger("démarrage", await attendre(20) { enDemarrage == nil }, "« Démarrage… » depuis plus de 20 s")
        guard let id = seance.enCours else { return }
        connues.insert(id)
        (suivie, distance, entiere, sommeil) = (id, nil, nil, nil)
        (confirmee, repondue, sansAccord, question, reponse, arretDemande) = (nil, appel?.numero, nil, nil, nil, nil)
        appel = appel.map { Appel(application: $0.application, numero: $0.numero, duree: 0) }
        (tenues, auDepart, sautees) = ([:], Set([appel?.application].compactMap(\.self)), 0)
        prevenues = recu ? Set([appel?.numero].compactMap(\.self)) : []
        if appel != nil, y % 2 == 1 { await laisserPasser(180) }
    }

    /// Comme le vrai quand sa réserve de place est finie, ou quand un fichier refuse d'être écrit.
    func arreterDeForce() async {
        guard seance.enCours != nil else { return }
        dire("l'enregistreur s'arrête seul")
        suivie = nil
        banc.enregistreur.signaler(.arretForce(plein ? .disquePlein : .ecritureImpossible))
        exiger("arrêt", await attendre(10) { seance.enCours == nil }, "« Enregistrement » reste affiché 10 s après la fin du son")
    }

    private func arreter(_ y: Int) async {
        guard let id = seance.enCours else { return }
        seance.demanderArret()
        if seance.etat == .arretPropose(id, .clic), y % 5 == 0 {
            (question, arretDemande) = ((seance.etat, horloge), arretDemande ?? horloge)
            dire("cliquer sur Arrêter, et partir sans répondre")
            // La suite commence souvent avant les dix minutes : un appel, une autre réunion.
            return await laisserPasser(y % 10 == 0 ? 601 : 61)
        }
        let autre = seance.etat == .arretPropose(id, .autreVisio), memeReunion = seance.etat == .arretPropose(id, .visioReprise)
        guard y % 2 == 0 else {
            dire(memeReunion ? "c'est une autre réunion, arrêter" : "arrêter et rédiger")
            suivie = nil
            if sansAccord == nil { entiere = (id, ecrites) }
            return await borner(15, "l'arrêt") { [seance] in await seance.arreterEtRediger() }
        }
        dire(autre ? "tout le monde est prévenu, continuer" : memeReunion ? "c'est la même réunion, continuer" : "continuer")
        if autre { prevenir(id, seance.continuer) } else { seance.continuer() }
        (sansAccord, repondue, reponse, arretDemande) = (nil, appel?.numero, horloge, nil)
        if memeReunion { confirmee = horloge }
        if distance?.fin != nil { (distance, auDepart) = (nil, []) }
        // La réunion continue autour de la table, et personne ne regarde plus le Mac.
        if distance == nil, y % 4 == 1 { await laisserPasser(601) }
    }

    /// Une réponse qui dit tout le monde prévenu : cet appel devient la réunion, et l'heure entre dans la fiche.
    private func prevenir(_ id: UUID, _ repondre: () -> Void) {
        let notes = catalogue[id]?.incidents.count ?? 0
        repondre()
        exiger("accord noté", !sain || lue(id)?.incidents.last?.genre == .autreVisio, "l'heure de l'accord n'est pas dans la fiche")
        guard let appel else { return }
        if catalogue[id]?.incidents.count != notes { prevenues.insert(appel.numero) }
        if distance != nil { distance = (appel, nil) }
    }

    private func refuser(_ y: Int) async {
        guard let id = seance.enCours else { return }
        dire("quelqu'un refuse \(court(id))")
        suivie = nil
        c.seance.refuser()
        refusees.insert(id)
        exiger("arrêt", await attendre(15) { seance.etat == .refus(id) }, "15 s après un refus, l'écran dit \(seance.etat)")
        // Avant toute réponse, même sur un disque plein.
        let statut = catalogue[id]?.statut
        exiger("un refus reste un refus", statut == .refusee || cachette != nil, "\(court(id)) est \(String(describing: statut))")
        repondreAuRefus(id, y)
    }

    private func repondreAuRefus(_ id: UUID, _ y: Int) {
        let carte = seance.etat == .refus(id)
        if y % 3 == 0 {
            dire("tout supprimer \(court(id))")
            if carte { seance.toutSupprimer(id) } else { catalogue.supprimer(id) }
            constaterLaSuppression(id)
        } else if y % 3 == 1 {
            dire("garder ce qui précède le refus de \(court(id))")
            if carte { seance.garder(id) } else { c.preparer(id) }
            if catalogue[id]?.statut == .acceptee { refusees.remove(id) }
        }
    }

    private func repondreALaCarte(_ x: Int) {
        if let id = seance.enCours {
            guard seance.etat == .enregistre(id), [.visioAPrevenir, .visioEntendue].contains(seance.alerte) else { return }
            dire("les participants à distance sont prévenus")
            return prevenir(id, seance.prevenir)
        }
        if case .suite(let suite)? = Panneau(seance) {
            dire("répondre à la carte \(suite)")
            switch suite {
            case .coupee(let id, _): seance.garder(id)
            default: seance.fermerLaSuite()
            }
        } else if let r = choisir(catalogue.reunions.filter { $0.statut == .interrompue }, x), seance.etat != .rappel(suiteDe: r.id) {
            dire("répondre à la coupure de \(court(r.id))")
            if r.duree > 0, catalogue.presences[r.id]?.son == true { return c.preparer(r.id) }
            sonRendu.insert(r.id)
            c.garderLesNotes(r.id)
        }
    }

    // MARK: Visio et temps

    private func changerDeVisio(_ x: Int, _ y: Int) async {
        if let a = appel, y % 4 == 0 {
            dire("le réseau coupe quelques secondes")
            let avant = seance.etat
            await ecouter(nil)
            // Dix secondes sans micro, et six avant que l'écoute dise son retour.
            await laisserPasser(1 + x % 16)
            await ecouter(a)
            if let id = seance.enCours { verifierLArrivee(id, meme: avant) }
            if avant != .repos || repondue != a.numero { return }
            return exiger("visio proposée de nouveau", seance.etat == .repos, "la personne avait répondu, et l'écran dit \(seance.etat)")
        }
        if appel != nil, y % 4 != 3 {
            dire("la visio se termine")
            await ecouter(nil)
            // À distance, la question de fin s'affiche. La personne y répond parfois tout de suite.
            if distance != nil, x % 3 == 0 { await arreter(x / 3) }
            return
        }
        appels += 1
        let application = ["com.microsoft.teams2", "us.zoom.xos"][x % 2]
        // La même application qui rappelle aussitôt ne se distingue pas d'une coupure de réseau.
        if derniere == application {
            if appel != nil { await ecouter(nil) }
            await laisserPasser(17)
        }
        // Une réunion autour d'une table, puis une application qui prend le micro.
        if distance == nil, disque == nil, cachette == nil, seance.enCours != nil, y / 4 % 2 == 0 {
            dire("la réunion dure depuis trois minutes de plus")
            try? banc.enregistreur.ecrire(180)
        }
        let duree = banc.enregistreur.niveaux.duree
        dire("une visio commence dans \(application)")
        await ecouter(Appel(application: application, numero: appels, duree: duree))
        guard let id = seance.enCours else { return }
        let confirmee = confirmee.map { horloge - $0 < 600 } == true
        verifierLArrivee(
            id, meme: arretDemande != nil ? .arretPropose(id, .clic) : confirmee ? .enregistre(id) : .arretPropose(id, .visioReprise))
        if sansAccord == nil { repondue = appels }
        if distance == nil, y % 5 == 0 { await reglerLaDistance(1) }
        // Autour d'une table, l'application lâche souvent le micro sans que personne regarde le Mac. Trois minutes en font une réunion
        // à distance, si elle était là au départ.
        if distance == nil, y / 8 % 2 == 0 {
            await laisserPasser([10, 179, 180, 400][x / 2 % 4])
            await ecouter(nil)
            await laisserPasser(601)
        } else if seance.etat == .arretPropose(id, .autreVisio), x % 4 < 2 {
            await arreter(0)
        } else if x % 3 == 0 {
            // Et la personne répond souvent tout de suite.
            await arreter(x / 3)
        }
    }

    /// Ce que dit l'écran quand une application prend le micro. `meme` : si c'est celle de la réunion qui revient.
    private func verifierLArrivee(_ id: UUID, meme: EtatSeance) {
        guard let appel, let reunion = distance?.appel else { return }
        let etat = seance.etat
        if Visio.estLaMeme(reunion.application, appel.application) {
            distance?.fin = nil
            // Après « Arrêter », c'est sans doute la réunion suivante : ses participants sont à prévenir.
            if prevenues.contains(reunion.numero), arretDemande == nil { prevenues.insert(appel.numero) }
            exiger("retour de la visio", etat == meme, "l'écran dit \(etat) au lieu de \(meme)")
        } else if banc.enregistreur.sonDuMacOuvert {
            exiger("autre visio enregistrée sans question", etat == .arretPropose(id, .autreVisio), "\(appel.application) : \(etat)")
        } else {
            let permis = [.enregistre(id), .arretPropose(id, .visioTerminee), .arretPropose(id, .clic)].contains(etat)
            exiger("question sans objet", permis, "\(appel.application) n'est pas enregistrée, et l'écran dit \(etat)")
        }
        question = (etat, horloge)
        if etat == .arretPropose(id, .autreVisio) { sansAccord = (id, appel.duree, true) }
        if etat == .arretPropose(id, .visioReprise) { sansAccord = (id, appel.duree, false) }
    }

    private func ecouter(_ suivant: Appel?) async {
        banc.ecoute.visio(suivant != nil, suivant?.application ?? "")
        await pause(0.02)
        if let suivant {
            // Le micro n'est dit lâché qu'après seize secondes : la fois d'avant, elles ont été comptées à tort.
            tenues[suivant.application]? -= 16
            if banc.enregistreur.niveaux.duree <= 180 { auDepart.insert(suivant.application) }
        } else {
            // L'autre visio s'en va avant sa minute : rien ne s'arrête, et rien n'est coupé.
            sansAccord = nil
            if let distance, distance.fin == nil { self.distance?.fin = horloge }
            if let id = seance.enCours, distance != nil {
                let dite = seance.etat == .arretPropose(id, arretDemande == nil ? .visioTerminee : .clic)
                exiger("fin de la visio", dite, "l'écran dit \(seance.etat)")
            }
        }
        appel = suivant
        derniere = suivant?.application ?? derniere
        observer()
    }

    /// Dans les réglages, la proposition et l'essai du son du Mac. Pendant une réunion, le bouton de l'alerte.
    private func reglerLaDistance(_ y: Int) async {
        guard sain else { return }
        if y % 3 == 0 {
            if case .proposee = seance.etat { return }
            let voulue = catalogue.reglages.proposerADistance != true
            dire("\(voulue ? "cocher" : "décocher") la proposition d'enregistrer")
            return catalogue.regler { $0.proposerADistance = voulue }
        }
        dire("autoriser le son du Mac\(seance.enCours == nil ? "" : " pendant la réunion")")
        sonDuMacDemande = true
        guard seance.enCours != nil else { return catalogue.noterLEssai(recu: true) }
        seance.relancerLaVisio()
        exiger("son du Mac", await attendre(5) { seance.signaux.macOuvert }, "ouvert à la demande de la personne, et l'écran ne le sait pas")
        await laisserPasser(1)
        exiger("son du Mac", catalogue.sonDuMacRecu, "reçu, et l'essai reste à refaire")
    }

    private func laisserPasser(_ secondes: Int) async {
        dire("\(secondes) secondes passent")
        for _ in 0..<secondes { await battre() }
    }

    /// On parle autour, et personne ne revient.
    private func oublierLeMac() async {
        guard seance.enCours != nil else { return }
        dire("huit heures passent")
        sautees = 28_800 - ecrites
        banc.enregistreur.sauter(sautees)
        await battre()
    }

    /// Une pause, ou une salle vide. Puis quelqu'un reparle.
    private func seTaire(_ secondes: Int, puisDormir sommeil: Double? = nil) async {
        dire("plus personne ne parle pendant \(secondes) secondes")
        for _ in 0..<secondes {
            banc.enregistreur.silence += 1
            await battre()
        }
        if let sommeil { await dormir(sommeil) }
        banc.enregistreur.silence = 0
        await battre()
    }

    /// Une seconde passe.
    func battre() async {
        await seance.battre()
        horloge += 1
        if let id = seance.enCours, let appel {
            tenues[appel.application, default: 0] += 1
            if tenues[appel.application, default: 0] >= 180 {
                visios[id] = visios[id] == true || sain
                if distance == nil, auDepart.contains(appel.application) { distance = (appel, nil) }
            }
        }
        observer()
        controlerLesDelais()
        // On parle encore dix minutes après la fin de l'appel : la réunion se tient autour d'une table, et y reste. Un appel qui revient
        // ensuite n'est pas du départ, même si l'enregistreur d'essai annonce encore moins de trois minutes de son.
        if let question, question.etat == seance.enCours.map({ .arretPropose($0, .visioTerminee) }),
            horloge - (distance?.fin ?? question.depuis) >= 600 {
            (distance, auDepart) = (nil, [])
        }
    }

    // MARK: Lire et corriger

    private func numeroter(_ texte: String) -> String {
        compteur += 1
        return "\(texte) \(String(format: "%04d", compteur))"
    }

    /// Un texte n'est promis que si l'écran le montre.
    private func retenir(_ texte: String, _ id: UUID, _ place: Ecrit.Place) {
        let e = Ecrit(reunion: id, place: place)
        if aLEcran(e) == texte { ecrits[e] = texte }
    }

    private func oublier(_ id: UUID, _ quoi: (Ecrit.Place) -> Bool = { _ in true }) {
        for e in ecrits.keys where e.reunion == id && quoi(e.place) { ecrits[e] = nil }
    }

    func oublierLaTranscription(_ id: UUID) {
        oublier(id) { if case .replique = $0 { true } else { false } }
        paroles[id] = nil
    }

    func constaterLaSuppression(_ id: UUID) {
        guard catalogue[id] == nil else { return }
        supprimees.insert(id)
        oublier(id)
        (noms[id], paroles[id]) = (nil, nil)
        refusees.remove(id)
        avecSon.remove(id)
    }

    private func ecrire(_ x: Int, _ y: Int) {
        guard let r = choisir(catalogue.reunions.filter { $0.statut == .acceptee || $0.id == seance.enCours }, x) else { return }
        if y % 3 == 0 {
            let titre = numeroter("Titre")
            dire("renommer \(court(r.id)) en « \(titre) »")
            c.renommer(r.id, titre)
            retenir(titre, r.id, .titre)
        } else {
            let note = numeroter("Note")
            dire("noter « \(note) » dans \(court(r.id))")
            catalogue.noter(note, pour: r.id)
            retenir(note, r.id, .notes)
        }
    }

    /// La question reste parfois ouverte pendant d'autres gestes.
    private func supprimer(_ x: Int, _ y: Int) {
        guard let q = confirmation ?? choisir(catalogue.reunions, x).map({ Confirmation.supprimer($0.id, c) }), let id = q.reunion
        else { return }
        if confirmation == nil, y % 4 == 0 {
            confirmation = q
            return dire("ouvrir la question de suppression de \(court(id))")
        }
        confirmation = nil
        dire("supprimer \(court(id))")
        let enregistree = id == seance.enCours
        q.action()
        exiger("suppression pendant l'enregistrement", !enregistree || catalogue[id] != nil, "\(court(id)) s'enregistre et a été supprimée")
        constaterLaSuppression(id)
    }

    /// La même fiche reste ouverte tant que la personne ne change pas de réunion.
    private func ouvrirLaFiche(_ x: Int) -> Lecture? {
        guard let r = choisir(catalogue.reunions.filter { catalogue.presences[$0.id]?.transcription == true }, x) else { return nil }
        if fiche?.id != r.id { (fiche, cle) = (Lecture(c, reunion: r.id), nil) }
        if cle != fiche?.cle {
            fiche?.charger()
            cle = fiche?.cle
        }
        return fiche
    }

    private func seServirDeLaFiche(_ g: Int, _ x: Int, _ y: Int) {
        guard let f = ouvrirLaFiche(x) else { return }
        let id = f.id, version = f.compteRendu?.version, phrase = choisir(f.transcription?.visibles ?? [], y)
        switch g {
        case 55..<59:
            guard let version else { return }
            let texte = numeroter("Point")
            dire("corriger une décision de \(court(id)), version \(version) : « \(texte) »")
            f.commencerLaCorrection()
            f.corriger { (r: inout CompteRendu) in r.decisions[0].texte = texte }
            f.terminerLaCorrection()
            retenir(texte, id, .decision(version))
        case 59..<62:
            guard let phrase, let rang = f.transcription?.repliques.firstIndex(of: phrase) else { return }
            let texte = numeroter("Phrase")
            dire("corriger une phrase de \(court(id)) à \(phrase.debut) s : « \(texte) »")
            f.corriger { (t: inout Transcription) in t.repliques[rang].corriger(texte) }
            retenir(texte, id, .replique(phrase.piste, phrase.debut))
        case 62..<66: if let phrase { supprimer(phrase, f, etLeSon: y % 2 == 0) }
        case 66..<68:
            guard f.peutRediger, let modele = choisir(ModeleCompteRendu.tous, y) else { return }
            dire("rédiger à nouveau \(court(id))")
            f.rediger(modele)
        case 68..<69:
            dire("supprimer la transcription de \(court(id))")
            sonRendu.insert(id)
            Confirmation.transcription(f).action()
            oublierLaTranscription(id)
        case 69..<70:
            guard let version else { return }
            dire("supprimer la version \(version) de \(court(id))")
            Confirmation.version(f).action()
            oublier(id) { $0 == .decision(version) }
        default:
            guard version != nil || f.presence.son else { return }
            dire(version == nil ? "supprimer le son de \(court(id))" : "marquer \(court(id)) comme relu")
            if version == nil { f.supprimerLeSon() } else { f.marquerRelu() }
            if catalogue[id]?.sonInutileLe != nil { sonRendu.insert(id) }
        }
    }

    private func supprimer(_ r: Replique, _ f: Lecture, etLeSon: Bool) {
        let question = Confirmation.passage(r, f), autre = etLeSon ? question.autre : nil
        let mots = try? DossierReunion(racine: cachette ?? dossier, id: f.id).lire(MotsTranscrits.self, .mots)
        dire("supprimer le passage à \(r.debut) s de \(court(f.id))\(autre == nil ? "" : ", et le son")")
        if autre != nil { sonRendu.insert(f.id) }
        (autre?.action ?? question.action)()
        guard let reste = f.transcription, !reste.repliques.contains(r) else { return }
        oublier(f.id) { $0 == .replique(r.piste, r.debut) }
        guard let mots, paroles[f.id] != nil else { return }
        _ = mots.encoreDans(reste) { piste, mot in paroles[f.id]?[piste, default: []].append(mot) }
    }

    private func nommer(_ x: Int, _ y: Int) {
        guard let r = choisir(catalogue.reunions.filter { catalogue.presences[$0.id]?.transcription == true }, x),
            let n = Nommage(c, reunion: r.id)
        else { return }
        let valides = n.dejaValides
        for (rang, v) in n.voix.enumerated() { n.noms[v.id] = ["Karim", "Sophie", "Karine", "Luc"][(rang + y) % 4] }
        if let mienne = choisir(n.voix.filter(n.peutEtreMoi), x) { n.cEstMoi(mienne) }
        if y % 2 == 0 {
            dire("noms de \(court(r.id)) : \(valides ? "annuler" : "plus tard")")
            n.remettre()
            exiger("annuler les noms", !valides || catalogue[r.id]?.noms == r.noms, "\(r.noms) devient \(catalogue[r.id]?.noms ?? [:])")
        } else {
            dire("noms de \(court(r.id)) : \(n.enregistrer() ? "enregistrés" : "refusés")")
        }
        if catalogue[r.id]?.noms == n.nomsRetenus { noms[r.id] = n.nomsRetenus }
        // La personne revient parfois aussitôt sur ses noms, puis annule.
        if y % 4 == 1, n.dejaValides { nommer(x, y + 1) }
    }

    private func ajouterUneVoix(_ x: Int) async {
        // Redécouper avant que la marche ait complété les mots ferait passer les autres pour des passages supprimés.
        let completes = catalogue.reunions.filter { c.voixANommer($0) && paroles[$0.id] != nil }
        guard let r = choisir(completes, x), let n = Nommage(c, reunion: r.id), let piste = choisir(n.pistesARedecouper, x / 7)
        else { return }
        dire("il manque quelqu'un dans \(court(r.id)), piste \(piste)")
        await borner(20, "l'ajout d'une voix") { await n.preparerApercu(piste) }
        guard n.apercu != nil else { n.fermer(); return }
        n.appliquerApercu()
        n.fermer()
        // La fiche relit la transcription quand cette feuille se ferme.
        cle = nil
        // Annoncé à l'écran : les paroles de cette piste sont refaites.
        oublier(r.id) { if case .replique(piste, _) = $0 { true } else { false } }
    }

    // MARK: Exporter, chercher

    private func exporter(_ x: Int, _ y: Int) async {
        guard let f = ouvrirLaFiche(x) else { return }
        let choix = ChoixExport(f.presence, partie: ChoixExport.Partie.allCases[y % ChoixExport.Partie.allCases.count])
        let document = (disque?.racine ?? banc.racine).appending(path: "export.docx")
        dire("exporter \(court(f.id)) : \(choix.partie)")
        let questions = Export.Questions(destination: { _ in document }, accepterLaSortie: { true }, choisirAilleurs: { false })
        guard await Export(f).lancer(choix, questions), let word = try? NSAttributedString(url: document, documentAttributes: nil).string
        else { return exiger("export", plein, "le document n'est pas écrit") }
        try? FileManager.default.removeItem(at: document)
        let decision = f.compteRendu.flatMap { ecrits[Ecrit(reunion: f.id, place: .decision($0.version))] } ?? ""
        if choix.avecResume {
            exiger("export", decision.isEmpty || word.contains(decision), "« \(decision) » manque")
        } else if choix.partie == .taches {
            exiger("export", word.contains("Tâches") && (decision.isEmpty || !word.contains(decision)), "portée erronée")
        }
        exiger("export", !word.contains("Note 0") && !word.contains("⟦"), "le document contient une note privée ou une marque")
    }

    private func chercher(_ x: Int) async {
        // Une décision ne se trouve que dans la version affichée.
        let presents = ecrits.filter { e, texte in !texte.hasPrefix("Point") && surLeDisque(e) == texte }
        guard sain, let (e, texte) = choisir(presents.sorted { $0.value < $1.value }, x) else { return }
        dire("chercher « \(texte) »")
        let fouille = Fouille()
        await fouille.chercher(texte, c.recherche, apres: .zero)
        let trouvees = ResultatsDeReunion.former(fouille.trouves?.trouvailles ?? [], catalogue).map(\.id)
        exiger("recherche", trouvees == [e.reunion], "« \(texte) » de \(court(e.reunion)) se trouve dans \(trouvees.map(court))")
    }

    // MARK: Le Mac

    private func commanderAvantLaMiseEnPlace() {
        guard sain, seance.etat.libre else { return }
        dire("Cmd N avant la fin de la mise en place")
        var ouverte = false
        c.aiguillage.ouvrirMiseEnPlace = { ouverte = true }
        catalogue.regler { $0.accueil = 3 }
        c.terminerLaMiseEnPlace()
        exiger("mise en place", ouverte && seance.etat == .repos, "Cmd N donne \(seance.etat), mise en place ouverte : \(ouverte)")
        catalogue.regler { $0.accueil = 5 }
    }

    /// Ce que laisse une écriture coupée. Jamais dans une réunion en préparation : le moteur donnerait ce fichier pour le sien.
    private func laisserUnReste(_ x: Int, heures: Double) {
        let calmes = catalogue.reunions.filter { c.atelier.etats[$0.id] == nil }
        guard !plein, cachette == nil, let r = choisir(calmes, x) else { return }
        let reste = c.rangement.dossier(r.id).url.appending(path: ".transcription.json.partiel")
        try? Data("à moitié".utf8).write(to: reste)
        try? FileManager.default.setAttributes([.modificationDate: Date.now - heures * 3600], ofItemAtPath: reste.path)
    }

    private func purger(_ x: Int, _ y: Int) async {
        laisserUnReste(x, heures: 2)
        await dormir([240, 720][y % 2])
        if y % 4 == 0 { await seTaire(5, puisDormir: 420) }
        dire("la purge passe")
        a.purger()
    }

    /// Dix minutes au plus : la suite est enregistrée. Plus longtemps, la réunion finit où le Mac s'est endormi. Deux sommeils sans une
    /// parole entre eux n'en font qu'un.
    private func dormir(_ secondes: Double) async {
        dire("le Mac dort \(Int(secondes)) secondes")
        guard let id = seance.enCours else { return }
        let place = banc.enregistreur.niveaux.duree
        if let s = sommeil, place - silence <= s.reveil {
            sommeil = (s.debut, s.secondes + secondes, place)
        } else {
            sommeil = (place, secondes, place)
        }
        guard let sommeil else { return }
        let finie = sommeil.secondes > 600, notes = catalogue[id]?.incidents.count, reveil = Date.now
        if finie {
            suivie = nil
            if sansAccord?.autre != true { entiere = (id, sommeil.debut) }
        }
        banc.enregistreur.signaler(.veille(debut: reveil - secondes, fin: reveil))
        let dite = await attendre(5) { finie ? seance.enCours == nil : !sain || catalogue[id]?.incidents.count != notes }
        exiger("veille", dite && (finie ? !sain || Panneau(seance)?.coupee == id : seance.enCours == id), "\(sommeil), \(seance.etat)")
    }

    private func remplirOuLiberer() async {
        guard let disque, cachette == nil else { return }
        dire(plein ? "faire de la place" : "un autre programme remplit le disque")
        if plein {
            liberer()
            c.reparer(.disque)
        } else {
            disque.remplir()
            plein = true
        }
        await pause(0.1)
    }

    private func liberer() {
        try? disque?.liberer()
        plein = false
    }

    private func deplacerLeDossier(_ y: Int) async {
        if let cachette {
            dire("le dossier des réunions revient")
            try? FileManager.default.removeItem(at: dossier)
            try? FileManager.default.moveItem(at: cachette, to: dossier)
            self.cachette = nil
            c.reparer(.dossier)
            // Ce qui attendait le dossier s'écrit dans la seconde.
            await battre()
        } else if !plein {
            dire("le dossier des réunions disparaît")
            let ailleurs = dossier.deletingLastPathComponent().appending(path: "ailleurs", directoryHint: .isDirectory)
            guard (try? FileManager.default.moveItem(at: dossier, to: ailleurs)) != nil else { return }
            cachette = ailleurs
            if y % 2 == 0 { await arreterDeForce() }
        }
        await pause(0.1)
    }

    /// Plus rien ne retient la file : tout doit finir.
    private func laisserTravailler() async {
        try? banc.consigne(ordinaire)
        if cachette != nil { await deplacerLeDossier(0) }
        if plein { await remplirOuLiberer() }
        if muet { await rouvrir() }
        guard !fige, seance.enCours == nil else { return }
        dire("laisser travailler")
        if appel != nil { await ecouter(nil) }
        let atelier = c.atelier
        atelier.demarrer()
        let fini = await attendre(30) {
            for (id, etat) in atelier.etats {
                if case .arretee = etat.activite { atelier.reessayer(id) }
                if case .enAttente(.memoire) = etat.activite { atelier.insister(id) }
            }
            return atelier.etats.isEmpty && enRetard.isEmpty
        }
        exiger("préparation", fini, "rien ne la retient : \(enRetard), \(atelier.etats), \(atelier.mac), \(catalogue.problemes)")
    }

    private var enRetard: [String] {
        catalogue.reunions.filter { r in
            guard r.statut == .acceptee, let p = catalogue.presences[r.id] else { return false }
            return p.transcription ? r.versionVoulue > (p.versions.last ?? 0) : p.son
        }.map { r in
            let (p, parole) = (catalogue.presences[r.id], r.controle.map { "\($0.parole)" } ?? "sans contrôle")
            return "\(court(r.id)), \(r.duree) s, parole \(parole), version \(r.versionVoulue) voulue, \(String(describing: p)), "
                + "abîmée : \(catalogue.illisibles.contains(r.id))"
        }
    }

    // MARK: Quitter et rouvrir

    private func fermer(_ application: Application) async {
        await borner(15, "la sortie") { await application.arreter() }
        exiger("après la sortie", banc.moteursVivants == 0 && !banc.enregistreur.actif, "un moteur ou l'enregistreur travaille encore")
    }

    private func rouvrir(apres jours: Double = 0, coupure: Bool = false, _ y: Int = 1) async {
        // La personne quitte parfois avant d'avoir remis le dossier.
        let absent = cachette != nil && !coupure && y % 2 == 0
        if !absent, cachette != nil { await deplacerLeDossier(0) }
        dire((coupure ? "coupure de courant" : "quitter") + (absent ? ", le dossier revient" : "")
            + (jours > 0 ? ", \(jours) jours passent" : "") + ", rouvrir")
        var perte = coupure && !sain
        if coupure {
            // Les derniers textes ont eu leur seconde de calme.
            await pause(0.2)
            laisserUnReste(y, heures: 0.1)
        } else {
            let question = a.questionDeSortie
            if let id = seance.enCours {
                let limite = catalogue[id]?.sonAuPlusTard ?? .distantPast
                exiger("sortie", question == .enregistrement(redige: true, limite: limite), "question : \(String(describing: question))")
            }
            perte = question == .modifications || absent
            await fermer(a)
        }
        guard !fige else { return }
        if absent, let cachette {
            exiger("dossier recréé", (try? FileManager.default.moveItem(at: cachette, to: dossier)) != nil, "l'application fermée l'a refait")
            self.cachette = nil
        }
        // Avancer les dates réécrit les fiches : il y faut de la place.
        if plein, jours > 0 || y % 2 == 0 { liberer() }
        let (ancienne, ancien) = (a, dossier)
        rang += 1
        dossier = ancien.deletingLastPathComponent().appending(path: "marche-\(rang)", directoryHint: .isDirectory)
        do {
            // Un autre dossier pour le programme suivant : l'ancien ne peut plus rien y écrire, et son verrou ne compte plus.
            try FileManager.default.moveItem(at: ancien, to: dossier)
            let verrou = dossier.appending(path: ".verrou")
            try? FileManager.default.removeItem(at: verrou)
            // Un vrai programme aurait gardé le sien : sur un disque plein, un neuf ne se crée pas toujours.
            if plein, !FileManager.default.createFile(atPath: verrou.path, contents: nil) { liberer() }
            if coupure { await fermer(ancienne) }
            exiger("dossier recréé", !FileManager.default.fileExists(atPath: ancien.path), "l'application fermée a refait son dossier")
            for id in reunionsSurLeDisque {
                if jours > 0, lue(id) != nil { try vieillir(sur(id), jours: jours) }
                if let r = lue(id) { noterLesEcheances(r) }
            }
            ouverture = .now
            a = try banc.ouvrir(dans: dossier)
        } catch {
            fige = true
            return exiger("relance", false, "l'application ne s'ouvre plus : \(error)")
        }
        regler()
        try? banc.consigne(ordinaire)
        (muet, fiche, cle, confirmation, sansAccord, repondue) = (false, nil, nil, nil, nil, nil)
        (suivie, distance, entiere, question) = (nil, nil, nil, nil)
        await pause(0.02)
        controlerLesRestes()
        // Prévenue, la personne a quitté quand même : seul ce qui est sur le disque compte.
        guard perte else { return }
        ecrits = ecrits.filter { surLeDisque($0.key) == $0.value }
        paroles = paroles.mapValues { _ in [:] }
    }
}
