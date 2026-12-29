import Dispatch
import Foundation
import Noyau
import Observation

extension EtapePreparation {
    fileprivate var programme: Programme { self == .rediger ? .texte : .son }
}

/// La file d'attente. Elle ne mémorise aucun avancement : à chaque changement, `avancer` déduit la suite des fiches et des
/// fichiers présents. Une coupure, une suppression ou une nouvelle demande suivent donc toutes le même chemin.
@MainActor @Observable public final class AtelierLocal: Atelier {
    private enum Travail: Equatable {
        case chauffer(Programme)
        case etape(EtapePreparation, UUID)
        case question(UUID)

        var programme: Programme {
            switch self {
            case .chauffer(let programme): programme
            case .etape(let etape, _): etape.programme
            case .question: .texte
            }
        }
    }

    private struct Panne {
        let code: CodeEchec
        let essais: Int
    }

    /// Écrit à côté des morceaux d'une rédaction, pour savoir à la reprise s'ils valent encore.
    private struct Temoin: Codable {
        let demande: DemandeDeRedaction
        let versions: String
    }

    private struct QuestionPosee {
        let id: UUID
        let texte: String
        let suite: CheckedContinuation<Reponse, any Error>
    }

    /// Passages donnés au modèle pour une question. À régler avec le test des dix questions.
    private static let passagesParQuestion = 40
    /// En secondes de réunion. Plus court, ouvrir le modèle prend plus de temps que s'en servir : la mesure tromperait.
    private static let dureeMesurable = 300.0

    public private(set) var etats: [UUID: EtatPreparation] = [:]
    public private(set) var memoire = PressionMemoire.normale
    public private(set) var attenteQuestion: Attente?
    public var redactionPossible: Bool { manifeste.redaction() != nil }
    public var questionsPossibles: Bool { manifeste.redaction()?.questions == true }

    private var travail: Travail? { didSet { tenirLeMacEveille() } }
    /// Moteurs dont les modèles ont été contrôlés pour cette version.
    private var prets: Set<Programme> = []
    private var pannes: [Programme: Panne] = [:]

    @ObservationIgnored private let catalogue: Catalogue
    @ObservationIgnored private let recherche: any Recherche
    @ObservationIgnored private let ecoute: any EcouteVisio
    @ObservationIgnored private let lanceur: any LanceurDeMoteur
    @ObservationIgnored private let manifeste: ManifesteModeles
    @ObservationIgnored private let modeles: URL

    // Remplacés par les tests.
    @ObservationIgnored var suppressionAutomatique = Seuils.suppressionAutomatique
    @ObservationIgnored var aLaPlace: (Int) -> Bool = { Machine.actuelle.aLaPlace(pour: $0) }
    @ObservationIgnored var attenteMemoire = 15.0
    @ObservationIgnored var suitLesAlertes = true
    /// Arrêtée pendant la veille, comme les moteurs : la mesure qu'ils annoncent, elle, compterait la nuit.
    @ObservationIgnored var heure: () -> SuspendingClock.Instant = { .now }

    @ObservationIgnored private var ouvert = false
    @ObservationIgnored private var enregistrement = false
    @ObservationIgnored private var visio = false
    @ObservationIgnored private var part = 0.0
    @ObservationIgnored private var tache: Task<Void, Never>?
    @ObservationIgnored private var moteur: MoteurSuivi?
    @ObservationIgnored private var questions: [QuestionPosee] = []
    /// Comptes rendus voulus tout de suite, malgré une visio ou une mémoire trop juste.
    @ObservationIgnored private var insistees: Set<UUID> = []
    /// Le compte des essais vit aussi ici : sur un disque plein, la fiche le refuse et l'étape recommencerait sans fin.
    @ObservationIgnored private var echecs: [UUID: Echec] = [:]
    @ObservationIgnored private var suiviVisio: Task<Void, Never>?
    @ObservationIgnored private var alerte: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var relance: Task<Void, Never>?
    @ObservationIgnored private var activite: (any NSObjectProtocol)?

