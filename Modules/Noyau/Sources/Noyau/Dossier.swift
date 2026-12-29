import Foundation
import Synchronization

/// Un dossier par réunion. Trois règles tiennent l'ensemble :
/// 1. Chaque fichier a un seul auteur à la fois. Le moteur crée, l'application modifie ensuite.
/// 2. Un fichier présent est complet : il est écrit à côté, forcé sur le disque, puis renommé.
/// 3. Seule l'application supprime.
public struct DossierReunion: Codable, Sendable, Hashable {
    public let url: URL

    public init(_ url: URL) { self.url = url }

    /// Nom au hasard : ni titre ni participant dans un chemin.
    public init(racine: URL, id: UUID) {
        url = racine.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public enum Fichier: Sendable, Hashable {
        // Application seule.
        case reunion
        /// Notes privées. Aucun moteur ne les lit, aucun export ne les ajoute sans demande.
        case notes
        // Enregistrement.
        case son(Piste, prise: Int)
        // Moteur du son. `transcription` est écrit en dernier : sa présence veut dire « étape finie ».
        case prepare(Piste)
        case mots, separation, controle
        case extrait(Piste, Intervalle)
        case transcription
        // Moteur du texte.
        case morceau(version: Int, numero: Int)
        /// Demande à laquelle répondent les morceaux déjà écrits. Écrite par l'application, supprimée avec eux.
        case demandeDeRedaction
        case compteRendu(version: Int)

        public var chemin: String {
            switch self {
            case .reunion: "reunion.json"
            case .notes: "notes.txt"
            case .son(let piste, let prise): "\(Sous.son.rawValue)/\(prise)-\(piste.rawValue).caf"
            case .prepare(let piste): "\(Sous.son.rawValue)/\(piste.rawValue).wav"
            case .mots: "\(Sous.voix.rawValue)/mots.json"
            case .separation: "\(Sous.voix.rawValue)/separation.json"
            case .controle: "\(Sous.voix.rawValue)/controle.json"
            // Sans préfixe pour le son du Mac : les extraits des anciennes réunions portent déjà ce nom.
            case .extrait(let piste, let i):
                "\(Sous.voix.rawValue)/extraits/\(piste == .moi ? "moi-" : "")\(Int(i.debut * 1000))-\(Int(i.fin * 1000)).wav"
            case .transcription: "transcription.json"
            case .morceau(let version, let numero): "\(Sous.morceaux.rawValue)/\(version)/\(numero).json"
            case .demandeDeRedaction: "\(Sous.morceaux.rawValue)/demande.json"
            case .compteRendu(let version): "\(Sous.comptesRendus.rawValue)/\(version).json"
            }
        }
    }

    /// Une durée de vie par sous-dossier : chacun se supprime d'un bloc.
    public enum Sous: String, Sendable {
        /// Tout le son de la réunion, CAF d'origine compris, au plus tard jusqu'à `Reunion.sonAuPlusTard`.
        case son
        /// Mots bruts, tours de parole et extraits, jusqu'aux noms validés, avec la même date limite.
        case voix
        /// Rédaction en cours, jusqu'à l'écriture du compte rendu.
        case morceaux
        case comptesRendus = "comptes-rendus"
    }

    public func url(_ f: Fichier) -> URL { url.appending(path: f.chemin) }
    public func url(_ s: Sous) -> URL { url.appending(path: s.rawValue, directoryHint: .isDirectory) }
    public func existe(_ f: Fichier) -> Bool { FileManager.default.fileExists(atPath: url(f).path) }

    public func lire<T: Decodable>(_ type: T.Type, _ f: Fichier) throws -> T {
        try LigneJSON.lire(type, Data(contentsOf: url(f)))
    }

    public func ecrire(_ valeur: some Encodable, _ f: Fichier) throws {
        try Disque.ecrire(LigneJSON.ecrire(valeur), url(f))
    }

    /// Prises d'une piste et leur place dans le son mis bout à bout.
    /// La place suit la plus longue des deux pistes : un micro débranché avant la fin d'une prise ne décale pas la suivante.
    public func prises(_ piste: Piste) -> [PriseSurDisque] {
        let numeros = Set(contenu(url(.son)).compactMap { fichier -> Int? in
            guard fichier.pathExtension == "caf" else { return nil }
            return fichier.lastPathComponent.split(separator: "-").first.flatMap { Int($0) }
        })
        var debut = 0.0
        return numeros.sorted().compactMap { numero in
            let place = debut
            debut += duree(prise: numero) + Reunion.silenceEntrePrises
            return existe(.son(piste, prise: numero)) ? PriseSurDisque(fichier: url(.son(piste, prise: numero)), debut: place) : nil
        }
    }

    /// La plus longue des deux pistes, même coupée. Même valeur que `PriseDeSon.duree`.
    public func duree(prise numero: Int) -> Double {
        Piste.allCases.map { FormatSon.duree(caf: url(.son($0, prise: numero))) }.max() ?? 0
    }

    public var presence: Presence {
        var p = Presence(
            son: !contenu(url(.son)).isEmpty, voix: !contenu(url(.voix)).isEmpty, mots: existe(.mots),
            transcription: existe(.transcription),
            versions: contenu(url(.comptesRendus)).compactMap { Int($0.deletingPathExtension().lastPathComponent) }.sorted())
        p.extraits = !contenu(url(.voix).appending(path: "extraits")).isEmpty
        return p
    }

    private func contenu(_ u: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }
}

public struct PriseSurDisque: Sendable, Equatable {
    public let fichier: URL
    /// En secondes, dans le son mis bout à bout.
    public let debut: Double

