import Foundation

// Un protocole par service. Le nom du type qui le réalise est fixé dans l'architecture.

/// De 0 à 1. À appeler dès que le calcul avance : les signes de vie, eux, partent seuls.
public typealias Avancement = @Sendable (Double) -> Void

// MARK: Enregistrement

public struct Niveaux: Sendable, Equatable {
    /// De 0 à 1, crête récente.
    public var moi: Float
    public var autres: Float
    /// Secondes déjà écrites sur le disque.
    public var duree: Double
    /// Secondes depuis la dernière fois où quelqu'un a pu parler, au micro ou dans le son du Mac. Une voix compte, même faible ; un
    /// bruit bref ou continu, non. Un bruit assez fort pour couvrir une voix compte comme une parole : dans le doute,
    /// l'enregistrement continue.
    public var silence: Double

    public init(moi: Float = 0, autres: Float = 0, duree: Double = 0, silence: Double = 0) {
        self.moi = moi
        self.autres = autres
        self.duree = duree
        self.silence = silence
    }
}

/// Ce que contient la piste `autres`.
public enum Ecoute: Sendable, Equatable {
    /// Tout ce que joue le Mac, sauf nous.
    case toutLeMac
    /// Le son du Mac n'est pas ouvert : sa piste ne contient que du silence.
    case microSeul
}

public enum EvenementCapture: Sendable, Equatable {
    /// Du son est écrit sur le disque. Avant cet événement, l'écran dit « Démarrage… ».
    case demarre
    /// À afficher : la personne doit savoir ce qui est enregistré.
    case ecoute(Ecoute)
    /// Une application qui n'est pas la visio joue du son, et ce son est enregistré aussi. Nom affichable.
    case autreSon(application: String)
    case micro(Micro)
    /// Plus aucun micro. Le son du Mac continue d'être enregistré.
    case microAbsent
    /// `silence` : secondes déjà passées sans aucun son. L'incident commence à ce moment.
    case pisteMuette(Piste, silence: Double)
    /// Le son est revenu, ou n'est plus attendu : la visio est finie.
    case pisteRetablie(Piste)
    case veille(debut: Date, fin: Date)
    case disquePresquePlein(minutes: Int)
    /// L'enregistrement s'est arrêté seul. Ce qui précède est sur le disque.
    case arretForce(ErreurReunions)
}

public protocol Enregistreur: Sendable {
    func micros() -> [Micro]
    /// Écrit `son/<prise>-moi.caf` et `son/<prise>-autres.caf`. Refuse d'écraser un fichier.
    /// `micro` : `nil` = automatique. Celui du Mac, sauf un casque Bluetooth s'il existe un micro intégré : un casque n'entend que
    /// celui qui le porte. Une application de visio tient le micro à cet instant : le sien, tant qu'elle ne l'a pas lâché depuis
    /// `Seuils.visioFinie`, et de nouveau si elle le reprend. Arrivée après, elle n'y change rien.
    /// `visio` : application détectée, `nil` si elle n'est pas encore connue ou s'il n'y en a pas. Son propre son n'est pas signalé
    /// par `autreSon`. Le micro automatique ne s'y fie pas : il regarde lui-même qui tient le micro.
    /// `sonDuMac` faux : seul le micro est ouvert, sans aucune demande de macOS. La piste `autres` est écrite quand même, en silence.
    func demarrer(
        dans dossier: DossierReunion, prise: Int, micro: Micro?, visio: String?, sonDuMac: Bool
    ) async throws -> AsyncStream<EvenementCapture>
    /// Un micro choisi passe avant tout. `nil` = automatique, comme dans `demarrer` : ce qui compte reste l'instant du départ.
    func choisir(_ micro: Micro?) async
    /// Rouvre une piste muette, sans toucher à l'autre. `.autres` ouvre aussi le son du Mac s'il ne l'était pas : macOS peut alors
    /// demander l'accès.
    func relancer(_ piste: Piste) async
    /// Lu plusieurs fois par seconde par la petite fenêtre.
    var niveaux: Niveaux { get }
    /// Rend la durée de la prise (`DossierReunion.duree(prise:)`).
    /// Au retour, le son est sauf, même si CoreAudio ne répond plus.
    func arreter() async -> Double
}

