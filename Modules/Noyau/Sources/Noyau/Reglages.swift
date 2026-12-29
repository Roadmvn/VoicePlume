import Foundation

/// Un mot de l'entreprise et les façons dont il est souvent mal écrit.
public struct Terme: Codable, Sendable, Hashable {
    public var mot: String
    public var variantes: [String]

    public init(_ mot: String, variantes: [String] = []) {
        self.mot = mot
        self.variantes = variantes
    }
}

public struct Micro: Codable, Sendable, Hashable, Identifiable {
    /// Identifiant CoreAudio, stable d'un branchement à l'autre.
    public let id: String
    public let nom: String

    public init(id: String, nom: String) {
        self.id = id
        self.nom = nom
    }
}

/// Fichier `reglages.json`, à la racine du dossier des réunions.
public struct Reglages: Codable, Sendable, Equatable {
    /// Dernier essai du son du Mac. macOS ne dit pas si l'accès est refusé : seul un essai le montre.
    public struct EssaiVisio: Codable, Sendable, Equatable {
        public let date: Date
        public let recu: Bool
        /// Une nouvelle version de l'application ou de macOS peut faire perdre l'accès : l'essai est à refaire.
        public let versions: String

        public init(date: Date, recu: Bool, versions: String) {
            self.date = date
            self.recu = recu
            self.versions = versions
        }

        /// Celles de l'application et du Mac en ce moment. Un essai fait avec d'autres ne vaut plus.
        public static var versionsActuelles: String {
            let mac = ProcessInfo.processInfo.operatingSystemVersion
            return "\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") / "
                + "\(mac.majorVersion).\(mac.minorVersion).\(mac.patchVersion)"
        }

        public var aJour: Bool { versions == Self.versionsActuelles }
    }

    /// Nom du propriétaire du Mac dans les comptes rendus.
    public var nom = ""
    /// `nil` = automatique. Voir `Enregistreur.demarrer`.
    public var micro: Micro?
    /// Proposer d'enregistrer quand une réunion à distance commence. `nil` = non : la personne le demande.
    public var proposerADistance: Bool? {
        didSet { proposerEnregistrement = proposerADistance ?? false }
    }
    /// La première version rejette le fichier entier si cette clé manque. Conserver l'ancienne valeur
    /// au décodage sans en déduire un accord pour les suggestions dans la nouvelle version.
    private var proposerEnregistrement: Bool? = false
    /// Pages du premier lancement déjà terminées, de 0 à 5.
    public var accueil = 0
    /// `nil` : macOS n'a jamais demandé l'accès au son du Mac.
    public var essaiVisio: EssaiVisio?
    /// Versions des modèles, de l'application et de macOS pour lesquelles les moteurs ont été préparés.
    public var modelesPrepares: String?
    /// Secondes de calcul par minute de son, par étape, mesurées sur ce Mac. Sans mesure, aucun temps restant n'est affiché.
    public var vitesses: [Int: Double] = [:]
    public var vocabulaire: [Terme] = []

    public init() {}

    /// Nom du propriétaire du Mac. À défaut, celui de sa session : « Moi » ne dit rien à qui reçoit un compte rendu.
    public var proprietaire: String { nom.allSatisfy(\.isWhitespace) ? NSFullUserName() : nom }
}

