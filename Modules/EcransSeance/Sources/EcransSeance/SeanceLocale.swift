import Foundation
import Noyau
import Observation

/// Tient le déroulé d'un enregistrement : proposition, rappel, incidents, question de fin, refus.
@MainActor @Observable
public final class SeanceLocale: Seance {
    /// Ce qui reste à dire une fois l'enregistrement arrêté.
    package enum Suite: Equatable {
        case enPreparation(UUID)
        case arretDeSecours(UUID, ArretSeul, heure: Date)
        case disquePlein(UUID)
        /// Arrêt involontaire : la personne choisit de reprendre ou de rédiger. `endormiLe` : le Mac s'est mis en veille.
        case coupee(UUID, endormiLe: Date? = nil)
        case tropCourte(UUID)
        /// L'enregistreur n'a rien entendu. Le son est préparé quand même : lui seul prouve qu'il n'y a pas de parole.
        case sansParole(UUID)
        /// La fin de l'enregistrement attend de la place sur le disque pour entrer dans la fiche.
        case nonRangee
        case supprimee
        /// La réponse est donnée, mais des fichiers résistent. Le catalogue réessaie, et enregistrer redevient possible.
        case suppressionRefusee(UUID)

        /// Une bonne nouvelle s'efface seule. Une question ou un problème attend la personne.
        fileprivate var passagere: Bool {
            switch self {
            case .enPreparation, .supprimee: true
            default: false
            }
        }
    }

    private enum Raison {
        case reponse, refus, fermeture, secours(ArretSeul), veille(Veille), arretForce(ErreurReunions)

        var veille: Veille? { if case .veille(let v) = self { v } else { nil } }
    }

    /// Un sommeil du Mac. Deux sommeils entre lesquels personne n'a parlé n'en font qu'un.
    private struct Veille {
        let debut: Date
        /// Seconde de la prise où il commence.
        let position: Double
        var secondes = 0.0
        /// Seconde de la prise au dernier réveil.
        var reveil = 0.0
    }

    /// Ce que l'arrêt écrit dans la fiche.
    private struct Arret {
        let reunion: UUID
        let raison: Raison
        let heure: Date
        let secondes: Double
        /// Au-delà, le son vient d'une visio dont personne n'a dit les participants prévenus, ou du réveil du Mac : il ne sera pas gardé.
        let jusqua: Double?
        /// Ce que dira l'écran si la réunion part à la préparation.
        let suite: Suite

        func ranger(dans r: inout Reunion, duree: Double) {
            r.prises[r.prises.count - 1].duree = duree
            // Noté pendant un bref réveil, après la fin du son. Sa place le dit : relue du disque, une date a perdu ses décimales.
            let finDuSon = r.position(dePrise: r.prises[r.prises.count - 1].numero) + duree
            if raison.veille != nil { r.incidents.removeAll { $0.position >= finDuSon } }
            for i in r.incidents.indices where r.incidents[i].fin == nil { r.incidents[i].fin = heure }
            if case .refus = raison { r.refuseLe = r.refuseLe ?? heure }
            r.statut = switch raison {
            case .refus: .refusee
            case .veille: .interrompue
            case .arretForce(let erreur) where erreur != .disquePlein: .interrompue
            default: .acceptee
            }
        }
    }

    /// Une application de la liste connue qui tient le micro, ou la dernière à l'avoir tenu.
    private struct Appel {
        /// `nil` : elle le tenait déjà quand la nôtre s'est ouverte, et l'écoute ne l'a pas encore nommée.
        var application: String?
        /// Seconde de la prise où il commence.
        var position = 0.0
        /// Battement où l'écoute l'a vu fini.
        var fin: Int?
        /// Ce que l'écran demande tant que ses participants ne savent pas que la réunion est enregistrée. `nil` : ils le savent.
        var aPrevenir: Alerte?
        /// La même application est revenue après un moment, et la personne n'a pas encore dit si c'est la même réunion.
        var aConfirmer = false
        /// La personne a répondu à la proposition, ou enregistrait déjà : ne plus la lui faire.
        var repondu = false

        var famille: String? { application.flatMap(Visio.famille) }
    }

    private static let demarrageMaximal = 15.0
    private static let messageVisible = 5

    package private(set) var signaux = Signaux()
    /// Secondes déjà enregistrées dans cette prise.
    package private(set) var duree = 0.0
    /// Secondes depuis la dernière parole, ou depuis le dernier « Continuer » : un clic prouve aussi que quelqu'un est là.
    package private(set) var silence = 0.0
    package private(set) var place: Place
    package private(set) var demarrageRate = false
    package private(set) var arretEnCours = false
    /// Panneau déplié : le message du rappel, puis le titre et les notes de la petite fenêtre. Toujours replié au départ, pour ne pas
    /// montrer les notes pendant un partage d'écran.
    package var depliee = false

