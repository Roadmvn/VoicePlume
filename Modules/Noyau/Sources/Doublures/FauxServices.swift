import Foundation
import Noyau
import Synchronization

/// Range tout en mémoire. Les adresses de fichiers tombent dans un dossier temporaire, que seul un essai peut créer.
public final class RangementEnMemoire: Rangement {
    /// Ce que le disque refuse de supprimer.
    public enum Refus: Sendable {
        case tout, extraits
    }

    public struct Contenu: Sendable {
        public var reunion: Reunion
        public var transcription: Transcription?
        public var comptesRendus: [Int: CompteRendu] = [:]
        public var mots: MotsTranscrits?
        public var separation: Separation?
        public var controle: Controle?
        public var notes = ""
        public var son = false
        /// Date du dossier de la réunion.
        public var creeLe = Date.distantFuture

        public init(_ reunion: Reunion) { self.reunion = reunion }
    }

    private let contenus: Mutex<[UUID: Contenu]>
    private let reglagesGardes: Mutex<Reglages>
    private let abimees = Mutex<Set<UUID>>([])
    private let plein = Mutex(false)
    private let sansTranscription = Mutex(false)
    public func refuserLaTranscription(_ actif: Bool) { sansTranscription.withLock { $0 = actif } }
    private let refus = Mutex<Refus?>(nil)
    private let racine = URL.temporaryDirectory.appending(path: "doublures-\(UUID().uuidString)", directoryHint: .isDirectory)

    public init(_ contenus: [Contenu] = [], reglages: Reglages = Reglages()) {
        self.contenus = Mutex(Dictionary(uniqueKeysWithValues: contenus.map { ($0.reunion.id, $0) }))
        reglagesGardes = Mutex(reglages)
    }

    deinit { try? FileManager.default.removeItem(at: racine) }

    private func lire<T: Sendable>(_ id: UUID, _ champ: @Sendable (Contenu) -> T) throws -> T {
        guard let c = contenus.withLock({ $0[id] }) else { throw ErreurReunions.reunionIllisible(id) }
        return champ(c)
    }

    /// Vrai : toute écriture échoue, comme sur un disque plein. Supprimer reste possible.
    public func simulerDisquePlein(_ actif: Bool) { plein.withLock { $0 = actif } }

    /// `nil` : tout se supprime à nouveau.
    public func refuserDeSupprimer(_ quoi: Refus?) { refus.withLock { $0 = quoi } }

    /// Sa fiche ne se lit plus.
    public func abimer(_ id: UUID) {
        contenus.withLock { $0[id] = nil }
        abimees.withLock { _ = $0.insert(id) }
    }

    private func verifierLaPlace() throws { if plein.withLock({ $0 }) { throw ErreurReunions.disquePlein } }
    private func verifierLaSuppression() throws { if refus.withLock({ $0 }) == .tout { throw ErreurReunions.ecritureImpossible } }

    private func ecrire(_ id: UUID, _ action: (inout Contenu) -> Void) throws {
        try verifierLaPlace()
        try changer(id, action)
    }

    private func changer(_ id: UUID, _ action: (inout Contenu) -> Void) throws {
        try contenus.withLock { tous in
            guard var c = tous[id] else { throw ErreurReunions.reunionIllisible(id) }
            action(&c)
            tous[id] = c
        }
    }

    public func dossier(_ id: UUID) -> DossierReunion { DossierReunion(racine: racine, id: id) }

    public func presence(_ id: UUID) -> Presence {
        let c = contenus.withLock { $0[id] }
        var p = Presence(
            son: c?.son ?? false, voix: c?.mots != nil || c?.separation != nil || c?.controle != nil, mots: c?.mots != nil,
            transcription: c?.transcription != nil, versions: c?.comptesRendus.keys.sorted() ?? [])
        p.extraits = c.map(ilResteUnExtrait) ?? false
        return p
    }