/// Tous les seuils au même endroit. Ceux qui ne disent pas « mesuré » sont des propositions, à régler pendant l'essai.
public enum Seuils {
    // Visio
    /// Micro ouvert par une visio depuis 6 s : proposer d'enregistrer.
    public static let visioDetectee = 6.0
    /// Micro lâché depuis 16 s : la visio est finie. Proposer d'arrêter, et revenir au micro du Mac.
    public static let visioFinie = 16.0
    /// L'écoute regarde qui tient le micro toutes les 2 s : elle peut remarquer un début avec ce retard.
    public static let visioEcoute = 2.0
    /// La même application reprend le micro dans les 10 s qui suivent la fin de la visio : une coupure de réseau ou un changement
    /// de casque, sans question. Au-delà, l'application demande si c'est la même réunion, et l'enregistrement continue.
    public static let visioReprise = 10.0
    /// Une application présente au clic, ou arrivée dans les 3 premières minutes, peut faire une réunion à distance, si elle reste
    /// (`visioInstallee`). Sinon la réunion se tient autour d'une table : une application qui prend ou lâche le micro n'y demande rien.
    public static let premiereVisio = 180.0
    /// Micro tenu 3 min EN TOUT dans cet enregistrement : une vraie visio. Seul compte le temps où l'application le tient vraiment :
    /// plusieurs essais d'appel de quelques secondes n'en font pas une.
    public static let visioInstallee = 180.0
    /// `Niveaux.silence` atteint 5 min : demander si la réunion est finie. Une voix qui revient retire la question.
    public static let silenceProlonge = 300.0
    /// 30 min sans parole : arrêter, quelle que soit la question affichée. « Continuer » vaut une parole : le compte repart de zéro.
    public static let silenceMaximal = 1800.0
    /// « Arrêter » cliqué, sans réponse depuis 10 min : arrêter, même si l'on parle ou si une visio est en cours. Visio finie depuis
    /// 10 min : arrêter, à condition que personne n'ait parlé depuis `silenceProlonge`. Sinon la suite se tient autour d'une table :
    /// seul `silenceMaximal` s'applique.
    public static let arretDeSecours = 600.0
    /// 8 h d'enregistrement : arrêter. Un Mac oublié n'enregistre pas toute la nuit.
    public static let dureeMaximale = 28_800.0
    /// Pendant une réunion à distance, une autre visio commence, son du Mac enregistré, et personne ne répond : arrêter bien plus
    /// tôt, ses participants ne sont peut-être pas prévenus. Si elle lâche le micro avant, la question s'en va.
    public static let autreVisio = 60.0
    /// Mac endormi plus de 10 min : l'enregistrement finit là où il s'est endormi. Fermer son Mac est le geste de fin de réunion :
    /// rouvert au bureau ou chez soi, il ne doit pas se remettre à enregistrer. Deux sommeils ne s'additionnent que si personne n'a
    /// parlé entre les deux.
    public static let veilleFinale = 600.0
    public static let nouvelleProposition = 600.0
    public static let propositionVisible = 60.0

    // Enregistrement
    /// Zéros exacts au micro : une vraie panne.
    public static let pisteMuette = 10.0
    /// Zéros exacts sur le son du Mac pendant qu'une application tient le micro et la sortie. Bien plus long que pour le micro :
    /// il se peut que personne ne parle. À régler sur une vraie visio.
    public static let visioMuette = 60.0
    /// L'écoute du son du Mac est rouverte une première fois avant d'alerter.
    public static let visioReparee = 30.0
    /// Après une coupure de moins d'une heure, proposer d'enregistrer la suite.
    public static let suiteProposee = 3600.0
    public static let minutesPourDemarrer = 30
    public static let minutesConseillees = 120
    /// Place réservée d'avance dans chaque fichier son : l'alerte arrive dix minutes avant l'arrêt. Voir `FormatSon.reserve`.
    public static let minutesReservees = 10

    // Contrôle du texte
    /// Un passage de 30 s de parole dont les mots sont moins sûrs que cela, en moyenne, est à relire. Mesuré sur 60 passages
    /// plus ou moins bruités : 18 des 24 passages à plus de 10 % de mots faux sont vus, aucun bon passage n'est signalé à tort.
    /// Une moyenne sur la piste entière ne voit rien : 0,95 avec une minute inaudible au milieu.
    public static let confianceMinimale: Float = 0.92
    public static let passageControle = 30.0
    /// Parole d'au moins 3 s sans aucun mot.
    public static let parolesSansTexte = 3.0
    /// Moins d'une minute de parole : pas de compte rendu.
    public static let paroleMinimale = 60.0
    /// Le son attend l'accord de la personne tant que le contrôle n'a pas été réglé sur de vraies réunions.
    /// Mesuré sur des voix de synthèse : il laissait supprimer un son dont le texte avait 15 % de mots faux.
    public static let suppressionAutomatique = false