    public init(fichier: URL, debut: Double) {
        self.fichier = fichier
        self.debut = debut
    }
}

/// Ce qui existe sur le disque pour une réunion. C'est la seule source de vérité sur l'avancement.
public struct Presence: Sendable, Equatable {
    public let son: Bool
    /// Extraits, mots ou tours de parole. Sans eux, une voix ne peut plus être écoutée ni séparée autrement.
    public let voix: Bool
    /// Il reste au moins un extrait à écouter. Un passage supprimé emporte ceux qui le font entendre : ils peuvent tous partir
    /// avant les noms.
    public var extraits = false
    public let mots: Bool
    public let transcription: Bool
    /// Versions de compte rendu, de la plus ancienne à la plus récente.
    public let versions: [Int]

    public init(son: Bool, voix: Bool, mots: Bool, transcription: Bool, versions: [Int]) {
        self.son = son
        self.voix = voix
        self.mots = mots
        self.transcription = transcription
        self.versions = versions
    }
}

public enum Disque {
    /// Réunion confiée à ce programme quand il est un moteur : il n'y ajoute que des sous-dossiers. Refaire le dossier d'une
    /// réunion déplacée ou supprimée poserait un faux dossier à la place du vrai.
    static let confiee = Mutex<URL?>(nil)

    /// Une coupure laisse l'ancien fichier ou le nouveau, jamais une moitié. Crée le dossier s'il manque.
    public static func ecrire(_ donnees: Data, _ url: URL) throws {
        let voisin = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).partiel")
        do {
            try creerDossier(url.deletingLastPathComponent())
            try donnees.write(to: voisin)
            // `fsync` seul peut laisser les données dans le cache du disque.
            let fd = open(voisin.path, O_RDONLY)
            defer { close(fd) }
            guard fd >= 0, fcntl(fd, F_FULLFSYNC) != -1, rename(voisin.path, url.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? FileManager.default.removeItem(at: voisin)
            throw estPlein(error) ? ErreurReunions.disquePlein : ErreurReunions.ecritureImpossible
        }
    }

    /// Dossier lisible par la personne seule.
    public static func creerDossier(_ url: URL) throws {
        guard let reunion = confiee.withLock({ $0 })?.path, "\(url.path)/".hasPrefix("\(reunion)/") else {
            return try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        // Un niveau à la fois : `mkdir` refuse quand le dossier du dessus n'existe plus.
        var dossier = reunion
        for nom in url.path.dropFirst(reunion.count).split(separator: "/") {
            dossier += "/\(nom)"
            guard mkdir(dossier, 0o700) == 0 || errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
    }

    /// Racine des réunions : lisible par la personne seule, et absente des sauvegardes Time Machine.
    public static func preparerRacine(_ url: URL) throws {
        try creerDossier(url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        var racine = url
        var valeurs = URLResourceValues()
        valeurs.isExcludedFromBackup = true
        try racine.setResourceValues(valeurs)
    }

    public static func estPlein(_ erreur: any Error) -> Bool {
        let e = erreur as NSError
        return (e.domain == NSPOSIXErrorDomain && [Int(ENOSPC), Int(EDQUOT)].contains(e.code))
            || (e.domain == NSCocoaErrorDomain && e.code == CocoaError.fileWriteOutOfSpace.rawValue)
    }
}

/// Empêche deux copies de l'application d'ouvrir le même dossier : la seconde prendrait l'enregistrement en cours
/// pour une coupure. Tenu par macOS, donc rendu même après un arrêt brutal.
public final class VerrouDeDossier: Sendable {
    private let fd: Int32

    /// Refuse avec `dejaOuverte` si une autre copie le tient.
    public init(_ dossier: URL) throws {
        // O_CLOEXEC : un moteur ne doit pas garder le verrou après la fin de l'application.
        fd = open(dossier.appending(path: ".verrou").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ErreurReunions.dossierIntrouvable }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw ErreurReunions.dejaOuverte
        }
    }

    deinit {
        // Un programme lancé au même instant tient encore une copie de ce fichier : le fermer ne rendrait pas le verrou.
        flock(fd, LOCK_UN)
        close(fd)
    }
}

public enum Emplacements {
    /// Nom technique stable des dossiers, conservé pour ouvrir les réunions des versions précédentes.
    public static let nom = "Reunions"
    /// Nom des fenêtres et des menus, également déclaré dans Ressources/Info.plist.
    public static let nomAffiche = "VoicePlume"

    /// Dans le bac à sable, ce chemin tombe dans le conteneur de l'application.
    /// « .noindex » tient Spotlight à l'écart, à vérifier sur un vrai Mac.
    public static var reunions: URL {
        URL.applicationSupportDirectory.appending(path: "\(nom).noindex", directoryHint: .isDirectory)
    }

    /// Dans l'application pendant la construction, sinon là où le paquet des modèles les pose.
    public static var modeles: URL {
        let livres = Bundle.main.resourceURL?.appending(path: "Modeles", directoryHint: .isDirectory)
        return livres.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            ?? URL(filePath: "/Library/Application Support/\(nom)/Modeles", directoryHint: .isDirectory)
    }
}
