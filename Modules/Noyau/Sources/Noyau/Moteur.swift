import CryptoKit
import Foundation
import Synchronization

// Un moteur est un programme sans fenêtre, lancé pour une seule demande. Sa fin rend toute sa mémoire au Mac.
// Entrée standard : une ligne JSON (`AppelMoteur`), puis le tuyau reste ouvert. S'il se ferme, le moteur s'arrête.
// Sortie standard : une ligne JSON par `MessageMoteur`, la dernière étant `fini` ou `echec`, hors signes de vie.
// Rien de sensible dans les arguments ni sur la sortie d'erreur : les autres programmes peuvent les lire.
// Environnement : `ServiceMoteur.environnement` et rien d'autre.

/// Un programme par bibliothèque lourde. L'application n'en contient aucune.
public enum Programme: String, Codable, Sendable, CaseIterable {
    case son = "moteur-son"
    case texte = "moteur-texte"
}

public enum DemandeMoteur: Codable, Sendable, Equatable {
    /// Contrôle les empreintes et prépare les modèles. Une fois par version des modèles ou de macOS.
    case chauffer(Programme)
    case transcrire(DossierReunion)
    case separer(DossierReunion, vocabulaire: [Terme])
    case rediger(DossierReunion, DemandeDeRedaction)
    case repondre(Question)

    public var programme: Programme {
        switch self {
        case .chauffer(let programme): programme
        case .transcrire, .separer: .son
        case .rediger, .repondre: .texte
        }
    }

    /// Réunion que ce moteur a le droit de compléter.
    var dossier: DossierReunion? {
        switch self {
        case .transcrire(let d), .separer(let d, _), .rediger(let d, _): d
        case .chauffer, .repondre: nil
        }
    }
}

public struct DemandeDeRedaction: Codable, Sendable, Equatable {
    public let version: Int
    public let revision: Int
    public let modele: ModeleCompteRendu
    /// Noms connus au moment de rédiger. Le texte rendu, lui, ne contient que des marques.
    public let noms: [Int: String]

    public init(version: Int, revision: Int, modele: ModeleCompteRendu, noms: [Int: String]) {
        self.version = version
        self.revision = revision
        self.modele = modele
        self.noms = noms
    }
}

public struct AppelMoteur: Codable, Sendable, Equatable {
    /// Dossier des modèles.
    public let modeles: URL
    /// Lu par l'application dans ses ressources signées. Un moteur ne lit jamais un manifeste posé à côté des modèles :
    /// celui qui remplace un modèle remplacerait aussi son empreinte.
    public let manifeste: ManifesteModeles
    public let demande: DemandeMoteur

    public init(modeles: URL, manifeste: ManifesteModeles, demande: DemandeMoteur) {
        self.modeles = modeles
        self.manifeste = manifeste
        self.demande = demande
    }
}

public enum MessageMoteur: Codable, Sendable, Equatable {
    /// Envoyé par `ServiceMoteur` toutes les `Seuils.signeDeVie`, même pendant un calcul qui ne rend pas la main.
    case vivant
    /// De 0 à 1, pour la demande entière.
    case avancement(Double)
    case reponse(Reponse)
    case fini(Mesure)
    case echec(CodeEchec)
}

/// Relevé d'un moteur, sans aucun contenu. Sert à estimer le temps restant sur ce Mac.
public struct Mesure: Codable, Sendable, Equatable {
    public let secondes: Double
    /// Plus haut niveau de mémoire du programme, en Mo.
    public let picMo: Int
    /// Mémoire du Neural Engine, comptée à part par macOS. À ajouter à `picMo`.
    public let picNeuralMo: Int

    public init(secondes: Double, picMo: Int, picNeuralMo: Int) {
        self.secondes = secondes
        self.picMo = picMo
        self.picNeuralMo = picNeuralMo
    }

    /// La veille du Mac arrête aussi le moteur : elle n'est pas du calcul.
    public static func duProgramme(depuis debut: SuspendingClock.Instant) -> Mesure {
        var infos = rusage_info_v6()
        _ = withUnsafeMutablePointer(to: &infos) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        }
        return Mesure(
            secondes: debut.duration(to: .now) / .seconds(1), picMo: Int(infos.ri_lifetime_max_phys_footprint / 1_048_576),
            picNeuralMo: Int(infos.ri_lifetime_max_neural_footprint / 1_048_576))
    }
}

