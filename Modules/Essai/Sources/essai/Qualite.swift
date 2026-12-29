import Foundation
import Noyau

/// Compare la transcription à ce qui a vraiment été dit.
enum Qualite {
    /// Mêmes règles que les mesures de l'étude : ni ponctuation ni majuscules, petits nombres en chiffres.
    static func mots(_ texte: String) -> [Substring] {
        let chiffres: [Substring: Substring] = [
            "zéro": "0", "un": "1", "une": "1", "deux": "2", "trois": "3", "six": "6", "quinze": "15", "vingt": "20",
        ]
        return texte.lowercased().split { !$0.isLetter && !$0.isNumber }.map { chiffres[$0] ?? $0 }
    }

    /// Mots à ajouter, retirer ou changer pour passer d'un texte à l'autre. Une ligne du tableau à la fois : deux heures de
    /// réunion font 200 millions de cases. `aPart` : ces mots-là sont aussi comptés seuls.
    static func fautes(_ attendus: [(mot: Substring, aPart: Bool)], _ lus: [Substring]) -> (toutes: Int, aPart: Int) {
        var toutes = Array(0...lus.count), aPart = [Int](repeating: 0, count: lus.count + 1)
        for a in attendus {
            let poids = a.aPart ? 1 : 0
            var diagonale = (toutes[0], aPart[0])
            (toutes[0], aPart[0]) = (toutes[0] + 1, aPart[0] + poids)
            for j in lus.indices {
                let change = a.mot == lus[j] ? 0 : 1, dessus = (toutes[j + 1], aPart[j + 1])
                var mieux = (diagonale.0 + change, diagonale.1 + change * poids)
                if dessus.0 + 1 < mieux.0 { mieux = (dessus.0 + 1, dessus.1 + poids) }
                if toutes[j] + 1 < mieux.0 { mieux = (toutes[j] + 1, aPart[j] + poids) }
                diagonale = dessus
                (toutes[j + 1], aPart[j + 1]) = mieux
            }
        }
        return (toutes[lus.count], aPart[lus.count])
    }

    /// Secondes communes. Aucune entre deux pistes : une voix n'en a qu'une.
    private static func commun(_ r: Replique, _ p: Verite.Phrase) -> Double {
        r.piste == p.piste ? max(0, min(r.fin, p.fin) - max(r.debut, p.debut)) : 0
    }

    /// Chaque voix prend le nom de la personne qu'elle recouvre le plus, comme quelqu'un qui écoute les extraits.
    /// 0 est toujours le propriétaire du Mac.
    static func noms(_ t: Transcription, _ v: Verite) -> [Int: String] {
        var communs: [Int: [String: Double]] = [:]
        for r in t.visibles {
            for p in v.repliques where commun(r, p) > 0 { communs[r.voix, default: [:]][p.qui, default: 0] += commun(r, p) }
        }
        return communs.compactMapValues { $0.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
            .merging([0: v.proprietaire]) { $1 }
    }

    /// Prises de parole d'une piste dont la plus grande part porte le bon nom.
    static func bienAttribuees(_ t: Transcription, _ piste: Piste, _ v: Verite, _ noms: [Int: String]) -> (justes: Int, total: Int) {
        let siennes = v.repliques.filter { $0.piste == piste }, repliques = t.visibles
        let justes = siennes.filter { p in
            let parts = repliques.reduce(into: [String: Double]()) { $0[noms[$1.voix] ?? "", default: 0] += commun($1, p) }
            return parts.max { $0.value < $1.value }.map { $0.value > 0 && $0.key == p.qui } ?? false
        }
        return (justes.count, siennes.count)
    }
}

/// Décisions et tâches, notées par `Essais/noter.py`.
struct Points: Decodable {
    private struct Note: Decodable { let bilan: Points }

    let attendues: Int
    let trouvees: Int
    let inventees: Int
    let enDouble: Int

    static func noter(_ compteRendu: URL, _ verite: URL, _ noms: [Int: String], avec programme: URL) throws -> Points {
        let p = Process(), sortie = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/env")
        p.arguments = [
            "python3", programme.path, verite.path, compteRendu.path, "--json", "--voix",
            noms.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","),
        ]
        p.standardOutput = sortie
        try p.run()
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        guard let note = try? d.decode(Note.self, from: sortie.fileHandleForReading.readToEnd() ?? Data()) else {
            throw ErreurEssai(raison: "\(programme.path) n'a rien noté")
        }
        return note.bilan
    }
}