    /// Choix propre à cette prise. Un ancien essai ou un refus n’ouvre jamais la piste tout seul.
    package var inclureSonDuMac = false
    package var sonDuMacPrevu: Bool { inclureSonDuMac && catalogue.sonDuMacRecu }

    /// L’accord pour une réunion personnelle ne se mémorise jamais dans les réglages.
    private let usage: ProfilLivraison
    package var accordPersonnel = false
    package var accordSuffisant: Bool { usage != .personnel || accordPersonnel }

    // Liée au rappel, jamais aux réglages. Si la réunion à reprendre disparaît, sa valeur disparaît avec elle.
    private var estimation: (id: UUID?, saisie: String) = (nil, "")
    package var nombreSaisi: String {
        get {
            if case .rappel(let id) = etat, id != estimation.id { return "" }
            return estimation.saisie
        }
        set {
            if case .rappel(let id) = etat { estimation = (id, newValue) }
        }
    }

    private var nombrePrevu: Int? {
        let valeur = nombreSaisi.trimmingCharacters(in: .whitespacesAndNewlines)
        guard valeur.allSatisfy(\.isNumber), let n = Int(valeur), n > 0 else { return nil }
        return n
    }

    package var nombreInvalide: Bool {
        !nombreSaisi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && nombrePrevu == nil
    }

    private var appel: Appel? { didSet { battreSiBesoin() } }
    /// L'appel qui est la réunion elle-même, gardé quand une autre application prend sa place. `nil` : elle se tient autour d'une table,
    /// personne n'y regarde le Mac, et les applications ne demandent rien.
    private var distance: Appel?
    private var phase = EtatSeance.repos { didSet { battreSiBesoin() } }
    private var reste: Suite? { didSet { battreSiBesoin() } }
    /// Refusé par un disque plein, et retenté chaque seconde : sinon la durée, ou un refus, seraient perdus.
    private var aEcrire: Arret? { didSet { battreSiBesoin() } }

    private let catalogue: Catalogue
    private let enregistreur: any Enregistreur
    private let atelier: any Atelier
    @ObservationIgnored private let octetsLibres: @MainActor () -> Int64
    @ObservationIgnored private let battement: Duration?
    @ObservationIgnored private var coeur: Task<Void, Never>?
    @ObservationIgnored private var fin: Task<Void, Never>?
    /// Un refus passe avant toute autre raison, même si l'arrêt a déjà commencé.
    @ObservationIgnored private var refuse = false
    /// Compte les secondes où le Mac est éveillé : une veille ne fait avancer aucun délai.
    @ObservationIgnored private var battements = 0
    /// Battement d'où part le délai de la phase en cours.
    @ObservationIgnored private var origine = 0
    @ObservationIgnored private var finDuMessage = 0
    /// Secondes où chaque famille d'applications a tenu le micro dans cet enregistrement.
    @ObservationIgnored private var tenues: [String?: Int] = [:]
    /// Celles qui le tenaient au clic, ou l'ont pris peu après : c'est peut-être la réunion qu'on enregistre.
    @ObservationIgnored private var auDepart: Set<String?> = []
    @ObservationIgnored private var veille: Veille?
    /// Battement du dernier « Continuer ».
    @ObservationIgnored private var reponse = -Double.infinity
    /// Battement du clic sur « Arrêter », tant que la personne n'a pas répondu.
    @ObservationIgnored private var arretDemande: Int?
    /// « C'est la même réunion » vaut dix minutes, jusqu'à ce battement.
    @ObservationIgnored private var memeReunionJusqua = 0
    /// La fiche avant la suite d'une réunion coupée, pour la rendre intacte si le démarrage échoue.
    @ObservationIgnored private var avant: Reunion?

    /// `battement` : une seconde, ou `nil` dans les essais qui font avancer le temps eux-mêmes, avec `battre()`.
    public init(
        catalogue: Catalogue, enregistreur: any Enregistreur, ecoute: any EcouteVisio, atelier: any Atelier,
        usage: ProfilLivraison, octetsLibres: @escaping @MainActor () -> Int64, battement: Duration?
    ) {
        self.usage = usage
        self.catalogue = catalogue
        self.enregistreur = enregistreur
        self.atelier = atelier
        self.octetsLibres = octetsLibres
        self.battement = battement
        place = Place(octets: octetsLibres())
        appel = ecoute.enCours ? Appel() : nil
        // Application fermée sans réponse après un refus : la question revient.
        phase = refusSansReponse
        let evenements = ecoute.evenements()
        Task { [weak self] in for await e in evenements { self?.visio(e) } }
    }