    // Écho sans casque
    /// Ressemblance entre le son du micro et celui du Mac. Les mots ou le niveau doivent le confirmer : la personne parle peut-être
    /// par-dessus l'écho. Mesuré sur 170 sons de synthèse : 5577 échos masqués en entier sur 5778, 116 mots de la personne masqués à
    /// tort sur 32 462.
    public static let echo = 0.6
    /// Retard cherché, en secondes : une enceinte sans fil ou un téléviseur peut en ajouter beaucoup. Au-delà de 0,3 s, un retard ne
    /// compte que s'il revient dans la réunion.
    public static let retardEcho = 0.0...3.0

    // Conservation
    /// Son, extraits de voix et mots bruts, au plus tard. Annoncé aux participants : à ne changer qu'avec la conformité.
    public static let joursSon = 7
    /// Coupure sans réponse : préparée à ce moment, ce qui laisse deux jours avant la date limite du son.
    public static let joursAvantPreparation = 5
    /// Refus sans réponse : tout est supprimé.
    public static let joursApresRefus = 1
    /// La purge passe toutes les heures et prend une heure d'avance : la date limite n'est jamais dépassée.
    public static let purge = 3600.0

    // Voix
    /// Une voix du micro compte à partir de ce nombre de mots, répétitions exclues. Plus brève, c'est souvent un reste d'écho, qui
    /// effacerait le nom du propriétaire. Mesuré sur 68 sons : même résultat de 15 à 25, et à 30 une personne qui parle 11 s est
    /// perdue. Une part des mots effacerait une personne discrète d'une longue réunion.
    public static let motsDUneVoix = 20
    public static let extrait = 8.0

    // Moteurs
    public static let signeDeVie = 10.0
    /// Plus aucun message, même pas un signe de vie : le programme est figé.
    public static let moteurMuet = 300.0
    /// Des signes de vie, mais aucun avancement. Mesuré : 354 s de calcul normal sans avancer, quand Core ML prépare un modèle.
    public static let moteurBloque = 1800.0
    public static let essaisParEtape = 2
    /// Part de la mémoire du Mac qui doit rester disponible une fois le modèle de rédaction ouvert. À régler sur un Mac de 8 Go.
    public static let partLibreMinimale = 0.15
}

/// Ce que le Mac peut faire.
public struct Machine: Sendable, Equatable {
    public let memoireGo: Int
    public let puceApple: Bool

    public init(memoireGo: Int, puceApple: Bool) {
        self.memoireGo = memoireGo
        self.puceApple = puceApple
    }

    public static var actuelle: Machine {
        #if arch(arm64)
        let apple = true
        #else
        let apple = false
        #endif
        return Machine(memoireGo: Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded()), puceApple: apple)
    }

    /// 8 Go : prévenir de fermer les applications inutiles pendant la rédaction.
    public var juste: Bool { memoireGo <= 8 }

    /// Part de la mémoire encore disponible, de 0 à 1. Même valeur que la commande `memory_pressure`, lisible dans le bac à sable.
    public static var partLibre: Double {
        var niveau: Int32 = 0
        var taille = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_level", &niveau, &taille, nil, 0) == 0 ? Double(niveau) / 100 : 0
    }

    /// À vérifier avant d'ouvrir un modèle. Mesuré : macOS ne peut rien reprendre du modèle de rédaction tant qu'il est ouvert.
    /// Attendre l'alerte du Mac serait trop tard.
    public func aLaPlace(pour memoireMo: Int, partLibre: Double = Machine.partLibre) -> Bool {
        partLibre - Double(memoireMo) / Double(memoireGo * 1024) >= Seuils.partLibreMinimale
    }

    /// Place réellement libre, sans compter ce que macOS pourrait purger plus tard.
    public static func octetsLibres(_ url: URL) -> Int64 {
        var s = statfs()
        return statfs(url.path, &s) == 0 ? Int64(s.f_bavail) * Int64(s.f_bsize) : 0
    }
}