public enum EvenementVisio: Sendable, Equatable {
    /// Identifiant de l'application, par exemple `com.microsoft.teams2`.
    case commencee(application: String)
    case terminee
}

public enum Visio {
    /// Safari passe par un programme de macOS, FaceTime aussi.
    public static let webDeSafari = "com.apple.WebKit.GPU"
    /// Débuts d'identifiants.
    private static let connues = [
        "com.microsoft.teams", "us.zoom.", "com.cisco.webex", "Cisco-Systems.Spark", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
        "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "org.mozilla.firefox", "company.thebrowser.",
        webDeSafari, "com.apple.avconferenced",
    ]

    /// `nil` : cette application ne fait pas de visio.
    public static func famille(_ application: String) -> String? { connues.first { application.hasPrefix($0) } }

    /// Un navigateur change d'identifiant d'un programme à l'autre.
    public static func estLaMeme(_ a: String?, _ b: String?) -> Bool {
        a == b || a.flatMap(famille) != nil && a.flatMap(famille) == b.flatMap(famille)
    }
}

/// Simple lecture des programmes qui utilisent le micro. Aucune autorisation demandée.
public protocol EcouteVisio: Sendable {
    /// Un flux à part à chaque appel : la séance et l'atelier écoutent chacun.
    func evenements() -> AsyncStream<EvenementVisio>
    var enCours: Bool { get }
}

public enum EtatMicro: Sendable, Equatable {
    case jamaisDemande, autorise, refuse, absent
}

public protocol Autorisations: Sendable {
    func micro() -> EtatMicro
    func demanderMicro() async -> EtatMicro
    /// Niveau du micro pour l'essai. S'arrête quand le flux est abandonné. Rien n'est écrit sur le disque.
    func ecouter(_ micro: Micro?) -> AsyncStream<Float>
    /// Fait jouer par un autre programme un son trop faible pour être entendu et vérifie qu'il est capté. Affiche la demande de
    /// macOS la première fois.
    func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool
}

// MARK: Moteur du son

public protocol PreparateurDeSon: Sendable {
    /// Pose chaque prise à sa place, le reste étant du silence. Remonte le niveau si besoin, écrit un WAV mono
    /// 16 kHz de 16 bits et le relit. Rend le gain appliqué, en dB.
    /// Tout autre format ferait écrire à FluidAudio une copie cachée du son dans le dossier temporaire.
    func preparer(_ prises: [PriseSurDisque], vers wav: URL) throws -> Float
}

public protocol Transcripteur: Sendable {
    /// Lit le fichier par morceaux, toujours deux fois : avec le réglage français, puis sans réglage. Garde, pour chaque passage
    /// de parole, le texte le plus sûr. Mesuré sur des réunions qui mêlent les deux langues : l'anglais passe d'environ 40 % de
    /// mots faux à 2 à 8 %, le français ne change pas. Un passage encore très peu sûr est relu seul : loin du micro, une phrase
    /// française sort parfois en anglais. Une piste sans parole rend `PisteTranscrite.vide`, sans erreur.
    func transcrire(_ wav: URL, _ avancement: @escaping Avancement) async throws -> PisteTranscrite
}

public protocol SeparateurDeVoix: Sendable {
    /// Calcule les voix une fois, puis les regroupe trois fois. Repère les voix mêlées (mesuré : 12 passages superposés sur 12,
    /// aucun à tort). N'écrit aucun fichier. Numéros à partir de 1 dans chaque variante : `Separation` donne les définitifs.
    /// `sans` : passages qu'aucun extrait ne fait entendre, dans l'ordre du temps. Le calcul, lui, lit tout le son : mesuré sur des
    /// réunions qui mêlent la pièce et la distance, 1 798 mots sur 1 944 vont à la bonne personne, 1 737 en coupant les répétitions.
    /// Une piste sans parole rend `VoixSeparees.vide`, sans erreur.
    func separer(_ wav: URL, sans passages: [Intervalle], _ avancement: @escaping Avancement) async throws -> VoixSeparees
}