    // MARK: Seance

    /// Une réunion refusée peut disparaître sans réponse, par la purge : la question n'a alors plus d'objet.
    public var etat: EtatSeance {
        switch phase {
        case .refus(let id) where catalogue[id] == nil: .repos
        // Supprimée pendant que le rappel était ouvert : c'est une autre réunion qui commencera.
        case .rappel(let id?) where catalogue[id]?.statut != .interrompue: .rappel(suiteDe: nil)
        default: phase
        }
    }

    public func demander(suiteDe reunion: UUID?) {
        if let reunion, catalogue[reunion]?.statut != .interrompue { return }
        switch etat {
        case .rappel where reunion == nil: break
        case .repos, .proposee, .rappel:
            accordPersonnel = false
            (demarrageRate, depliee, inclureSonDuMac) = (false, false, catalogue.sonDuMacRecu)
            mesurerLaPlace()
            estimation = (reunion, reunion.flatMap { catalogue[$0]?.participantsPrevus }.map(String.init) ?? "")
            phase = .rappel(suiteDe: reunion)
        default: break
        }
    }

    public func demanderArret() {
        if case .enregistre(let id) = phase { proposerArret(id, .clic) }
    }

    /// Le refus est écrit avant l'arrêt du son : si l'application disparaît entre les deux, il n'est pas oublié.
    public func refuser() {
        if let id = enCours { catalogue.refuser(id) }
        Task { await arreter(.refus) }
    }

    /// L'application se ferme juste après : dernière occasion de ranger ce qui attendait de la place.
    public func arreter() async {
        await arreter(.fermeture)
        if let aEcrire { ecrire(aEcrire) }
    }

    // MARK: Avant l'enregistrement

    package func mesurerLaPlace() { place = Place(octets: octetsLibres()) }

    /// « Pas cette fois », jusqu'à la prochaine visio, ou « Annuler ».
    package func renoncer() {
        switch phase {
        case .proposee, .rappel:
            appel?.repondu = true
            phase = .repos
        default: break
        }
    }

    /// « Tout le monde est prévenu, enregistrer ». Seul chemin vers l'enregistreur : la date du clic entre dans la prise.
    package func confirmer() async {
        guard case .rappel(let suiteDe) = etat, accordSuffisant, !nombreInvalide else { return }
        let prevus = nombrePrevu
        mesurerLaPlace()
        guard !place.insuffisante else { return }
        // La fin de la réunion précédente attend peut-être encore de la place : celle de cette réunion la remplacerait.
        if let aEcrire { ecrire(aEcrire) }
        let clic = Date.now, id = suiteDe ?? UUID()
        avant = suiteDe.flatMap { catalogue[$0] }
        (reste, signaux, duree, silence) = (nil, Signaux(), 0, 0)
        (demarrageRate, refuse, reponse, memeReunionJusqua) = (false, false, -.infinity, 0)
        (distance, tenues, veille, arretDemande) = (nil, [:], nil, nil)
        // Figer la source confirmée avant le premier point de suspension.
        let avecSonDuMac = sonDuMacPrevu
        appel = visioEnCours ? Appel(
            application: appel?.application, aPrevenir: avecSonDuMac ? nil : .visioEntendue, repondu: true) : nil
        auDepart = [appel?.famille]
        origine = .max
        phase = .demarrage(id)

        let prise = PriseDeSon(numero: (avant?.prises.last?.numero ?? 0) + 1, debut: clic, prevenusLe: clic)
        creerLaFiche(id, prise, prevus: prevus)
        guard catalogue[id]?.prises.last?.numero == prise.numero else { return await echouer(id, ouvert: false) }
        atelier.enregistrementEnCours(true)
        do {
            let evenements = try await enregistreur.demarrer(
                dans: catalogue.rangement.dossier(id), prise: prise.numero, micro: microPrefere, visio: appel?.application,
                sonDuMac: avecSonDuMac)
            guard phase == .demarrage(id), !arretEnCours else {
                // Abandonné pendant l'ouverture : ne jamais laisser tourner un enregistrement que l'écran ne montre plus.
                _ = await enregistreur.arreter()
                return
            }
            origine = battements
            Task { [weak self] in
                for await e in evenements { await self?.recevoir(e, id, prise.numero) }
                // Le flux ne finit qu'à l'arrêt. S'il finit avant, plus rien n'est enregistré.
                await self?.recevoir(.arretForce(.ecritureImpossible), id, prise.numero)
            }
        } catch {
            if phase == .demarrage(id) { await echouer(id, ouvert: false) }
        }
    }