public enum LigneJSON {
    /// Une seule ligne : l'encodeur protège les sauts de ligne des textes.
    public static func ecrire(_ valeur: some Encodable) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(valeur)
    }

    public static func lire<T: Decodable>(_ type: T.Type, _ donnees: Data) throws -> T {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try d.decode(type, from: donnees)
    }

    /// Écrit une valeur et son saut de ligne. Si le programme d'en face a disparu, rend une erreur : sans `F_SETNOSIGPIPE`,
    /// macOS tuerait celui qui écrit (mesuré : l'application entière s'arrêtait, code 141).
    public static func envoyer(_ valeur: some Encodable, vers tuyau: FileHandle) throws {
        _ = fcntl(tuyau.fileDescriptor, F_SETNOSIGPIPE, 1)
        try tuyau.write(contentsOf: ecrire(valeur) + [0x0A])
    }

    /// Découpe sur le seul octet 0x0A. `FileHandle.bytes.lines` couperait aussi sur U+2028, permis dans un JSON.
    public static func lignes(_ source: FileHandle) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { suite in
            let lecture = Task {
                var ligne = Data()
                do {
                    for try await octet in source.bytes {
                        guard octet == 0x0A else { ligne.append(octet); continue }
                        suite.yield(ligne)
                        ligne.removeAll()
                    }
                    suite.finish()
                } catch {
                    suite.finish(throwing: error)
                }
            }
            suite.onTermination = { _ in lecture.cancel() }
        }
    }
}

/// Partie commune aux deux moteurs. Leur `main` se réduit à `await ServiceMoteur.servir { appel, dire in ... }`.
public enum ServiceMoteur {
    public typealias Dire = @Sendable (MessageMoteur) -> Void

    /// Variables données à un moteur, recopiées de l'application. Tout le reste est retiré : `GGML_BACKEND_PATH` ou
    /// `DYLD_INSERT_LIBRARIES` feraient charger du code étranger. Sans ces quatre-là, le cache de Core ML tomberait hors du bac
    /// à sable (mesuré : écriture refusée) et la préparation des modèles recommencerait à chaque lancement, 354 s au lieu de 60.
    public static let environnement = ProcessInfo.processInfo.environment.filter {
        ["HOME", "CFFIXED_USER_HOME", "TMPDIR", "APP_SANDBOX_CONTAINER_ID"].contains($0.key)
    }

    /// Lit la demande, la traite, annonce `fini` ou `echec`, puis termine le programme.
    /// Codes de sortie : 0 fini, 1 échec annoncé, 2 demande illisible, 3 application disparue.
    /// Toujours `_exit`, jamais `exit` : llama.cpp plante à la fermeture normale si son modèle est encore ouvert, et macOS
    /// écrit alors un rapport de plantage (mesuré).
    public static func servir(
        signeDeVie: Double = Seuils.signeDeVie, _ traiter: @escaping @Sendable (AppelMoteur, @escaping Dire) async throws -> Void
    ) async -> Never {
        let debut = SuspendingClock.now
        let sortie = Mutex(FileHandle.standardOutput)
        let dire: Dire = { message in sortie.withLock { try? LigneJSON.envoyer(message, vers: $0) } }
        // Sur son propre fil : Core ML garde les autres occupés pendant qu'il prépare un modèle.
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: signeDeVie)
                dire(.vivant)
            }
        }
        let (appels, suite) = AsyncStream<AppelMoteur?>.makeStream()
        Task.detached {
            var attendu = true
            do {
                for try await ligne in LigneJSON.lignes(.standardInput) where attendu {
                    attendu = false
                    suite.yield(try? LigneJSON.lire(AppelMoteur.self, ligne))
                }
            } catch {}
            // Sans l'application, plus personne ne peut arrêter ce programme ni profiter de son résultat.
            _exit(3)
        }
        for await appel in appels {
            guard let appel else { break }
            Disque.confiee.withLock { $0 = appel.demande.dossier?.url }
            do {
                try await traiter(appel, dire)
                dire(.fini(.duProgramme(depuis: debut)))
                _exit(0)
            } catch {
                dire(.echec(code(error)))
                _exit(1)
            }
        }
        _exit(2)
    }

    static func code(_ erreur: any Error) -> CodeEchec {
        switch erreur as? ErreurReunions {
        case .moteur(let code): code
        case .disquePlein: .disquePlein
        default: Disque.estPlein(erreur) ? .disquePlein : .interne
        }
    }
}

/// Fichier `manifeste.json` des ressources de l'application, donc signé avec elle.
/// Changer de modèle ou de réglage ne demande aucun changement de code.
public struct ManifesteModeles: Codable, Sendable, Equatable {
    public struct Fichier: Codable, Sendable, Equatable {
        /// Relatif au dossier des modèles.
        public let chemin: String
        public let octets: Int64
        public let sha256: String

        public init(chemin: String, octets: Int64, sha256: String) {
            self.chemin = chemin
            self.octets = octets
            self.sha256 = sha256
        }
    }