public struct SonPrepare: Sendable {
    public let moi: URL
    public let autres: URL

    public init(moi: URL, autres: URL) {
        self.moi = moi
        self.autres = autres
    }
}

/// Calculs sans modèle : répliques, écho, vocabulaire, contrôle.
public protocol Assembleur: Sendable {
    /// Phrases du micro qui répètent le son du Mac, dans l'ordre du temps, sans la réponse qui s'y mêle. La fin d'un passage ne dépasse
    /// jamais le mot suivant. Le son du micro doit ressembler à celui du Mac, au moins `Seuils.echo`, avec un retard dans
    /// `Seuils.retardEcho`, et les mots ou le niveau doivent le confirmer. Vide, sans ouvrir le son, si le son du Mac ne contient
    /// aucune parole.
    func repetitions(_ mots: MotsTranscrits, son: SonPrepare) throws -> [Intervalle]
    /// Ajoute au son du Mac, à leur heure, les mots qui n'existent que dans une répétition. À faire une seule fois, avant les voix : une
    /// parole ajoutée se corrige, se supprime et se redécoupe ensuite comme les autres.
    func completer(_ mots: MotsTranscrits, repetitions: [Intervalle]) -> MotsTranscrits
    /// Réunit les voix des deux pistes. Au micro, une voix dont la moitié des mots sont des répétitions est à distance : elle est
    /// retirée partout. Variantes, dans cet ordre : le découpage libre sans les voix de moins de `Seuils.motsDUneVoix` mots, le même
    /// avec elles s'il en a, puis ceux à une et deux voix de plus. `Separation` donne les numéros.
    func reunir(distance: VoixSeparees, micro: VoixSeparees, _ mots: MotsTranscrits, repetitions: [Intervalle]) -> Separation
    /// Répliques de la variante 0 de chaque piste, vocabulaire appliqué. Une phrase de `separation.repetitions` a la voix 0 et
    /// `echo` vrai.
    /// Vocabulaire : un mot connu du dictionnaire français n'est jamais remplacé parce qu'il ressemble à un terme. Sinon une
    /// liste de prénoms change « mardi » en « Marie » (mesuré : 170 faux remplacements sur 20 000 mots, 0 avec cette règle).
    func assembler(_ mots: MotsTranscrits, _ separation: Separation, vocabulaire: [Terme]) -> Transcription
    /// `transcription` : celle qu'`assembler` vient de rendre, pour compter les voix à nommer.
    func controler(_ mots: MotsTranscrits, _ separation: Separation, _ transcription: Transcription) -> Controle
    /// Redécoupe une piste selon une autre variante et garde l'autre telle quelle. Ne demande pas le son : il est peut-être déjà
    /// supprimé. Les noms donnés restent justes, puisque les numéros sont gardés d'une variante à l'autre.
    /// Les corrections faites à la main dans la piste redécoupée sont perdues, l'écran doit prévenir.
    func changer(
        _ transcription: Transcription, _ piste: Piste, variante: Int, _ mots: MotsTranscrits, _ separation: Separation,
        vocabulaire: [Terme]
    ) -> Transcription
}

// MARK: Moteur du texte

/// Une demande faite au modèle de langue.
public struct DemandeAuModele: Sendable, Equatable {
    public let consigne: String
    /// Texte commun à des demandes qui se suivent. Un modèle qui sait le garder en mémoire ne le lit qu'une fois.
    public let socle: String
    public let entree: String
    /// Grammaire GBNF que la réponse suit.
    public let grammaire: String
    /// En tokens. La réponse est coupée au-delà.
    public let maximum: Int