    /// Celui des réglages s'il est branché, sinon l'enregistreur choisit.
    private var microPrefere: Micro? {
        catalogue.reglages.micro.flatMap { m in enregistreur.micros().first { $0.id == m.id } }
    }

    private func creerLaFiche(_ id: UUID, _ prise: PriseDeSon, prevus: Int?) {
        guard let avant else {
            return catalogue.ajouter(Reunion(
                id: id, titre: Horaire.titreParDefaut(prise.debut), debut: prise.debut, prises: [prise], visio: false,
                participantsPrevus: prevus))
        }
        catalogue.modifier(id) { r in
            r.statut = .enregistrement
            r.participantsPrevus = prevus
            r.prises.append(prise)
            if let trou = r.incidents.lastIndex(where: { $0.genre == .coupure && $0.fin == nil }) {
                r.incidents[trou].fin = prise.debut
            } else {
                r.incidents.append(Incident(
                    .coupure, debut: avant.fin, fin: prise.debut, position: r.position(dePrise: prise.numero)))
            }
        }
    }

    /// Rien n'a été enregistré : aucune fiche vide ne reste, et une réunion à continuer retrouve son état.
    /// `ouvert` : l'enregistreur a démarré, il faut l'arrêter.
    private func abandonner(_ id: UUID, ouvert: Bool = true, puis etat: EtatSeance = .repos) async {
        guard !arretEnCours else { return }
        arretEnCours = true
        if ouvert { _ = await enregistreur.arreter() }
        if var avant {
            // Un fichier déjà ouvert garde sa place dans la fiche : l'enregistreur refuse d'écraser un numéro pris.
            let dossier = catalogue.rangement.dossier(id)
            if var prise = catalogue[id]?.prises.last, prise.numero != avant.prises.last?.numero,
                Piste.allCases.contains(where: { dossier.existe(.son($0, prise: prise.numero)) }) {
                prise.duree = dossier.duree(prise: prise.numero)
                avant.prises.append(prise)
            }
            catalogue.modifier(id) { $0 = avant }
        } else if catalogue[id] != nil {
            catalogue.supprimer(id)
        }
        atelier.enregistrementEnCours(false)
        phase = etat
        arretEnCours = false
    }

    private func echouer(_ id: UUID, ouvert: Bool = true) async {
        demarrageRate = true
        await abandonner(id, ouvert: ouvert, puis: .rappel(suiteDe: avant?.id))
    }

    // MARK: Pendant

    /// Réunion dont le son s'écrit en ce moment.
    package var enCours: UUID? {
        switch phase {
        case .enregistre(let id), .arretPropose(let id, _): id
        default: nil
        }
    }

    /// Celle qui est à l'écran pendant que le son s'écrit.
    private var question: CauseArret? { if case .arretPropose(_, let cause) = phase { cause } else { nil } }

    /// Montrée dans la petite fenêtre, et sous toute question : elle peut rester des heures à l'écran.
    package var alerte: Alerte? {
        // « Une autre réunion à distance a commencé » demande déjà de prévenir ses participants.
        let aPrevenir = visioEnCours && macEnregistre && question != .autreVisio ? appel?.aPrevenir : nil
        return signaux.alerte(
            memoire: atelier.memoire, catalogue.problemes, visioSansSon: visioEnCours && !macEnregistre, aPrevenir: aPrevenir,
            sousUneQuestion: question != nil)
    }

    /// Sert à gérer les alertes d’appel. Seul un signal pendant la prise confirme le son à l’écran.
    package var macEnregistre: Bool { signaux.macOuvert && (signaux.macEntendu || catalogue.sonDuMacRecu) }

    package func choisir(_ micro: Micro?) { Task { await enregistreur.choisir(micro) } }

    /// Rouvre l'écoute du son du Mac, ou l'ouvre pour la première fois : macOS demande alors l'accès.
    package func relancerLaVisio() {
        if catalogue.reglages.essaiVisio == nil { catalogue.noterLEssai(recu: false) }
        signaux.relancer(maintenant: battements)
        Task { await enregistreur.relancer(.autres) }
    }

    /// L'application ne prévient personne : elle garde l'heure à laquelle quelqu'un l'a fait.
    package static let texteDArrivee = "Noter qu'une personne arrivée est prévenue"

    /// Quelqu'un arrive après le début et vient d'être prévenu à son tour. Faux si le disque refuse de le noter.
    @discardableResult
    package func noterUneArrivee() -> Bool { noter(.rappel, ouvert: false) }

    package var derniereArrivee: Date? { reunion?.incidents.last { $0.genre == .rappel }?.debut }