    /// Aucun fichier de son ici : un extrait est parti quand plus aucun mot ne s'y entend.
    private func ilResteUnExtrait(_ c: Contenu) -> Bool {
        Piste.allCases.contains { piste in
            (c.separation?.variantes(piste) ?? []).flatMap(\.extraits.values).contains { e in
                c.mots.map { $0[piste].mots.contains { $0.debut < e.fin && e.debut < $0.fin } } ?? true
            }
        }
    }

    public func inventaire() throws -> Inventaire {
        Inventaire(
            reunions: contenus.withLock { $0.values.map(\.reunion) }.filter { $0.statut != .aSupprimer }.sorted { $0.debut > $1.debut },
            illisibles: Array(abimees.withLock { $0 }))
    }

    public func creer(_ reunion: Reunion) throws {
        try verifierLaPlace()
        contenus.withLock { $0[reunion.id] = Contenu(reunion) }
    }

    public func reunion(_ id: UUID) throws -> Reunion { try lire(id, \.reunion) }

    public func modifier(_ id: UUID, _ changement: (inout Reunion) -> Void) throws -> Reunion {
        try ecrire(id) { changement(&$0.reunion) }
        return try reunion(id)
    }

    /// Ne garde rien à part : le vrai rangement a son propre essai.
    public func noterLeRefus(_ id: UUID, le date: Date) throws -> Reunion { try modifier(id) { $0.refuseLe = $0.refuseLe ?? date } }

    public func transcription(_ id: UUID) throws -> Transcription? { try lire(id, \.transcription) }
    public func enregistrer(_ t: Transcription, pour id: UUID) throws {
        if sansTranscription.withLock({ $0 }) { throw ErreurReunions.disquePlein }
        try ecrire(id) { $0.transcription = t }
    }
    public func compteRendu(_ id: UUID, version: Int) throws -> CompteRendu? { try lire(id) { $0.comptesRendus[version] } }
    public func enregistrer(_ c: CompteRendu, pour id: UUID) throws { try ecrire(id) { $0.comptesRendus[c.version] = c } }
    public func mots(_ id: UUID) throws -> MotsTranscrits? { try lire(id, \.mots) }
    public func separation(_ id: UUID) throws -> Separation? { try lire(id, \.separation) }
    public func controle(_ id: UUID) throws -> Controle? { try lire(id, \.controle) }
    public func notes(_ id: UUID) throws -> String { try lire(id, \.notes) }
    public func enregistrer(notes: String, pour id: UUID) throws { try ecrire(id) { $0.notes = notes } }

    public func oublierLesParoles(horsDe transcription: Transcription, de id: UUID) throws {
        try ecrire(id) { $0.mots = $0.mots?.encoreDans(transcription) }
    }

    /// Aucun son n'est écrit ici : seul le refus se voit.
    public func couperLeSon(_ id: UUID, prise: Int, a secondes: Double) throws { try verifierLaSuppression() }

    public func supprimer(_ sous: DossierReunion.Sous, de id: UUID) throws {
        try verifierLaSuppression()
        if sous == .voix, refus.withLock({ $0 }) == .extraits { throw ErreurReunions.ecritureImpossible }
        try changer(id) { c in
            switch sous {
            case .son: c.son = false
            case .voix: (c.mots, c.separation, c.controle) = (nil, nil, nil)
            case .morceaux: break
            case .comptesRendus: c.comptesRendus = [:]
            }
        }
    }

    /// La date passe même sur un disque plein : le son vient de rendre de la place.
    private func supprimerLeSon(_ id: UUID) throws {
        if presence(id).son {
            try supprimer(.son, de: id)
            try changer(id) { $0.reunion.sonSupprimeLe = .now }
        }
        try supprimer(.voix, de: id)
    }

    public func supprimerTranscription(_ id: UUID) throws {
        try supprimerLeSon(id)
        try changer(id) { $0.transcription = nil }
    }

    public func supprimerCompteRendu(_ id: UUID, version: Int) throws {
        try verifierLaSuppression()
        try changer(id) { $0.comptesRendus[version] = nil }
    }