    public init(consigne: String, socle: String = "", entree: String, grammaire: String, maximum: Int) {
        self.consigne = consigne
        self.socle = socle
        self.entree = entree
        self.grammaire = grammaire
        self.maximum = maximum
    }
}

public struct EcritDuModele: Codable, Sendable, Equatable {
    public let texte: String
    /// Faux si la réponse a été coupée : trop longue, ou qui tourne en rond.
    public let complet: Bool

    public init(texte: String, complet: Bool) {
        self.texte = texte
        self.complet = complet
    }
}

/// Un modèle de langue local, déjà chargé.
public protocol ModeleDeLangue: AnyObject {
    /// En tokens, entrées et réponses comprises.
    var contexte: Int { get }
    func compter(_ texte: String) -> Int
    /// Une seule réponse. Refuse une réponse coupée (`reponseRefusee`).
    func ecrire(
        consigne: String, entree: String, grammaire: String, maximum: Int, _ avancement: Avancement
    ) throws -> String
    /// Plusieurs réponses, dans l'ordre des demandes. `finie` reçoit chacune dès qu'elle est prête, avec le rang de sa demande.
    func ecrire(
        _ demandes: [DemandeAuModele], _ avancement: Avancement, finie: (Int, EcritDuModele) throws -> Void
    ) throws -> [EcritDuModele]
}

extension ModeleDeLangue {
    /// L'une après l'autre, pour un modèle qui n'en écrit pas plusieurs à la fois.
    public func ecrire(
        _ demandes: [DemandeAuModele], _ avancement: Avancement, finie: (Int, EcritDuModele) throws -> Void
    ) throws -> [EcritDuModele] {
        try demandes.enumerated().map { rang, d in
            var ecrit = EcritDuModele(texte: "", complet: false)
            do {
                ecrit = EcritDuModele(
                    texte: try ecrire(
                        consigne: d.consigne, entree: d.socle + d.entree, grammaire: d.grammaire, maximum: d.maximum) { _ in },
                    complet: true)
            } catch ErreurReunions.moteur(.reponseRefusee) {}
            try finie(rang, ecrit)
            avancement(Double(rang + 1) / Double(demandes.count))
            return ecrit
        }
    }
}

public protocol Redacteur: Sendable {
    /// 1. Parcours : la réunion est lue par morceaux, sujet par sujet. Un morceau fini est gardé dans `dossier` et repris
    ///    après une coupure.
    /// 2. Vérification : chaque ligne trouvée est jugée seule, face au texte d'où elle vient.
    /// 3. Assemblage : seules deux lignes qui parlent du même sujet sont comparées, et la plus ancienne n'est retirée qu'après
    ///    un second avis. Le résumé court est écrit à partir des sujets et des lignes gardées.
    /// Toute ligne rendue a une preuve ; celle que le code ne retrouve pas dans ses preuves est marquée `aVerifier`.
    /// N'attend pas les noms : mesuré, « Personne 1 » donne le même résultat.
    func rediger(
        _ transcription: Transcription, _ demande: DemandeDeRedaction, avec modele: any ModeleDeLangue,
        dans dossier: DossierReunion, _ avancement: Avancement
    ) throws -> CompteRendu
    func repondre(_ question: Question, avec modele: any ModeleDeLangue) throws -> Reponse
}

/// Un passage donné au modèle pour répondre. Les notes privées n'en font jamais partie.
public struct Passage: Codable, Sendable, Equatable {
    public let reunion: UUID
    public let titre: String
    public let date: Date
    public let instant: Double
    /// Noms déjà posés, par exemple « Sophie : on valide le devis ».
    public let texte: String

    public init(reunion: UUID, titre: String, date: Date, instant: Double, texte: String) {
        self.reunion = reunion
        self.titre = titre
        self.date = date
        self.instant = instant
        self.texte = texte
    }
}

