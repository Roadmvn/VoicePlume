@testable import Assemblage
import Foundation
import Noyau

/// Connaît les mots donnés, refuse tous les autres.
struct PetitDictionnaire: Dictionnaire {
    var mots: Set<String> = []
    func connait(_ mot: String) -> Bool { mots.contains(mot) }
}

/// Répond « connu » à tout, comme le dictionnaire du Mac quand il expire.
struct DictionnaireMuet: Dictionnaire {
    func connait(_ mot: String) -> Bool { true }
}

func mots(_ texte: String, depuis debut: Double = 0) -> [Mot] {
    texte.split(separator: " ").enumerated().map { Mot(String($1), debut + Double($0) * 0.4, debut + Double($0) * 0.4 + 0.3) }
}

func piste(_ mots: [Mot]) -> PisteTranscrite { PisteTranscrite(mots: mots, paroles: mots.map { Intervalle($0.debut, $0.fin) }) }

func autres(_ mots: [Mot]) -> MotsTranscrits { MotsTranscrits(moi: .vide, autres: piste(mots)) }

/// Une variante sans aucun tour de parole.
let personne = Variante(tours: [], extraits: [:])

func donnees<T: Decodable>(_ type: T.Type, _ nom: String) throws -> T {
    let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "mots/\(nom).json")
    return try JSONDecoder().decode(type, from: Data(contentsOf: url))
}

func dossierTemporaire<R>(_ action: (URL) throws -> R) throws -> R {
    let url = URL.temporaryDirectory.appending(path: "assemblage-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    return try action(url)
}

func ecrireWav(_ son: [Float], _ url: URL) throws {
    let entiers = son.map { Int16(max(-1, min(1, $0)) * 32767) }
    try (SonWav.enTete(echantillons: son.count) + entiers.withUnsafeBytes { Data($0) }).write(to: url)
}

extension AssembleurStandard {
    /// Avec un dictionnaire qui ne connaît aucun mot.
    static func essai(_ texte: String, _ termes: [Terme], _ d: any Dictionnaire = PetitDictionnaire()) -> Replique {
        AssembleurStandard(d, attente: .milliseconds(300))
            .assembler(autres(mots(texte)), Separation(variantes: [personne]), vocabulaire: termes).repliques[0]
    }

    /// Les répliques du micro. Une seule voix y parle : tout ce qui compte est masqué ou non.
    func micro(_ mots: MotsTranscrits, _ son: SonPrepare) throws -> [Replique] {
        assembler(mots, Separation(variantes: [personne], repetitions: try repetitions(mots, son: son)), vocabulaire: [])
            .repliques.filter { $0.piste == .moi }
    }
}
