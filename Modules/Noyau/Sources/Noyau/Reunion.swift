import Foundation

/// Les deux sons, enregistrés et transcrits séparément.
public enum Piste: String, Codable, Sendable, CaseIterable {
    /// Le micro : toutes les voix autour du Mac.
    case moi
    /// Le son du Mac, sauf notre application : les participants à distance.
    case autres
}

/// Ce que la personne a décidé pour une réunion.
/// L'avancement du traitement n'est pas ici : il se déduit des fichiers présents (`EtapePreparation.suivante`).
public enum Statut: String, Codable, Sendable {
    /// Son en cours d'écriture. Trouvé au lancement, ce statut signale une coupure.
    case enregistrement
    /// Coupure constatée, ou Mac endormi plus de `Seuils.veilleFinale`. La personne choisit : préparer, enregistrer la suite ou
    /// supprimer.
    /// Sans réponse après `Seuils.joursAvantPreparation`, elle est préparée : le texte existe avant que le son disparaisse.
    case interrompue
    /// Quelqu'un a refusé. La personne choisit : tout supprimer ou garder ce qui précède.
    /// Sans réponse après `Seuils.joursApresRefus`, tout est supprimé.
    case refusee
    /// À préparer, en préparation ou prête.
    case acceptee
    /// Écrit avant toute suppression, pour la terminer au lancement suivant si elle a été coupée.
    case aSupprimer
}

/// Un enregistrement continu. Une réunion en a plusieurs quand elle reprend après une coupure.
public struct PriseDeSon: Codable, Sendable, Equatable, Identifiable {
    /// À partir de 1.
    public let numero: Int
    public let debut: Date
    /// Moment où la personne a confirmé que tout le monde est prévenu.
    /// Obligatoire : une prise ne peut pas exister sans ce rappel.
    public let prevenusLe: Date
    /// Secondes de son, sur la plus longue des deux pistes. Vaut 0 tant que la prise n'est pas arrêtée proprement.
    public var duree: Double

    public var id: Int { numero }

    public init(numero: Int, debut: Date, prevenusLe: Date, duree: Double = 0) {
        self.numero = numero
        self.debut = debut
        self.prevenusLe = prevenusLe
        self.duree = duree
    }
}

/// Un événement à signaler dans la transcription.
public struct Incident: Codable, Sendable, Equatable {
    public enum Genre: Codable, Sendable, Equatable {
        /// Rien n'a été enregistré entre `debut` et `fin`.
        case veille, coupure
        case micro(nom: String)
        case microAbsent
        case pisteMuette(Piste)
        /// Quelqu'un est arrivé après le début et a été prévenu à son tour.
        case rappel
        /// Une réunion à distance, la première ou une de plus, est entrée dans l'enregistrement en route. `debut` : l'heure où la
        /// personne a dit que tout le monde était prévenu.
        case autreVisio
    }

    public let genre: Genre
    /// Heure réelle, pour l'affichage.
    public let debut: Date
    public var fin: Date?
    /// Place dans le son, en secondes. Sert à ranger la ligne entre deux répliques.
    public let position: Double

    public init(_ genre: Genre, debut: Date, fin: Date? = nil, position: Double) {
        self.genre = genre
        self.debut = debut
        self.fin = fin
        self.position = position
    }
}

/// Dernier échec d'une étape, gardé pour ne pas recommencer sans fin.
public struct Echec: Codable, Sendable, Equatable {
    public let etape: EtapePreparation
    public let code: CodeEchec
    public let essais: Int

    public init(etape: EtapePreparation, code: CodeEchec, essais: Int) {
        self.etape = etape
        self.code = code
        self.essais = essais
    }
}

/// Fiche d'une réunion, fichier `reunion.json`.
/// Écrite par l'application seule, sur le fil principal, à travers `Catalogue`. Les moteurs ne la lisent pas.
/// Après la première version livrée, tout champ ajouté à un type enregistré doit être optionnel :
/// sinon les anciennes réunions ne s'ouvrent plus.
public struct Reunion: Codable, Sendable, Equatable, Identifiable {
    /// Silence placé entre deux prises quand elles sont mises bout à bout.
    public static let silenceEntrePrises = 1.0