    private func recevoir(_ evenement: EvenementCapture, _ id: UUID, _ numero: Int) async {
        // Le dernier message d'une prise finie peut arriver quand la suivante a déjà commencé.
        guard !arretEnCours, catalogue[id].map({ $0.prises.last?.numero == numero }) != false else { return }
        if phase == .demarrage(id) {
            switch evenement {
            case .demarre: (phase, depliee) = (.enregistre(id), false)
            case .arretForce: return await echouer(id)
            default: break
            }
        }
        guard phase == .demarrage(id) || enCours == id else { return }
        let ancien = signaux.micro
        signaux.recevoir(evenement, maintenant: battements, branches: enregistreur.micros())
        switch evenement {
        case .micro(let nouveau):
            refermer(.microAbsent)
            refermer(.pisteMuette(.moi))
            // Une fois par micro : une application qui lâche et reprend le sien remplirait la fiche.
            let dejaNote = catalogue[id]?.incidents.contains { $0.genre == .micro(nom: nouveau.nom) } ?? false
            if let ancien, ancien != nouveau, !dejaNote { noter(.micro(nom: nouveau.nom), ouvert: false) }
        case .microAbsent: noter(.microAbsent, ouvert: true)
        case .pisteMuette(let p, let silence):
            // Le silence redit après une relance est déjà compté.
            if noter(.pisteMuette(p), ouvert: true, depuis: silence), p == .autres { tenues[nil, default: 0] += Int(silence) }
        case .pisteRetablie(let p):
            refermer(.pisteMuette(p))
            // Une application absente de la liste a lâché le micro : rien d'autre ne le dira.
            if p == .autres, !visioEnCours { signaux.oublierLaRelance() }
        case .veille(let debut, let fin): await noterLaVeille(de: debut, a: fin)
        case .arretForce(let erreur): await arreter(.arretForce(erreur))
        case .demarre, .ecoute, .autreSon, .disquePresquePlein: break
        }
    }

    /// Fermer son Mac est le geste de fin d'une réunion : rouvert plus tard, il ne doit pas se remettre à enregistrer.
    private func noterLaVeille(de debut: Date, a fin: Date) async {
        // Personne n'a parlé depuis le réveil : c'est le même sommeil.
        if veille.map({ duree - silence > $0.reveil }) ?? true { veille = Veille(debut: debut, position: duree) }
        veille?.secondes += fin.timeIntervalSince(debut)
        veille?.reveil = enregistreur.niveaux.duree
        if let veille, veille.secondes > Seuils.veilleFinale { return await arreter(.veille(veille)) }
        ajouter(Incident(.veille, debut: debut, fin: fin, position: position()))
    }

    private var reunion: Reunion? {
        if case .demarrage(let id) = phase { catalogue[id] } else { enCours.flatMap { catalogue[$0] } }
    }

    /// Place dans le son il y a tant de secondes, sans sortir de cette prise.
    private func position(ilYA secondes: Double = 0) -> Double {
        guard let r = reunion, let prise = r.prises.last else { return 0 }
        return r.position(dePrise: prise.numero) + max(0, enregistreur.niveaux.duree - secondes)
    }

    /// `ouvert` : l'incident dure encore, sa fin viendra avec `refermer`. `depuis` : secondes déjà passées quand il est signalé.
    @discardableResult
    private func noter(_ genre: Incident.Genre, ouvert: Bool, depuis secondes: Double = 0) -> Bool {
        if ouvert, reunion?.incidents.contains(where: { $0.genre == genre && $0.fin == nil }) == true { return false }
        return ajouter(Incident(genre, debut: .now - secondes, fin: ouvert ? nil : .now, position: position(ilYA: secondes)))
    }

    /// Faux si le disque refuse.
    @discardableResult
    private func ajouter(_ incident: Incident) -> Bool {
        guard let r = reunion else { return false }
        catalogue.modifier(r.id) { $0.incidents.append(incident) }
        return catalogue[r.id]?.incidents.count != r.incidents.count
    }

    private func refermer(_ genre: Incident.Genre) {
        guard let r = reunion, let rang = r.incidents.lastIndex(where: { $0.genre == genre && $0.fin == nil }) else { return }
        catalogue.modifier(r.id) { $0.incidents[rang].fin = .now }
    }

    // MARK: Réunion à distance

    public var visioEnCours: Bool { appel.map { $0.fin == nil } ?? false }
    package var aDistance: Bool { distance != nil }

    private func visio(_ evenement: EvenementVisio) {
        // « Toujours aucun son » ne vaut que pour l'appel qui finit ou que celui-ci remplace.
        signaux.oublierLaRelance()
        switch evenement {
        case .commencee(let nom): commencer(nom)
        case .terminee: finir()
        }
    }