public struct Question: Codable, Sendable, Equatable {
    public let texte: String
    public let passages: [Passage]

    public init(texte: String, passages: [Passage]) {
        self.texte = texte
        self.passages = passages
    }
}

public enum Reponse: Codable, Sendable, Equatable {
    /// `preuves` n'est jamais vide.
    case trouvee(texte: String, preuves: [Passage])
    case pasTrouve
}

// MARK: Application

/// Lance un moteur et suit ses messages.
/// - Environnement : `ServiceMoteur.environnement`. Sortie d'erreur jetée.
/// - La demande part hors du fil principal, avec `LigneJSON.envoyer`.
/// - Programme muet depuis `Seuils.moteurMuet`, ou sans avancer depuis `Seuils.moteurBloque` : il est tué. Compter avec
///   `SuspendingClock` : la veille du Mac arrête aussi le moteur, elle n'est pas un silence.
/// - Fin du programme : la fermeture de sa sortie, ou `terminationHandler`. Jamais `Process.waitUntilExit` : constaté, il peut
///   ne jamais rendre la main.
public protocol LanceurDeMoteur: Sendable {
    /// Le flux finit toujours par `fini` ou `echec`, et ne transmet pas `vivant`. Un programme absent, disparu, tué ou muet
    /// donne `echec(.interrompu)`. Abandonner le flux tue le programme avant de rendre la main.
    func lancer(_ demande: DemandeMoteur) -> AsyncStream<MessageMoteur>
}

public struct Inventaire: Sendable, Equatable {
    /// La plus récente d'abord.
    public let reunions: [Reunion]
    /// Une réunion abîmée ne bloque pas les autres.
    public let illisibles: [UUID]

    public init(reunions: [Reunion], illisibles: [UUID]) {
        self.reunions = reunions
        self.illisibles = illisibles
    }
}

/// Seul service qui écrit la fiche des réunions et seul qui supprime. Tient `VerrouDeDossier` aussi longtemps qu'il existe.
public protocol Rangement: Sendable {
    func dossier(_ id: UUID) -> DossierReunion
    func presence(_ id: UUID) -> Presence
    /// Sans les réunions en cours de suppression.
    func inventaire() throws -> Inventaire
    func creer(_ reunion: Reunion) throws
    /// La fiche telle qu'elle est sur le disque.
    func reunion(_ id: UUID) throws -> Reunion
    func modifier(_ id: UUID, _ changement: (inout Reunion) -> Void) throws -> Reunion
    /// Remplit `refuseLe`. Si la fiche ne s'écrit pas, échoue mais garde le refus à part : `reprendre` le range au lancement suivant.
    func noterLeRefus(_ id: UUID, le date: Date) throws -> Reunion

    func transcription(_ id: UUID) throws -> Transcription?
    func enregistrer(_ transcription: Transcription, pour id: UUID) throws
    func compteRendu(_ id: UUID, version: Int) throws -> CompteRendu?
    func enregistrer(_ compteRendu: CompteRendu, pour id: UUID) throws
    func mots(_ id: UUID) throws -> MotsTranscrits?
    func separation(_ id: UUID) throws -> Separation?
    func controle(_ id: UUID) throws -> Controle?
    func notes(_ id: UUID) throws -> String
    func enregistrer(notes: String, pour id: UUID) throws

    /// Retire les mots bruts qui ne sont plus dans la transcription, et les extraits de voix qui les font entendre.
    func oublierLesParoles(horsDe transcription: Transcription, de id: UUID) throws