    public let id: UUID
    public var titre: String
    public let debut: Date
    public var statut: Statut
    public var prises: [PriseDeSon]
    public var incidents: [Incident]
    /// Une visio a tenu le micro au moins `Seuils.visioInstallee` en tout pendant cette réunion, à n'importe quel moment. `nil` : ancienne
    /// réunion, on ne sait pas.
    public var visio: Bool?
    /// Nombre annoncé avant la réunion, personnes à distance comprises. Un repère, sans identité présumée.
    public var participantsPrevus: Int?
    /// Nom donné à chaque voix. Le numéro 0 est conservé pour les anciennes réunions.
    /// Même nom sur deux voix = une seule personne.
    public var noms: [Int: String]
    /// Rempli quand la personne valide les noms. Les extraits de voix sont alors supprimés.
    /// La rédaction ne l'attend pas : ses textes portent des marques, nommer ensuite suffit.
    public var nomsReglesLe: Date?
    /// Identifiant du `ModeleCompteRendu` à suivre pour la prochaine rédaction.
    public var modele: String
    /// Dernière version de compte rendu demandée. 0 = transcription seule, par exemple pour une réunion trop courte.
    /// Plus grande que la dernière version présente = une rédaction reste à faire, même après une fermeture.
    public var versionVoulue: Int
    /// Version choisie par la personne. `nil` = la plus récente.
    public var versionAffichee: Int?
    /// Date de relecture de la version affichée. `nil` = brouillon, ou aucun compte rendu.
    /// Tenue par `Catalogue` : la liste le sait ainsi sans ouvrir un fichier par réunion.
    public var reluLe: Date?
    /// Augmente à chaque correction de la transcription. Un compte rendu garde la révision qu'il a lue.
    public var revision: Int
    /// Recopié par `Catalogue` dès que `controle.json` existe. Ce fichier disparaît avec les extraits de voix :
    /// sans cette copie, un son dont la suppression a échoué une fois était oublié.
    public var controle: Controle?
    /// Écrit dès le refus, avant l'arrêt du son : si l'application disparaît entre les deux, la réunion ne passe pas pour un
    /// enregistrement coupé, que la purge ferait préparer.
    public var refuseLe: Date?
    /// La personne a relu et n'a plus besoin du son.
    public var sonInutileLe: Date?
    public var sonSupprimeLe: Date?
    public var echec: Echec?

    public init(
        id: UUID = UUID(), titre: String, debut: Date, statut: Statut = .enregistrement, prises: [PriseDeSon],
        incidents: [Incident] = [], visio: Bool? = nil, noms: [Int: String] = [:], modele: String = ModeleCompteRendu.equipe.id,
        participantsPrevus: Int? = nil
    ) {
        self.id = id
        self.titre = titre
        self.debut = debut
        self.statut = statut
        self.prises = prises
        self.incidents = incidents
        self.visio = visio
        self.participantsPrevus = participantsPrevus.flatMap { $0 > 0 ? $0 : nil }
        self.noms = noms
        self.modele = modele
        versionVoulue = 1
        revision = 1
    }

    /// Secondes de son, sans les trous.
    public var duree: Double { prises.reduce(0) { $0 + $1.duree } }

    /// Date limite du son, des extraits de voix et des mots bruts, avec ou sans texte. C'est elle que les écrans affichent.
    public var sonAuPlusTard: Date { debut.addingTimeInterval(Double(Seuils.joursSon) * 86_400) }

    /// Fin du dernier enregistrement, donc moment de la coupure.
    public var fin: Date { prises.last.map { $0.debut + $0.duree } ?? debut }

    /// Un refus resté sans réponse supprime tout après cette date.
    public var supprimeeSansReponse: Date { (refuseLe ?? fin).addingTimeInterval(Double(Seuils.joursApresRefus) * 86_400) }

    /// Début d'une prise dans le son mis bout à bout.
    public func position(dePrise numero: Int) -> Double {
        prises.filter { $0.numero < numero }.reduce(0) { $0 + $1.duree + Self.silenceEntrePrises }
    }
}
