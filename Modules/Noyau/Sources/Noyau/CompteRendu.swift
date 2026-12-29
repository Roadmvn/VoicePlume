import Foundation

// Les textes d'un compte rendu désignent les voix par une marque, « ⟦2⟧ », jamais par un nom.
// Renommer une voix met donc tout à jour sans relancer la rédaction. Voir `Etiquettes`.

public enum Responsable: Codable, Sendable, Hashable {
    case voix(Int)
    /// Personne citée qui ne parle pas dans la réunion, ou nom saisi à la main.
    case nom(String)
    case nonPrecise
}

/// Une décision ou une question restée ouverte.
public struct Ligne: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var texte: String
    /// Instants, en secondes, des répliques qui prouvent la ligne. Un instant reste juste
    /// si la transcription est redécoupée, un numéro de réplique non.
    public let preuves: [Double]
    /// Le code n'a pas retrouvé la ligne dans ses preuves.
    public var aVerifier: Bool
    /// Ajoutée par la personne : pas de preuve à montrer.
    public let manuelle: Bool

    public init(id: UUID = UUID(), texte: String, preuves: [Double], aVerifier: Bool = false, manuelle: Bool = false) {
        self.id = id
        self.texte = texte
        self.preuves = preuves
        self.aVerifier = aVerifier
        self.manuelle = manuelle
    }
}

public struct Tache: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var action: String
    public var responsable: Responsable
    /// Telle qu'elle a été dite. `nil` = date non précisée. Aucune date n'est calculée.
    public var echeance: String?
    public let preuves: [Double]
    public var aVerifier: Bool
    public let manuelle: Bool

    public init(
        id: UUID = UUID(), action: String, responsable: Responsable, echeance: String?, preuves: [Double],
        aVerifier: Bool = false, manuelle: Bool = false
    ) {
        self.id = id
        self.action = action
        self.responsable = responsable
        self.echeance = echeance
        self.preuves = preuves
        self.aVerifier = aVerifier
        self.manuelle = manuelle
    }
}

/// Une partie du résumé détaillé.
public struct Sujet: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var titre: String
    public var texte: String
    /// Début du passage résumé, en secondes : un clic permet de le relire. `nil` = pas de passage à montrer.
    public let debut: Double?

    public init(id: UUID = UUID(), titre: String, texte: String, debut: Double? = nil) {
        self.id = id
        self.titre = titre
        self.texte = texte
        self.debut = debut
    }
}

/// Fichier `comptes-rendus/<version>.json`. Créé par le moteur, puis corrigé par l'application.
/// Une nouvelle rédaction crée une nouvelle version : les corrections de l'ancienne restent.
public struct CompteRendu: Codable, Sendable, Equatable {
    public let version: Int
    public let modele: String
    /// Révision de la transcription lue par le moteur. Elle reste inchangée après une vérification manuelle.
    public let revision: Int
    public let creeLe: Date
    /// Version courte.
    public var resume: String
    /// Version détaillée.
    public var sujets: [Sujet]
    public var decisions: [Ligne]
    public var questions: [Ligne]
    public var taches: [Tache]
    /// `nil` = brouillon, à relire.
    public var reluLe: Date?
    /// Absente dans les anciennes versions. Ne vaut que pour la relecture datée de cette version.
    public var revisionRelue: Int?

    public func aRevoir(pour revisionActuelle: Int) -> Bool {
        revision < revisionActuelle && (reluLe == nil || revisionRelue != revisionActuelle)
    }

    public init(
        version: Int, modele: String, revision: Int, creeLe: Date, resume: String, sujets: [Sujet],
        decisions: [Ligne], questions: [Ligne], taches: [Tache]
    ) {
        self.version = version
        self.modele = modele
        self.revision = revision
        self.creeLe = creeLe
        self.resume = resume
        self.sujets = sujets
        self.decisions = decisions
        self.questions = questions
        self.taches = taches
    }
}

/// Un type de réunion. Les parties sont les mêmes pour tous : seuls l'ordre et la consigne changent.
public struct ModeleCompteRendu: Codable, Sendable, Equatable, Identifiable {
    public enum Partie: String, Codable, Sendable {
        case resume, decisions, questions, taches
    }

    public let id: String
    public let nom: String
    public let ordre: [Partie]
    /// Ajoutée à la consigne générale de rédaction.
    public let consigne: String

    public init(id: String, nom: String, ordre: [Partie], consigne: String) {
        self.id = id
        self.nom = nom
        self.ordre = ordre
        self.consigne = consigne
    }

    public static let equipe = ModeleCompteRendu(
        id: "equipe", nom: "Réunion d'équipe", ordre: [.resume, .decisions, .questions, .taches],
        consigne: "Réunion d'équipe. Le résumé dit ce qui a été discuté et ce qui change pour l'équipe.")

    public static let projet = ModeleCompteRendu(
        id: "projet", nom: "Suivi de projet", ordre: [.decisions, .taches, .questions, .resume],
        consigne: "Suivi de projet. Un sujet par chantier : où il en est, ce qui bloque, la suite.")

    public static let externe = ModeleCompteRendu(
        id: "externe", nom: "Rendez-vous externe", ordre: [.resume, .decisions, .taches, .questions],
        consigne: "Rendez-vous avec une autre société. Le résumé doit être compris par quelqu'un qui n'était pas là : "
            + "dis qui représente qui quand c'est dit, la demande, et ce que chacun s'engage à faire.")

    public static let tous = [equipe, projet, externe]

    public static func trouver(_ id: String) -> ModeleCompteRendu { tous.first { $0.id == id } ?? equipe }
}