    private func commencer(_ nom: String) {
        let secondes = enregistreur.niveaux.duree
        let memeReunion = distance.map { Visio.estLaMeme($0.application, nom) } ?? false
        if estRevenu(nom) {
            appel?.application = nom
            appel?.fin = nil
        } else {
            // L'écoute attend avant de parler, et bien plus quand une visio en remplace une autre.
            let retard = (visioEnCours ? Seuils.visioFinie : Seuils.visioDetectee) + Seuils.visioEcoute
            // « Arrêter » cliqué, puis la même application : sans doute la réunion suivante. Ses participants ne savent rien.
            let prevenus = memeReunion && arretDemande == nil
            appel = Appel(
                application: nom, position: max(0, secondes - retard),
                aPrevenir: prevenus ? distance?.aPrevenir : macEnregistre ? .visioAPrevenir : .visioEntendue,
                aConfirmer: memeReunion && battements >= memeReunionJusqua, repondu: reunion != nil)
        }
        // La fois d'avant, le micro n'a été dit lâché qu'après seize secondes, comptées à tort.
        tenues[Visio.famille(nom)]? -= Int(Seuils.visioFinie)
        if secondes <= Seuils.premiereVisio { auDepart.insert(Visio.famille(nom)) }
        if reunion == nil, appel?.repondu == false { proposer(nom) }
        guard let id = enCours else { return }
        if memeReunion { distance?.fin = nil }
        if appel?.aConfirmer == true {
            proposerArret(id, .visioReprise)
        } else if aDistance, !memeReunion {
            if macEnregistre { proposerArret(id, .autreVisio) }
        } else if memeReunion, question == .visioTerminee || question == .autreVisio {
            // Une coupure d'un instant : la réunion n'était pas finie.
            phase = .enregistre(id)
            if arretDemande != nil { proposerArret(id, .clic) }
        }
    }

    /// Autour d'une table, une application qui lâche le micro ne demande rien.
    private func finir() {
        appel?.fin = battements
        if case .proposee = phase { phase = .repos }
        guard let id = enCours, let distance else { return }
        // Une autre application a pu passer entre-temps : l'heure se compte toujours depuis la vraie fin.
        let finie = distance.fin ?? battements
        self.distance?.fin = finie
        proposerArret(id, .visioTerminee, depuis: finie)
    }

    /// Une coupure de réseau ou un changement de casque fait revenir la même visio en quelques secondes.
    private func estRevenu(_ nom: String) -> Bool {
        guard let appel else { return false }
        return appel.application == nil || retourPossible && Visio.estLaMeme(appel.application, nom)
    }

    /// L'écoute ne dit le retour du micro qu'après `visioDetectee`.
    private var retourPossible: Bool {
        appel?.fin.map { battements - $0 <= Int(Seuils.visioDetectee + Seuils.visioReprise) } ?? false
    }

    /// Trois minutes de micro en tout : une vraie réunion à distance, pas une page web qui l'ouvre un instant.
    private func compterLeMicro() {
        // Rien ne vient du son du Mac alors qu'une application l'attend, micro ouvert : elle est absente de la liste connue.
        guard visioEnCours || signaux.macMuet else { return }
        let famille = visioEnCours ? appel?.famille : nil
        tenues[famille, default: 0] += 1
        guard tenues[famille, default: 0] >= Int(Seuils.visioInstallee) else { return }
        if let r = reunion, r.visio != true { catalogue.modifier(r.id) { $0.visio = true } }
        if visioEnCours, distance == nil, auDepart.contains(famille) { distance = appel }
    }

    /// « C'est fait », ou « Tout le monde est prévenu, continuer » : l'heure entre dans la fiche, comme au début. Si le disque la
    /// refuse, l'alerte reste.
    package func prevenir() {
        if noter(.autreVisio, ouvert: false) { appel?.aPrevenir = nil }
        if aDistance { distance = appel }
    }

    private func proposer(_ nom: String) {
        guard etat == .repos, catalogue.reglages.proposerADistance == true, catalogue.empechement == nil else { return }
        if reste?.passagere == true { reste = nil }
        mesurerLaPlace()
        origine = battements
        phase = .proposee(application: nom)
    }

    // MARK: Le temps qui passe

    private func battreSiBesoin() {
        guard let battement, coeur == nil, doitBattre else { return }
        coeur = Task { [weak self] in
            while let self, doitBattre {
                try? await Task.sleep(for: battement)
                await battre()
            }
            self?.coeur = nil
        }
    }

    private var doitBattre: Bool {
        switch phase {
        case .repos, .rappel, .refus: reste?.passagere == true || aEcrire != nil || retourPossible
        default: true
        }
    }