    /// `modeles` : même dossier que celui donné à `MoteurEnfant`.
    public init(
        catalogue: Catalogue, recherche: any Recherche, ecoute: any EcouteVisio, lanceur: any LanceurDeMoteur,
        manifeste: ManifesteModeles, modeles: URL = Emplacements.modeles
    ) {
        (self.catalogue, self.recherche, self.ecoute, self.lanceur) = (catalogue, recherche, ecoute, lanceur)
        (self.manifeste, self.modeles) = (manifeste, modeles)
        catalogue.avantSuppression = { [weak self] id in self?.lacher(id) }
    }

    // MARK: Demandes des écrans et de l'application

    public func demarrer() {
        if !ouvert {
            ouvert = true
            ecouterLeMac()
        }
        catalogue.lever(.modelesManquants)
        catalogue.lever(.modelesAbimes)
        for p in programmes {
            guard manifeste.sontPresents(chemins(p), dans: modeles) else {
                noterLaPanne(.modeleAbsent, p)
                continue
            }
            pannes[p] = nil
            if catalogue.reglages.modelesPrepares == versions { prets.insert(p) }
        }
        for r in catalogue.reunions { jeterLesMorceauxInutiles(r) }
        avancer()
    }

    public func examiner(_ id: UUID) {
        relire(id)
        // La personne a changé d'avis : une étape qui n'est plus à faire s'arrête, et son échec ne vaut plus pour la suivante.
        let voulue = catalogue[id].flatMap(etape)
        if case .etape(let e, id) = travail, e != voulue { interrompre() }
        if let echec = echecs[id] ?? catalogue[id]?.echec, echec.etape != voulue { oublierLEchec(id) }
        avancer()
    }

    public func reessayer(_ id: UUID) {
        oublierLEchec(id)
        relire(id)
        demarrer()
    }

    public func insister(_ id: UUID) {
        insistees.insert(id)
        avancer()
    }

    public func enregistrementEnCours(_ actif: Bool) {
        enregistrement = actif
        if actif { interrompre() }
        avancer()
    }