    public struct Redaction: Codable, Sendable, Equatable {
        public let chemin: String
        /// Mémoire minimale du Mac pour prendre ce choix, en Go.
        public let macMinimumGo: Int
        /// En tokens. La réunion est lue par morceaux : la mémoire ne dépend pas de sa durée. Mesuré sur une heure de réunion :
        /// 8 192 au lieu de 16 384 n'économise que 0,15 Go et prend 719 s au lieu de 570.
        public let contexte: Int
        /// Mémoire que le modèle verrouille tant qu'il est ouvert, en Mo. macOS ne peut pas la reprendre.
        /// À mesurer sur le Mac entier (`vm_stat`, pages « wired ») : le programme, lui, n'en déclare que 650.
        public let memoireMo: Int
        /// Vrai seulement quand le modèle a réussi le test des dix questions.
        public let questions: Bool

        public init(chemin: String, macMinimumGo: Int, contexte: Int, memoireMo: Int, questions: Bool) {
            self.chemin = chemin
            self.macMinimumGo = macMinimumGo
            self.contexte = contexte
            self.memoireMo = memoireMo
            self.questions = questions
        }
    }

    public let version: String
    /// Dossier de Parakeet et dossier des modèles de voix.
    public let transcription: String
    public let voix: String
    /// Du meilleur au plus léger. Vide = aucun modèle de rédaction validé : l'application s'arrête à la transcription.
    public let redactions: [Redaction]
    public let fichiers: [Fichier]

    public init(version: String, transcription: String, voix: String, redactions: [Redaction], fichiers: [Fichier]) {
        self.version = version
        self.transcription = transcription
        self.voix = voix
        self.redactions = redactions
        self.fichiers = fichiers
    }

    public static func lire(_ fichier: URL) throws -> ManifesteModeles {
        do {
            return try LigneJSON.lire(ManifesteModeles.self, Data(contentsOf: fichier))
        } catch {
            throw ErreurReunions.moteur(.modeleAbsent)
        }
    }

    /// Aucun modèle : l'application lit les réunions, mais n'en enregistre pas.
    public static let vide = ManifesteModeles(version: "", transcription: "", voix: "", redactions: [], fichiers: [])

    /// Celui de l'application qui tourne. Absent ou illisible : `vide`, et l'écran dit « Installation incomplète ».
    public static func livre() -> ManifesteModeles {
        Bundle.main.url(forResource: "manifeste", withExtension: "json").flatMap { try? lire($0) } ?? vide
    }

    /// Premier choix que ce Mac peut porter. L'application et le moteur font le même calcul.
    public func redaction(pour machine: Machine = .actuelle) -> Redaction? {
        redactions.first { $0.macMinimumGo <= machine.memoireGo }
    }

    private func fichiers(_ chemins: [String]) -> [Fichier] {
        fichiers.filter { f in chemins.contains { f.chemin == $0 || f.chemin.hasPrefix($0 + "/") } }
    }

    /// Contrôle rapide, à chaque lancement : tous les fichiers sont là, avec la bonne taille.
    public func sontPresents(_ chemins: [String], dans dossier: URL) -> Bool {
        let voulus = fichiers(chemins)
        return !voulus.isEmpty && voulus.allSatisfy {
            (try? dossier.appending(path: $0.chemin).resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) == $0.octets
        }
    }

    /// Contrôle complet, à chaque nouvelle version : compare l'empreinte des fichiers de ces dossiers.
    /// Les modèles sont hors de la signature de l'application : un autre programme peut les avoir remplacés.
    public func verifier(_ chemins: [String], dans dossier: URL) throws {
        let voulus = fichiers(chemins)
        guard !voulus.isEmpty else { throw ErreurReunions.moteur(.modeleAbsent) }
        for f in voulus {
            guard let lecteur = try? FileHandle(forReadingFrom: dossier.appending(path: f.chemin)) else {
                throw ErreurReunions.moteur(.modeleAbsent)
            }
            defer { try? lecteur.close() }
            var calcul = SHA256()
            var octets: Int64 = 0
            // Chaque bloc est rendu aussitôt : sinon le fichier entier reste en mémoire, soit 2,7 Go pour la rédaction.
            while try autoreleasepool(invoking: {
                guard let bloc = try lecteur.read(upToCount: 4 << 20), !bloc.isEmpty else { return false }
                calcul.update(data: bloc)
                octets += Int64(bloc.count)
                return true
            }) {}
            guard octets == f.octets, calcul.finalize().map({ String(format: "%02x", $0) }).joined() == f.sha256 else {
                throw ErreurReunions.moteur(.modeleAbime)
            }
        }
    }
}