    public func supprimer(_ id: UUID) throws {
        // La marque passe avant, comme sur le disque : refusée, cette réunion n'est plus listée, même si elle était abîmée.
        // Sur un disque plein, elle ne tient pas.
        if !plein.withLock({ $0 }) {
            let abimee = abimees.withLock { $0.remove(id) != nil }
            contenus.withLock {
                if abimee { $0[id] = Contenu(Reunion(id: id, titre: "", debut: .now, prises: [])) }
                $0[id]?.reunion.statut = .aSupprimer
            }
        }
        try verifierLaSuppression()
        contenus.withLock { $0[id] = nil }
        abimees.withLock { _ = $0.remove(id) }
    }

    public func reprendre() throws {}

    public func purges(_ r: Reunion, maintenant: Date, _ conformite: Conformite?) -> [Purge] {
        Purge.pour(
            r, presence(r.id), maintenant: maintenant, conformite, creeLe: contenus.withLock { $0[r.id]?.creeLe } ?? .distantFuture)
    }

    public func purger(maintenant: Date, _ conformite: Conformite?) throws {
        for r in contenus.withLock({ $0.values.map(\.reunion) }) {
            for purge in purges(r, maintenant: maintenant, conformite) {
                switch purge {
                case .preparer: _ = try modifier(r.id) { $0.statut = .acceptee }
                case .son: try supprimerLeSon(r.id)
                case .transcription: try supprimerTranscription(r.id)
                case .reunion: try supprimer(r.id)
                }
            }
        }
    }

    public func reglages() throws -> Reglages { reglagesGardes.withLock { $0 } }

    public func enregistrer(_ reglages: Reglages) throws {
        try verifierLaPlace()
        reglagesGardes.withLock { $0 = reglages }
    }
}

/// N'ouvre aucun appareil et n'écrit aucun son.
public final class FauxEnregistreur: Enregistreur {
    private let suite = Mutex<AsyncStream<EvenementCapture>.Continuation?>(nil)
    private let niveauxGardes: Mutex<Niveaux>
    private let sonDuMacOuvert = Mutex(false)

    public init(niveaux: Niveaux = Niveaux(moi: 0.6, autres: 0.4, duree: 3734)) { niveauxGardes = Mutex(niveaux) }

    public func micros() -> [Micro] { [Micro(id: "interne", nom: "Micro du MacBook Air"), Micro(id: "casque", nom: "Casque")] }

    public func demarrer(
        dans dossier: DossierReunion, prise: Int, micro: Micro?, visio: String?, sonDuMac: Bool
    ) async throws -> AsyncStream<EvenementCapture> {
        let (flux, s) = AsyncStream<EvenementCapture>.makeStream()
        suite.withLock { $0 = s }
        sonDuMacOuvert.withLock { $0 = sonDuMac }
        s.yield(.ecoute(sonDuMac ? .toutLeMac : .microSeul))
        s.yield(.micro(micro ?? micros()[0]))
        s.yield(.demarre)
        return flux
    }

    /// Joue un incident, pour montrer une alerte.
    public func signaler(_ evenement: EvenementCapture) { suite.withLock { _ = $0?.yield(evenement) } }
    public func choisir(_ micro: Micro?) async { signaler(.micro(micro ?? micros()[0])) }

    public func relancer(_ piste: Piste) async {
        let ouverte = piste == .moi || sonDuMacOuvert.withLock { ouvert in
            defer { ouvert = true }
            return ouvert
        }
        signaler(ouverte ? .pisteRetablie(piste) : .ecoute(.toutLeMac))
    }

    /// Rien ne vient du son du Mac tant qu'il n'est pas ouvert.
    public var niveaux: Niveaux {
        var n = niveauxGardes.withLock { $0 }
        if !sonDuMacOuvert.withLock({ $0 }) { n.autres = 0 }
        return n
    }

    public func arreter() async -> Double {
        suite.withLock { $0?.finish() }
        return niveaux.duree
    }
}

