import AppKit
import Noyau
import os

protocol Dictionnaire: Sendable {
    func connait(_ mot: String) -> Bool
}

struct DictionnaireDuMac: Dictionnaire {
    func connait(_ mot: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(
            of: mot, startingAt: 0, language: "fr", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        ).location == NSNotFound
    }
}

/// Remet les mots de l'entreprise que la transcription a mal écrits : variantes saisies d'abord, puis ressemblance de prononciation.
final class Vocabulaire {
    private static let journal = Logger(subsystem: "Reunions", category: "vocabulaire")
    /// Temps accordé au dictionnaire du Mac pour répondre.
    static let attente = Duration.seconds(10)
    /// Mesuré sur 18 835 mots, sans le dictionnaire : 1 faux remplacement à 0,8, 41 à 0,7.
    private static let seuil = 0.8
    private static let motsParGroupe = 3

    private let variantes: [String: String]
    private let motsParVariante: Int
    private let termes: [(mot: String, son: [UInt8])]
    private let dictionnaire: any Dictionnaire
    /// Ce qui reste du temps perdu à attendre le dictionnaire, sur toute la réunion.
    private var attente: Duration
    private var muet = false
    private var connus: [String: Bool] = [:]

    init(_ termes: [Terme], _ dictionnaire: any Dictionnaire, attente: Duration) {
        let paires = termes.flatMap { t in t.variantes.map { (Self.normaliser($0), t.mot) } }.filter { !$0.0.isEmpty && !$0.1.isEmpty }
        variantes = Dictionary(paires) { premier, _ in premier }
        motsParVariante = paires.map { $0.0.split(separator: " ").count }.max() ?? 0
        self.termes = termes.map { ($0.mot, Self.son(Self.lettres($0.mot))) }.filter { $0.1.count >= 4 }
        self.dictionnaire = dictionnaire
        self.attente = attente
    }

    func corriger(_ mots: [String]) -> (texte: String, remplacements: [Remplacement]) {
        var m = mots.map(Morceau.init)
        if !variantes.isEmpty { m = remplacer(m, parVariante) }
        if !termes.isEmpty { m = remplacer(m, parRessemblance) }
        var (texte, remplacements) = ("", [Remplacement]())
        for (rang, morceau) in m.enumerated() {
            texte += (rang == 0 ? "" : " ") + morceau.avant
            // Le même mot peut être déjà là, bien entendu cette fois : seule sa place dit lequel rétablir.
            if let origine = morceau.origine { remplacements.append(Remplacement(origine: origine, mot: morceau.coeur, place: texte.count)) }
            texte += morceau.coeur + morceau.apres
        }
        return (texte, remplacements)
    }

    // MARK: Parcours

    /// « l'Oazu, » donne « l' », « Oazu » et « , » : seul le milieu est comparé et remplacé.
    private struct Morceau {
        var avant: String
        var coeur: String
        var apres: String
        let lettres: [UInt8]
        /// Ce qui était écrit à la place de `coeur`, si le vocabulaire l'a remplacé.
        var origine: String?
        var fixe = false

        init(_ mot: String) {
            var reste = mot.drop(while: Self.estSigne)
            if let a = reste.firstIndex(where: { "'’".contains($0) }), reste.distance(from: reste.startIndex, to: a) <= 2 {
                reste = reste[reste.index(after: a)...]
            }
            let fin = reste.lastIndex { !Self.estSigne($0) }.map(reste.index(after:)) ?? reste.startIndex
            avant = String(mot[..<reste.startIndex])
            coeur = String(reste[..<fin])
            apres = String(reste[fin...])
            lettres = Vocabulaire.lettres(coeur)
        }

        static func estSigne(_ c: Character) -> Bool { !c.isLetter && !c.isNumber }
    }

    private struct Trouvaille {
        let mot: String
        let taille: Int
        var valeur = 1.0
        /// La variante saisie comprend l'article : « l'oiseau » pour « Wazuh ».
        var avecAvant = false
    }

    private func remplacer(_ m: [Morceau], _ trouver: ([Morceau], Int) -> Trouvaille?) -> [Morceau] {
        var sortie: [Morceau] = []
        var i = 0
        while i < m.count {
            guard let t = trouver(m, i) else { sortie.append(m[i]); i += 1; continue }
            var neuf = m[i]
            var origine = Self.texte(m[i..<i + t.taille])
            if t.avecAvant {
                let signes = neuf.avant.prefix(while: Morceau.estSigne)
                origine = neuf.avant.dropFirst(signes.count) + origine
                neuf.avant = String(signes)
            }
            neuf.coeur = t.mot
            neuf.apres = m[i + t.taille - 1].apres
            neuf.origine = origine == t.mot ? nil : origine
            neuf.fixe = true
            sortie.append(neuf)
            i += t.taille
        }
        return sortie
    }

    /// Mots qui se suivent sans signe entre eux et que rien n'a encore remplacés.
    private static func groupe(_ m: [Morceau], _ i: Int, _ taille: Int) -> ArraySlice<Morceau>? {
        guard i + taille <= m.count else { return nil }
        let g = m[i..<i + taille]
        guard g.allSatisfy({ !$0.fixe && !$0.coeur.isEmpty }), g.dropLast().allSatisfy({ $0.apres.isEmpty }),
            g.dropFirst().allSatisfy({ $0.avant.isEmpty })
        else { return nil }
        return g
    }

    private static func texte(_ groupe: ArraySlice<Morceau>) -> String { groupe.map(\.coeur).joined(separator: " ") }

    // MARK: Variantes saisies

    private static func normaliser(_ s: String) -> String {
        plat(s).replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.joined(separator: " ")
    }