    /// Retire des deux pistes d'une prise ce qui suit cet instant. Sans effet sur une piste plus courte.
    func couperLeSon(_ id: UUID, prise: Int, a secondes: Double) throws
    /// Sans erreur si le sous-dossier est déjà absent.
    func supprimer(_ sous: DossierReunion.Sous, de id: UUID) throws
    /// Supprime d'abord le son, les voix et les morceaux : sinon la transcription serait refaite aussitôt.
    func supprimerTranscription(_ id: UUID) throws
    func supprimerCompteRendu(_ id: UUID, version: Int) throws
    /// Écrit d'abord `Statut.aSupprimer`, puis supprime tout.
    func supprimer(_ id: UUID) throws
    /// Au lancement seulement : termine les suppressions coupées, efface les fichiers `.partiel` laissés par un arrêt brutal
    /// (ils contiennent du texte), range les refus gardés à part et passe les enregistrements coupés à `interrompue`, avec leur
    /// vraie durée.
    func reprendre() throws
    /// Ce que `purger` supprimerait de cette réunion à cette heure. À demander avant, pour arrêter le moteur qui la lit.
    func purges(_ r: Reunion, maintenant: Date, _ conformite: Conformite?) -> [Purge]
    /// Applique `purges` à chaque réunion, sauf à celle qui s'enregistre, même si l'horloge du Mac a sauté. Une réunion qui échoue
    /// n'arrête pas les autres. Remplit `sonSupprimeLe`.
    func purger(maintenant: Date, _ conformite: Conformite?) throws

    func reglages() throws -> Reglages
    func enregistrer(_ reglages: Reglages) throws
}

public struct Trouvaille: Sendable, Equatable, Identifiable {
    public enum Partie: Sendable, Equatable {
        case titre, participants, compteRendu
        /// Résumé détaillé.
        case sujets
        case taches, transcription, notes
    }

    public let id: UUID
    public let reunion: UUID
    public let partie: Partie
    /// Pour ouvrir la transcription au bon endroit.
    public let instant: Double?
    public let personne: String?
    public let extrait: String

    public init(
        id: UUID = UUID(), reunion: UUID, partie: Partie, instant: Double? = nil, personne: String? = nil, extrait: String
    ) {
        self.id = id
        self.reunion = reunion
        self.partie = partie
        self.instant = instant
        self.personne = personne
        self.extrait = extrait
    }
}

public protocol Recherche: Sendable {
    /// Sans tenir compte des accents ni des majuscules. Réunion la plus récente d'abord.
    func chercher(_ texte: String) async throws -> [Trouvaille]
    /// Passages les plus proches d'une question, hors notes privées. Vide = répondre « pas trouvé » sans lancer le moteur.
    func passages(pour question: String, limite: Int) async throws -> [Passage]
}

public enum Contenu: Sendable, Equatable {
    case compteRendu(detaille: Bool)
    case transcription
    case complet(detaille: Bool)
    case taches
    case notes
}

public struct DocumentReunion: Sendable {
    public let reunion: Reunion
    public let transcription: Transcription?
    public let compteRendu: CompteRendu?
    public let notes: String
    /// Nom à porter dans la mention « relu par ».
    public let proprietaire: String

    public init(reunion: Reunion, transcription: Transcription?, compteRendu: CompteRendu?, notes: String, proprietaire: String) {
        self.reunion = reunion
        self.transcription = transcription
        self.compteRendu = compteRendu
        self.notes = notes
        self.proprietaire = proprietaire
    }
}

/// Seul service qui touche au presse-papiers. Toute copie reste sur ce Mac.
@MainActor
public protocol Exportateur {
    /// Porte `TextesConformite.mention`, `mentionDeTranscription` ou les deux dans le texte, selon ce qu'il contient, et
    /// `TextesConformite.motsCles` dans les propriétés du document.
    func word(_ document: DocumentReunion, _ contenu: Contenu) throws -> Data
    /// « 2026-11-10 Ouverture de l'espace client »
    func nomDeFichier(_ reunion: Reunion) -> String
    func copier(_ document: DocumentReunion, _ contenu: Contenu)
    func copier(texte: String)
    /// Dossier copié en ligne par iCloud ou OneDrive, partage réseau, clé ou disque externe : à dire avant d'exporter.
    func sortDuMac(_ dossier: URL) -> Bool
}