    /// Une fois par seconde, tant qu'un délai court.
    package func battre() async {
        battements += 1
        signaux.vieillir(maintenant: battements)
        if signaux.disquePresquePlein, !Place(octets: octetsLibres()).insuffisante { signaux.oublierLeDisque() }
        if reste?.passagere == true, battements >= finDuMessage { reste = nil }
        if enCours != nil {
            let n = enregistreur.niveaux
            (duree, silence) = (n.duree, min(n.silence, Double(battements) - reponse))
            if signaux.macOuvert, n.autres > 0, signaux.macAttendu {
                signaux.entendreLeMac()
                // Un son reçu vaut un essai réussi : la personne n'a plus à le faire.
                if !catalogue.sonDuMacRecu { catalogue.noterLEssai(recu: true) }
            }
            compterLeMicro()
        }
        // Même derrière un rappel ou une proposition : la fin d'une réunion, ou un refus, n'attend que le disque.
        if let aEcrire { ecrire(aEcrire) }
        if let cause = arretSeul { return await arreter(.secours(cause)) }
        // Micro en panne, l'application ne sait pas si l'on parle : son alerte reste à l'écran.
        let personne = silence >= Seuils.silenceProlonge && !signaux.microEnPanne
        switch phase {
        case .proposee where ecoule >= Seuils.propositionVisible: phase = .repos
        case .demarrage(let id) where ecoule >= Self.demarrageMaximal: await echouer(id)
        case .enregistre(let id) where personne: proposerArret(id, .silence)
        case .arretPropose(let id, .silence) where !personne: phase = .enregistre(id)
        // On parle encore dix minutes après la fin de l'appel : la réunion se tient autour d'une table.
        case .arretPropose(_, .visioTerminee) where ecoule >= Seuils.arretDeSecours: (distance, auDepart) = (nil, [])
        default: break
        }
    }

    // MARK: Fin

    /// Tant qu'on parle, trois arrêts seulement : huit heures, « Arrêter » resté sans réponse, et une autre réunion non prévenue.
    private var arretSeul: ArretSeul? {
        guard enCours != nil else { return nil }
        if duree >= Seuils.dureeMaximale { return .dureeMaximale }
        let panne: ArretSeul? = signaux.microEnPanne ? .microEnPanne : nil
        if silence >= Seuils.silenceMaximal { return panne ?? .silence }
        return switch question {
        case .autreVisio where ecoule >= Seuils.autreVisio: .autreVisio
        case .clic where ecoule >= Seuils.arretDeSecours: .clic
        case .visioTerminee where ecoule >= Seuils.arretDeSecours && silence >= Seuils.silenceProlonge && aDistance: panne ?? .visioTerminee
        default: nil
        }
    }

    /// Secondes éveillées depuis que la phase en cours attend.
    private var ecoule: Double { Double(battements - origine) }

    /// La question d'« Arrêter » garde sa place et son délai. Seule une autre réunion la cache, le temps d'une réponse.
    private func proposerArret(_ id: UUID, _ cause: CauseArret, depuis battement: Int? = nil) {
        if cause == .clic { arretDemande = arretDemande ?? battements }
        let clic = cause == .autreVisio ? nil : arretDemande
        origine = clic ?? battement ?? battements
        phase = .arretPropose(id, clic == nil ? cause : .clic)
    }

    package func continuer() {
        guard case .arretPropose(let id, let cause) = phase else { return }
        (reponse, silence, arretDemande) = (Double(battements), 0, nil)
        appel?.aConfirmer = false
        if cause == .autreVisio { prevenir() }
        if cause == .visioReprise { memeReunionJusqua = battements + Int(Seuils.nouvelleProposition) }
        // La suite se tient autour de la table, même si la même application revient aussitôt.
        if distance?.fin != nil { (distance, auDepart) = (nil, []) }
        phase = .enregistre(id)
    }

    package func arreterEtRediger() async { await arreter(.reponse) }

    /// Un seul arrêt à la fois : quitter pendant un arrêt attend que le son soit sauf.
    private func arreter(_ raison: Raison) async {
        if case .refus = raison { refuse = true }
        if let fin { return await fin.value }
        let arret = Task { await conclure(raison) }
        fin = arret
        await arret.value
        fin = nil
    }

