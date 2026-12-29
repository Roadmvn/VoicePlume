import Foundation
import Noyau

/// Ce qu'une nouvelle version ne doit pas dégrader : par réunion d'essai, des comptes de fautes.
struct Reference {
    private let fichier: URL
    private var reunions: [String: [String: Int]] = [:]

    init(_ fichier: URL) throws {
        self.fichier = fichier
        guard FileManager.default.fileExists(atPath: fichier.path) else { return }
        reunions = try JSONDecoder().decode([String: [String: Int]].self, from: Data(contentsOf: fichier))
    }

    /// Une faute de plus suffit : les modèles rendent toujours le même résultat. Ce qui n'a pas été mesuré n'est pas comparé.
    func pertes(_ reunion: String, _ fautes: [String: Int]) -> [String] {
        (reunions[reunion] ?? [:]).sorted { $0.key < $1.key }.compactMap { nom, avant in
            fautes[nom].flatMap { $0 > avant ? "\(nom) : \($0) au lieu de \(avant)" : nil }
        }
    }

    mutating func garder(_ reunion: String, _ fautes: [String: Int]) throws {
        reunions[reunion, default: [:]].merge(fautes) { $1 }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try Disque.ecrire(e.encode(reunions) + [0x0A], fichier)
    }

    /// Faux si cette version est moins bonne que la référence.
    mutating func juger(_ reunion: String, _ fautes: [String: Int], garder: Bool) throws -> Bool {
        let pertes = pertes(reunion, fautes), connue = reunions[reunion] != nil
        if garder {
            try self.garder(reunion, fautes)
            print("Référence gardée : \(fichier.path)")
            return true
        }
        guard pertes.isEmpty else {
            print("REFUSÉ, moins bon que la référence :\n  " + pertes.joined(separator: "\n  "))
            return false
        }
        print(connue ? "Au moins aussi bon que la référence." : "Aucune référence pour cette réunion : --garder l'enregistre.")
        return true
    }
}