    public func demander(_ question: String) async throws -> Reponse {
        catalogue.toutEnregistrer()
        guard try await !passages(question).isEmpty else { return .pasTrouve }
        guard ouvert else { throw ErreurReunions.moteur(.interrompu) }
        if let code = redactionPossible ? panne(.texte) : .modeleAbsent { throw ErreurReunions.moteur(code) }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { suite in
                questions.append(QuestionPosee(id: id, texte: question, suite: suite))
                avancer()
            }
        } onCancel: {
            Task { @MainActor in self.abandonner(question: id) }
        }
    }

    public func arreter() async {
        ouvert = false
        interrompre()
        refuserLesQuestions(.interrompu)
        suiviVisio?.cancel()
        relance?.cancel()
        alerte?.cancel()
        (suiviVisio, relance, alerte) = (nil, nil, nil)
        afficher()
    }

    // MARK: Ce que devient le Mac

    public var mac: EtatDuMac {
        if case .chauffer = travail { return .enPreparation }
        if let code = programmes.lazy.compactMap({ self.panne($0) }).first { return .arrete(code) }
        return programmes.allSatisfy(prets.contains) ? .pret : .aPreparer
    }

    private func ecouterLeMac() {
        // S'abonner d'abord : une visio commencée entre les deux lignes serait manquée.
        let evenements = ecoute.evenements()
        visio = ecoute.enCours
        suiviVisio = Task { [weak self] in
            for await e in evenements { self?.noterVisio(e != .terminee) }
        }
        guard suitLesAlertes else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .all, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let niveau = self.alerte?.data else { return }
                self.pression(niveau.contains(.critical) ? .critique : niveau.contains(.warning) ? .forte : .normale)
            }
        }
        source.activate()
        alerte = source
    }

    private func noterVisio(_ enCours: Bool) {
        visio = enCours
        if visio, case .etape(.rediger, let id) = travail, !insistees.contains(id) { interrompre() }
        avancer()
    }

    func pression(_ niveau: PressionMemoire) {
        memoire = niveau
        if memoire == .critique {
            // Sans cet oubli, la rédaction repartirait dès la fin de l'alerte et la ferait revenir.
            insistees = []
            switch travail {
            case .etape(.rediger, _), .question: interrompre()
            default: break
            }
        }
        avancer()
    }

    /// Appelée juste avant une suppression. Au retour, aucun moteur ne peut plus écrire dans ce dossier ni citer ces textes.
    private func lacher(_ id: UUID) {
        switch travail {
        case .etape(_, id), .question: interrompre()
        default: break
        }
        // La suppression suit ce retour : la suite se décide après elle.
        Task { [weak self] in self?.examiner(id) }
    }

    // MARK: Que faire ensuite

    private var programmes: [Programme] { redactionPossible ? [.son, .texte] : [.son] }

    private func chemins(_ p: Programme) -> [String] {
        p == .son ? [manifeste.transcription, manifeste.voix] : [manifeste.redaction()?.chemin].compactMap(\.self)
    }

    /// Un changement de modèles, d'application ou de macOS oblige à préparer le Mac de nouveau.
    private var versions: String {
        let application = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "\(manifeste.version) | \(application) | \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    private func panne(_ p: Programme) -> CodeEchec? {
        pannes[p].flatMap { $0.essais >= Seuils.essaisParEtape ? $0.code : nil }
    }

    private func suivante(_ r: Reunion) -> EtapePreparation? {
        catalogue.presences[r.id].flatMap { EtapePreparation.suivante(r, $0, suppressionAutomatique: suppressionAutomatique) }
    }

    /// Étape qui manque et qui demande un moteur. La suppression du son est à part : si elle échoue, la rédaction n'attend pas.
    private func etape(_ r: Reunion) -> EtapePreparation? {
        guard let p = catalogue.presences[r.id], !catalogue.illisibles.contains(r.id) else { return nil }
        let e = EtapePreparation.suivante(
            r, Presence(son: p.son && !p.transcription, voix: p.voix, mots: p.mots, transcription: p.transcription, versions: p.versions))
        return e == .rediger && !meriteUnCompteRendu(r) ? nil : e
    }

    private func meriteUnCompteRendu(_ r: Reunion) -> Bool {
        redactionPossible && (r.controle?.parole ?? .infinity) >= Seuils.paroleMinimale
    }

    /// La plus ancienne d'abord.
    private var aFaire: [(reunion: Reunion, etape: EtapePreparation)] {
        catalogue.reunions.reversed().compactMap { r in etape(r).map { (r, $0) } }
    }

    /// Ce qui arrête une étape jusqu'à ce que la personne réessaie.
    private func arret(_ r: Reunion, _ e: EtapePreparation) -> CodeEchec? {
        if let echec = echecs[r.id] ?? r.echec, echec.etape == e, echec.essais >= Seuils.essaisParEtape { return echec.code }
        return panne(e.programme)
    }

    /// Moteur dont les modèles sont à préparer. Il passe avant toutes les réunions.
    private var aPreparer: Programme? { programmes.first { !prets.contains($0) && panne($0) == nil } }

    private func attente(_ r: Reunion, _ e: EtapePreparation) -> Attente? {
        if enregistrement { return .enregistrement }
        if aPreparer != nil { return .preparationDuMac }
        guard e == .rediger else { return nil }
        let insiste = insistees.contains(r.id)
        if visio, !insiste { return .visio }
        return manqueDePlace(insiste: insiste) ? .memoire : nil
    }

    /// Faux tant qu'un moteur tourne : la mémoire qu'il occupe sera rendue avant le suivant.
    private func manqueDePlace(insiste: Bool) -> Bool {
        guard travail == nil, let modele = manifeste.redaction() else { return false }
        return memoire == .critique || !insiste && (memoire == .forte || !aLaPlace(modele.memoireMo))
    }

    private func avancer() {
        guard ouvert else { return }
        reglerSansMoteur()
        if travail == nil, let t = prochain() {
            (travail, part) = (t, 0)
            tache = Task { [weak self] in await self?.conduire(t) }
        }
        afficher()
    }

    /// Passe tout de suite, même pendant une rédaction ou un enregistrement.
    private func reglerSansMoteur() {
        for r in catalogue.reunions {
            switch suivante(r) {
            case .supprimerSon: supprimerLeSon(r.id)
            // Une installation abîmée ne dit rien des comptes rendus voulus : ils attendent la réparation.
            case .rediger where !meriteUnCompteRendu(r) && manifeste != .vide:
                let derniere = catalogue.presences[r.id]?.versions.last ?? 0
                catalogue.modifier(r.id) { $0.versionVoulue = derniere }
            default: break
            }
        }
    }

    /// Seule perte sans retour : le texte est relu sur le disque juste avant.
    private func supprimerLeSon(_ id: UUID) {
        guard (try? catalogue.rangement.transcription(id)) != nil else { return }
        if (try? catalogue.rangement.supprimer(.son, de: id)) != nil { catalogue.modifier(id) { $0.sonSupprimeLe = .now } }
        catalogue.relire(id)
    }

    private func prochain() -> Travail? {
        // Dossier des réunions disparu : rien à lire, et `demarrer` relance la file à son retour.
        guard !enregistrement, !catalogue.problemes.contains(.dossierIntrouvable) else { return nil }
        if let p = aPreparer { return .chauffer(p) }
        // Quelqu'un attend la réponse devant l'écran.
        if let q = questions.first, !manqueDePlace(insiste: false) { return .question(q.id) }
        let possibles = aFaire.filter { arret($0.reunion, $0.etape) == nil && attente($0.reunion, $0.etape) == nil }
        // Le texte de toutes les réunions passe avant les comptes rendus : le son a une date limite.
        let choix = possibles.first { insistees.contains($0.reunion.id) } ?? possibles.first { $0.etape != .rediger } ?? possibles.first
        return choix.map { .etape($0.etape, $0.reunion.id) }
    }

    private func afficher() {
        var nouveaux: [UUID: EtatPreparation] = [:]
        // `reglerSansMoteur` vient d'essayer : un son encore à supprimer est un échec, que la personne doit voir.
        for r in catalogue.reunions where suivante(r) == .supprimerSon {
            nouveaux[r.id] = EtatPreparation(etape: .supprimerSon, activite: .arretee(.interne))
        }
        for (r, e) in aFaire {
            let activite: EtatPreparation.Activite =
                if travail == .etape(e, r.id) {
                    .enCours(part: part, resteSecondes: catalogue.reglages.vitesses[e.rawValue].map { $0 * r.duree / 60 * (1 - part) })
                } else if let code = arret(r, e) {
                    .arretee(code)
                } else {
                    .enAttente(attente(r, e) ?? .tour)
                }
            nouveaux[r.id] = EtatPreparation(etape: e, activite: activite)
        }
        etats = nouveaux
        insistees.formIntersection(etats.keys)
        attenteQuestion =
            enregistrement ? .enregistrement : aPreparer != nil ? .preparationDuMac
            : travail != nil ? .tour : manqueDePlace(insiste: false) ? .memoire : nil
        surveillerLaPlace()
    }

    /// macOS n'annonce pas que la place est revenue : il faut regarder de nouveau.
    private func surveillerLaPlace() {
        let attendue = etats.values.contains { $0.activite == .enAttente(.memoire) } || !questions.isEmpty && attenteQuestion == .memoire
        guard ouvert, attendue, relance == nil else { return }
        relance = Task { [weak self, attenteMemoire] in
            try? await Task.sleep(for: .seconds(attenteMemoire))
            guard !Task.isCancelled else { return }
            self?.relance = nil
            self?.avancer()
        }
    }

    // MARK: Un moteur

    /// Après une réunion, la personne s'en va : sans cela, le Mac s'endormirait avant la fin du compte rendu.
    /// La préparation des modèles, elle, peut attendre son retour.
    private func tenirLeMacEveille() {
        if case .etape = travail {
            activite = activite ?? ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Préparation d'une réunion")
        } else if let activite {
            ProcessInfo.processInfo.endActivity(activite)
            self.activite = nil
        }
    }

    private func conduire(_ t: Travail) async {
        guard !Task.isCancelled else { return }
        catalogue.toutEnregistrer()
        var fin = MessageMoteur.echec(.interrompu)
        var reponse: Reponse?
        var envoyee: DemandeMoteur?
        // Reste `nil` pour une reprise : une partie du travail était déjà faite, la mesure tromperait.
        var debut: SuspendingClock.Instant?
        do {
            var reprise = false
            if case .etape(_, let id) = t { reprise = FileManager.default.fileExists(atPath: dossier(id).url(.morceaux).path) }
            let demande = try await demande(t)
            // Rien ne suspend entre ce contrôle et le lancement : une suppression ne peut pas se glisser entre les deux.
            guard !Task.isCancelled else { return }
            envoyee = demande
            if !reprise { debut = heure() }
            let suivi = MoteurSuivi(lanceur.lancer(demande))
            moteur = suivi
            for await message in suivi.messages {
                // Des messages déjà reçus arrivent encore après un arrêt.
                guard !Task.isCancelled else { return }
                switch message {
                case .vivant: break
                case .avancement(let nouvelle):
                    part = nouvelle
                    afficher()
                case .reponse(let r): reponse = r
                case .fini, .echec: fin = message
                }
            }
        } catch {
            fin = .echec(error as? ErreurReunions == .disquePlein ? .disquePlein : .interne)
        }
        guard !Task.isCancelled else { return }
        (tache, moteur, travail) = (nil, nil, nil)
        if case .echec(let code) = fin, [.modeleAbsent, .modeleAbime].contains(code) {
            noterLaPanne(code, t.programme)
        } else {
            switch t {
            case .chauffer(let p): conclure(p, fin)
            case .etape(let e, let id): conclure(e, id, envoyee, fin, secondes: debut.map { $0.duration(to: heure()) / .seconds(1) })
            case .question(let id): conclure(question: id, fin, reponse)
            }
        }
        if let code = panne(.texte) { refuserLesQuestions(code) }
        avancer()
    }

    /// Au retour, le moteur a disparu. Ce qu'il a fini d'écrire compte.
    private func interrompre() {
        let arrete = travail
        tache?.cancel()
        moteur?.arreter()
        (tache, moteur, travail) = (nil, nil, nil)
        if case .etape(_, let id) = arrete { relire(id) }
    }

    private func dossier(_ id: UUID) -> DossierReunion { catalogue.rangement.dossier(id) }

    private func passages(_ question: String) async throws -> [Passage] {
        try await recherche.passages(pour: question, limite: Self.passagesParQuestion)
    }

    private func demande(_ t: Travail) async throws -> DemandeMoteur {
        switch t {
        case .chauffer(let p): return .chauffer(p)
        case .question(let id):
            guard let q = questions.first(where: { $0.id == id }) else { throw ErreurReunions.moteur(.interne) }
            // Cherchés de nouveau : un texte supprimé pendant l'attente ne doit plus être cité.
            return .repondre(Question(texte: q.texte, passages: try await passages(q.texte)))
        case .etape(let e, let id):
            // La fiche du disque fait foi : une suppression qui a échoué en route n'est notée que là.
            let r = try catalogue.rangement.reunion(id)
            guard r.statut == .acceptee else { throw ErreurReunions.moteur(.interne) }
            return switch e {
            case .transcrire: .transcrire(dossier(id))
            case .separer: .separer(dossier(id), vocabulaire: catalogue.reglages.vocabulaire)
            case .rediger: .rediger(dossier(id), try demandeDeRedaction(r))
            // Aucun moteur : voir `reglerSansMoteur`.
            case .supprimerSon: throw ErreurReunions.moteur(.interne)
            }
        }
    }

    /// Un morceau gardé ne vaut que pour les mêmes répliques, la même consigne et le même découpage : sinon ses preuves tombent
    /// au mauvais endroit. Une reprise garde les noms du départ, ceux que les morceaux citent.
    private func demandeDeRedaction(_ r: Reunion) throws -> DemandeDeRedaction {
        let nouvelle = DemandeDeRedaction(version: r.versionVoulue, revision: r.revision, modele: .trouver(r.modele), noms: r.noms)
        let dossier = dossier(r.id)
        if let t = try? dossier.lire(Temoin.self, .demandeDeRedaction), t.versions == versions,
            (t.demande.version, t.demande.revision, t.demande.modele) == (nouvelle.version, nouvelle.revision, nouvelle.modele)
        { return t.demande }
        try catalogue.rangement.supprimer(.morceaux, de: r.id)
        try dossier.ecrire(Temoin(demande: nouvelle, versions: versions), .demandeDeRedaction)
        return nouvelle
    }

    // MARK: Après un moteur

    private func relire(_ id: UUID) {
        catalogue.relire(id)
        if let r = catalogue[id] { jeterLesMorceauxInutiles(r) }
    }

    /// Ils contiennent du texte de la réunion.
    private func jeterLesMorceauxInutiles(_ r: Reunion) {
        if etape(r) != .rediger { try? catalogue.rangement.supprimer(.morceaux, de: r.id) }
    }

    /// La faute revient aux modèles, pas à la réunion : aucune fiche ne garde d'échec, et tout repart une fois l'installation réparée.
    private func noterLaPanne(_ code: CodeEchec, _ p: Programme) {
        prets.remove(p)
        pannes[p] = Panne(code: code, essais: Seuils.essaisParEtape)
        catalogue.regler { $0.modelesPrepares = nil }
        catalogue.signaler(code == .modeleAbime ? .modelesAbimes : .modelesManquants)
    }

    private func conclure(_ p: Programme, _ fin: MessageMoteur) {
        if case .echec(let code) = fin {
            pannes[p] = Panne(code: code, essais: (pannes[p]?.essais ?? 0) + 1)
            return
        }
        pannes[p] = nil
        prets.insert(p)
        if programmes.allSatisfy(prets.contains) { catalogue.regler { [versions] in $0.modelesPrepares = versions } }
    }

    private func conclure(_ e: EtapePreparation, _ id: UUID, _ demande: DemandeMoteur?, _ fin: MessageMoteur, secondes: Double?) {
        relire(id)
        // L'étape n'y est pour rien si le dossier des réunions a disparu en route : elle sera refaite, sans compter comme un échec.
        guard !catalogue.problemes.contains(.dossierIntrouvable), let r = catalogue[id], let p = catalogue.presences[id] else { return }
        let ecrit = switch demande {
        case .transcrire: p.mots
        case .separer: p.transcription
        case .rediger(_, let d): p.versions.contains(d.version)
        default: false
        }
        // Un moteur qui dit « fini » sans rien écrire recommencerait sans fin.
        if case .fini = fin, ecrit {
            oublierLEchec(id)
            if let secondes, r.duree >= Self.dureeMesurable { catalogue.regler { $0.vitesses[e.rawValue] = secondes / (r.duree / 60) } }
            return
        }
        let code: CodeEchec = if case .echec(let annonce) = fin { annonce } else { .interne }
        let precedent = echecs[id] ?? r.echec
        let echec = Echec(etape: e, code: code, essais: (precedent?.etape == e ? precedent?.essais ?? 0 : 0) + 1)
        echecs[id] = echec
        // Rien n'a pu partir : fiche à supprimer ou disque plein. Y écrire ne servirait à rien et ferait taire l'alerte à l'écran.
        if demande != nil { catalogue.modifier(id) { $0.echec = echec } }
        if code == .disquePlein { catalogue.signaler(.disquePlein) }
    }

    private func oublierLEchec(_ id: UUID) {
        echecs[id] = nil
        if catalogue[id]?.echec != nil { catalogue.modifier(id) { $0.echec = nil } }
    }

    private func conclure(question id: UUID, _ fin: MessageMoteur, _ reponse: Reponse?) {
        guard let rang = questions.firstIndex(where: { $0.id == id }) else { return }
        let suite = questions.remove(at: rang).suite
        if case .echec(let code) = fin { return suite.resume(throwing: ErreurReunions.moteur(code)) }
        guard let reponse else { return suite.resume(throwing: ErreurReunions.moteur(.interne)) }
        suite.resume(returning: reponse)
    }

    private func abandonner(question id: UUID) {
        guard let rang = questions.firstIndex(where: { $0.id == id }) else { return }
        questions.remove(at: rang).suite.resume(throwing: CancellationError())
        if travail == .question(id) { interrompre() }
        avancer()
    }

    private func refuserLesQuestions(_ code: CodeEchec) {
        for q in questions { q.suite.resume(throwing: ErreurReunions.moteur(code)) }
        questions = []
    }
}
