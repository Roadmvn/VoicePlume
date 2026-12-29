import Foundation
import Noyau

/// Ce qui a vraiment été dit, fichier `verite.json` écrit par `Essais/generer.py`.
struct Verite: Decodable {
    struct Participant: Decodable {
        let nom: String
        let piste: Piste
        let voix: String
        /// Négatif pour une personne loin du Mac. Absent : tout près.
        let niveauDb: Double?
    }

    struct Phrase: Decodable {
        let qui: String
        let piste: Piste
        let debut: Double
        let fin: Double
        let texte: String
    }

    let id: String
    let titre: String
    let date: String
    let participants: [Participant]
    let repliques: [Phrase]

    static func lire(_ dossier: URL) throws -> Verite {
        do {
            let d = JSONDecoder()
            d.keyDecodingStrategy = .convertFromSnakeCase
            return try d.decode(Verite.self, from: Data(contentsOf: dossier.appending(path: "verite.json")))
        } catch {
            throw ErreurEssai(raison: "Réunion d'essai illisible : \(dossier.path). Essais/generer.py la fabrique.")
        }
    }

    /// La première personne au micro.
    var proprietaire: String { participants.first { $0.piste == .moi }?.nom ?? "" }

    /// Personnes à qui la synthèse donne une voix anglaise.
    var anglophones: Set<String> { Set(participants.filter { $0.voix.contains("Anglais") }.map(\.nom)) }

    /// Personnes loin du Mac, dans la pièce.
    var eloignes: Set<String> { Set(participants.filter { ($0.niveauDb ?? 0) <= -10 }.map(\.nom)) }
}