public struct FaussesAutorisations: Autorisations {
    private let etat: EtatMicro
    private let visioRecue: Bool

    public init(micro: EtatMicro = .autorise, visioRecue: Bool = true) {
        etat = micro
        self.visioRecue = visioRecue
    }

    public func micro() -> EtatMicro { etat }
    public func demanderMicro() async -> EtatMicro { etat }
    public func ecouter(_ micro: Micro?) -> AsyncStream<Float> { AsyncStream { $0.yield(0.5) } }

    public func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool {
        niveau(visioRecue ? 0.5 : 0)
        return visioRecue
    }
}

/// Rend toujours la transcription et le contrôle d'exemple. Seul `changer` travaille : il redonne chaque réplique à sa voix.
public struct FauxAssembleur: Assembleur {
    public init() {}

    public func repetitions(_ mots: MotsTranscrits, son: SonPrepare) throws -> [Intervalle] { [] }

    public func completer(_ mots: MotsTranscrits, repetitions: [Intervalle]) -> MotsTranscrits { mots }

    public func reunir(
        distance: VoixSeparees, micro: VoixSeparees, _ mots: MotsTranscrits, repetitions: [Intervalle]
    ) -> Separation {
        Separation(
            variantes: distance.variantes, superpositions: distance.superpositions, micro: micro.variantes,
            superpositionsMicro: micro.superpositions, repetitions: repetitions)
    }

    public func assembler(_ mots: MotsTranscrits, _ separation: Separation, vocabulaire: [Terme]) -> Transcription {
        Exemples.transcription
    }

    public func controler(_ mots: MotsTranscrits, _ separation: Separation, _ transcription: Transcription) -> Controle {
        Exemples.controle
    }

    public func changer(
        _ transcription: Transcription, _ piste: Piste, variante: Int, _ mots: MotsTranscrits, _ separation: Separation,
        vocabulaire: [Terme]
    ) -> Transcription {
        var t = transcription
        if piste == .moi { t.varianteMicro = variante } else { t.variante = variante }
        for i in t.repliques.indices where t.repliques[i].piste == piste && !t.repliques[i].echo {
            let r = t.repliques[i]
            t.repliques[i].voix = separation.variantes(piste)[variante].voix(a: (r.debut + r.fin) / 2) ?? r.voix
        }
        return t
    }
}

/// Rend les réponses données à l'avance, dans l'ordre, et garde les demandes reçues.
public final class FauxModeleDeLangue: ModeleDeLangue {
    public let contexte: Int
    public private(set) var entrees: [String] = []
    private var reponses: [String]

    public init(_ reponses: [String], contexte: Int = 8192) {
        self.reponses = reponses
        self.contexte = contexte
    }

    public func compter(_ texte: String) -> Int { texte.utf8.count / 3 }

    public func ecrire(
        consigne: String, entree: String, grammaire: String, maximum: Int, _ avancement: Avancement
    ) throws -> String {
        entrees.append(entree)
        guard !reponses.isEmpty else { throw ErreurReunions.moteur(.reponseRefusee) }
        avancement(1)
        return reponses.removeFirst()
    }
}

public struct FausseRecherche: Recherche {
    private let trouvailles: [Trouvaille]

    public init(_ trouvailles: [Trouvaille]? = nil) {
        self.trouvailles = trouvailles ?? [
            Trouvaille(
                reunion: Exemples.prete.id, partie: .transcription, instant: 211, personne: "Antoine",
                extrait: "On valide le budget de 12 500 euros pour la campagne."),
        ]
    }

    public func chercher(_ texte: String) async throws -> [Trouvaille] { trouvailles }

    public func passages(pour question: String, limite: Int) async throws -> [Passage] {
        trouvailles.prefix(limite).map {
            Passage(reunion: $0.reunion, titre: Exemples.prete.titre, date: Exemples.jour, instant: $0.instant ?? 0, texte: $0.extrait)
        }
    }
}