    private func parVariante(_ m: [Morceau], _ i: Int) -> Trouvaille? {
        for taille in (1...motsParVariante).reversed() {
            guard let g = Self.groupe(m, i, taille).map(Self.texte) else { continue }
            if !m[i].avant.isEmpty, let mot = variantes[Self.normaliser(m[i].avant + g)] {
                return Trouvaille(mot: mot, taille: taille, avecAvant: true)
            }
            if let mot = variantes[Self.normaliser(g)] { return Trouvaille(mot: mot, taille: taille) }
        }
        return nil
    }

    // MARK: Ressemblance

    private func parRessemblance(_ m: [Morceau], _ i: Int) -> Trouvaille? {
        guard let t = meilleure(m, i) else { return nil }
        // « et share point » ressemble à « SharePoint », mais « share point » encore plus : « et » doit rester.
        return (i + 1..<i + t.taille).contains { (meilleure(m, $0)?.valeur ?? 0) > t.valeur } ? nil : t
    }

    private func meilleure(_ m: [Morceau], _ i: Int) -> Trouvaille? {
        var trouvee: Trouvaille?
        for taille in 1...Self.motsParGroupe {
            guard let g = Self.groupe(m, i, taille) else { break }
            let son = Self.son(g.flatMap(\.lettres))
            guard son.count >= 4 else { continue }
            for t in termes {
                let v = Self.ressemblance(son, t.son)
                if v >= Self.seuil, v > trouvee?.valeur ?? 0, !estFrancais(g) { trouvee = Trouvaille(mot: t.mot, taille: taille, valeur: v) }
            }
        }
        return trouvee
    }

    private func estFrancais(_ groupe: ArraySlice<Morceau>) -> Bool { groupe.allSatisfy { connait($0.coeur) } }

    /// Le dictionnaire du Mac expire parfois, surtout au premier appel, et répond alors « connu » sans erreur.
    /// « Connu » ne compte que s'il le redit après avoir refusé un mot impossible. Muet jusqu'au bout : tout est tenu pour français.
    private func connait(_ mot: String) -> Bool {
        if let c = connus[mot] { return c }
        while !muet {
            let debut = ContinuousClock.now
            if let c = reponse(mot) {
                connus[mot] = c
                return c
            }
            if attente <= .zero {
                muet = true
                Self.journal.error("Dictionnaire du Mac muet : plus aucun mot remplacé par ressemblance.")
            } else {
                Thread.sleep(forTimeInterval: 0.1)
                attente -= debut.duration(to: .now)
            }
        }
        return true
    }

    private func reponse(_ mot: String) -> Bool? {
        guard dictionnaire.connait(mot) else { return false }
        return dictionnaire.connait("xzqvkwj") ? nil : dictionnaire.connait(mot)
    }

    // MARK: Prononciation

    private static let nombres: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.numberStyle = .spellOut
        return f
    }()

    /// Les mots d'un texte comme ils s'entendent : « 9 » et « neuf » sont le même.
    static func sons(_ texte: String) -> [[UInt8]] {
        texte.replacing(/[0-9]+/) { " \(Int($0.output).flatMap { nombres.string(from: $0 as NSNumber) } ?? "") " }
            .split { !$0.isLetter }.map { son(lettres(String($0))) }.filter { !$0.isEmpty }
    }

    static func sonnentPareil(_ a: [UInt8], _ b: [UInt8]) -> Bool { ressemblance(a, b) >= seuil }

    private static func plat(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }

    private static func lettres(_ s: String) -> [UInt8] { Array(plat(s).filter { $0.isLetter || $0.isNumber }.utf8) }

    /// Appliquées dans cet ordre. « S » est le son de « ch ».
    private static let regles: [(de: [UInt8], vers: [UInt8])] = [
        ("eaux", "o"), ("eau", "o"), ("aux", "o"), ("au", "o"), ("eux", "u"), ("ph", "f"), ("sch", "S"), ("sh", "S"), ("ch", "S"),
        ("qu", "k"), ("ck", "k"), ("ouaz", "waz"), ("oaz", "waz"), ("oiz", "waz"), ("oi", "wa"), ("ou", "u"), ("oo", "u"), ("y", "i"),
        ("c", "k"), ("q", "k"), ("x", "ks"), ("z", "s"), ("h", ""), ("w", "u"),
    ].map { (Array($0.0.utf8), Array($0.1.utf8)) }

    /// Écriture approchée de la prononciation française, sans lettre double ni fin muette.
    private static func son(_ lettres: [UInt8]) -> [UInt8] {
        var o = lettres
        for r in regles where o.contains(r.de[0]) {
            var i = 0
            var neuf: [UInt8] = []
            while i < o.count {
                if o[i...].starts(with: r.de) { neuf += r.vers; i += r.de.count } else { neuf.append(o[i]); i += 1 }
            }
            o = neuf
        }
        o = o.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        guard o.count > 3 else { return o }
        if o.suffix(2) == Array("es".utf8) { return o.dropLast(2) }
        return "etd".utf8.contains(o.last!) ? o.dropLast() : o
    }

    /// 1 pour deux sons égaux, 0 pour deux sons sans rapport.
    private static func ressemblance(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let long = Double(max(a.count, b.count))
        guard 1 - Double(abs(a.count - b.count)) / long >= seuil else { return 0 }
        var ligne = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var diagonale = i
            ligne[0] = i + 1
            for (j, y) in b.enumerated() {
                let haut = ligne[j + 1]
                ligne[j + 1] = min(haut + 1, ligne[j] + 1, diagonale + (x == y ? 0 : 1))
                diagonale = haut
            }
        }
        return 1 - Double(ligne[b.count]) / long
    }
}
