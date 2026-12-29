import Foundation

/// Passe des numéros de voix aux noms affichés, et retour.
public struct Etiquettes: Sendable {
    private let noms: [Int: String]

    /// `noms` : `Reunion.noms`.
    public init(_ noms: [Int: String]) {
        self.noms = noms.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.value.isEmpty }
    }

    public func nom(_ voix: Int) -> String {
        noms[voix] ?? (voix == 0 ? "Moi" : "Personne \(voix)")
    }

    /// `nil` = « Responsable non précisé », à écrire par l'écran ou l'export.
    public func nom(_ responsable: Responsable) -> String? {
        switch responsable {
        case .voix(let n): nom(n)
        case .nom(let n): n
        case .nonPrecise: nil
        }
    }

    /// Une personne par nom, dans l'ordre des voix : deux voix au même nom ne comptent qu'une fois.
    public func participants(_ voix: [Int]) -> [String] {
        voix.map(nom).reduce(into: []) { liste, nom in if !liste.contains(nom) { liste.append(nom) } }
    }

    public static func marque(_ voix: Int) -> String { "⟦\(voix)⟧" }

    /// « ⟦2⟧ » devient « Karim ».
    public func afficher(_ texte: String) -> String {
        texte.replacing(/⟦(\d{1,4})⟧/) { nom(Int($0.output.1) ?? 0) }
    }

    /// « Karim » devient « ⟦2⟧ », en mot entier seulement : « Karine » n'est pas touchée.
    /// À appliquer au texte rendu par le modèle et à toute correction saisie à l'écran.
    public func poser(_ texte: String, voix: [Int]) -> String {
        var marques: [String: Int] = [:]
        for v in voix.sorted() where v != 0 || noms[0] != nil {
            let n = nom(v)
            if n.count > 1, marques[n] == nil { marques[n] = v }
        }
        // Le nom le plus long d'abord : « Karim Benali » avant « Karim ».
        return marques.sorted { ($1.key.count, $0.key) < ($0.key.count, $1.key) }
            .reduce(texte) { Self.remplacer($1.key, par: Self.marque($1.value), dans: $0) }
    }

    private static func remplacer(_ mot: String, par marque: String, dans texte: String) -> String {
        // Le trait d'union compte comme une lettre : « Marc » n'est pas « Marc-Antoine ».
        func colle(_ c: Character?) -> Bool { c.map { $0.isLetter || $0.isNumber || $0 == "-" } ?? false }
        var sortie = ""
        var reste = texte[...]
        while let place = reste.range(of: mot) {
            let entier = !colle(texte[..<place.lowerBound].last) && !colle(texte[place.upperBound...].first)
            sortie += reste[..<place.lowerBound]
            sortie += entier ? marque : mot
            reste = reste[place.upperBound...]
        }
        return sortie + reste
    }
}