    private func conclure(_ raison: Raison) async {
        if case .demarrage(let id) = phase { return await abandonner(id) }
        guard let id = enCours else { return }
        let (suivante, jusqua): (String?, Double?) = switch (question, raison) {
        // La réunion qui commence a droit à sa propre fiche, avec son rappel.
        case (.autreVisio, .reponse), (.autreVisio, .secours), (.visioReprise, .reponse): (appel?.application, appel?.position)
        case (.autreVisio, _): (nil, appel?.position)
        // Une reprise sans réponse est gardée : c'est sans doute la même réunion, et couper serait sans retour.
        default: (nil, nil)
        }
        let niveaux = enregistreur.niveaux
        let suite: Suite = switch raison {
        // Un arrêt que personne n'a demandé s'explique avant tout le reste.
        case .secours(let cause): .arretDeSecours(id, cause, heure: .now)
        case .arretForce: .disquePlein(id)
        default: niveaux.silence >= max(1, niveaux.duree - 1) ? .sansParole(id) : .enPreparation(id)
        }
        arretEnCours = true
        let secondes = await enregistreur.arreter()
        atelier.enregistrementEnCours(false)
        phase = refuse ? .refus(id) : .repos
        ecrire(Arret(
            reunion: id, raison: refuse ? .refus : raison, heure: raison.veille?.debut ?? .now, secondes: secondes,
            jusqua: [jusqua, raison.veille?.position].compactMap(\.self).min(), suite: suite))
        arretEnCours = false
        if let suivante {
            appel?.repondu = false
            proposer(suivante)
        }
    }

    private func ecrire(_ arret: Arret) {
        aEcrire = nil
        let id = arret.reunion
        // Supprimée pendant l'attente : écrire effacerait la demande.
        guard let avant = catalogue[id], avant.statut == .enregistrement, let prise = avant.prises.last?.numero else { return }
        // Le dossier des réunions manquait peut-être à l'arrêt : la durée se relit une fois qu'il est revenu.
        let ecrites = max(arret.secondes, catalogue.rangement.dossier(id).duree(prise: prise))
        // La coupe d'abord : tant qu'elle n'est pas faite, la réunion ne doit pas partir à la préparation.
        let coupee = arret.jusqua.map { catalogue.couperLeSon(id, prise: prise, a: $0) } ?? true
        if coupee { catalogue.modifier(id) { arret.ranger(dans: &$0, duree: min(ecrites, arret.jusqua ?? .infinity)) } }
        guard let r = catalogue[id], r.statut != .enregistrement else {
            (aEcrire, reste) = (arret, .nonRangee)
            return
        }
        catalogue.relire(id)
        reste = switch r.statut {
        case .refusee: nil
        case .interrompue: .coupee(id, endormiLe: arret.raison.veille?.debut)
        default: preparer(id, puis: arret.suite)
        }
    }

    /// Une réunion trop courte est gardée sans compte rendu, même si la personne ne répond pas.
    private func preparer(_ id: UUID, puis suite: Suite) -> Suite {
        finDuMessage = battements + Self.messageVisible
        if let r = catalogue[id], r.duree < Seuils.paroleMinimale {
            catalogue.modifier(id) { $0.versionVoulue = 0 }
            return .tropCourte(id)
        }
        atelier.examiner(id)
        return suite
    }

    // MARK: Après

    /// La fenêtre principale peut avoir déjà réglé la question, ou supprimé la réunion.
    package var suite: Suite? {
        switch reste {
        case .coupee(let id, _): catalogue[id]?.statut == .interrompue ? reste : nil
        case .enPreparation(let id), .arretDeSecours(let id, _, _), .disquePlein(let id), .tropCourte(let id), .sansParole(let id),
            .suppressionRefusee(let id):
            catalogue[id] == nil ? nil : reste
        case .nonRangee, .supprimee, nil: reste
        }
    }

    package func fermerLaSuite() { reste = nil }

    package func garderLaTranscriptionSeule(_ id: UUID) {
        atelier.examiner(id)
        reste = nil
    }

    /// « Rédiger le compte rendu » après un arrêt involontaire, ou « Garder ce qui précède le refus ».
    package func garder(_ id: UUID) {
        if let aEcrire { ecrire(aEcrire) }
        guard aEcrire == nil else { return }
        catalogue.modifier(id) { $0.statut = .acceptee }
        guard catalogue[id]?.statut == .acceptee else { return }
        reste = preparer(id, puis: .enPreparation(id))
        quitterLeRefus()
    }

    package func toutSupprimer(_ id: UUID) {
        catalogue.supprimer(id)
        finDuMessage = battements + Self.messageVisible
        reste = catalogue[id] == nil ? .supprimee : .suppressionRefusee(id)
        quitterLeRefus()
    }

    private func quitterLeRefus() {
        if case .refus = phase { phase = refusSansReponse }
    }

    private var refusSansReponse: EtatSeance {
        catalogue.reunions.first { $0.statut == .refusee }.map { .refus($0.id) } ?? .repos
    }
}
