import Foundation

/// Débuts de mots à retrouver dans un texte, sans tenir compte des accents ni des majuscules.
struct MotsCherches {
    let debuts: [String]

    /// Ce que la personne tape : « fact » trouve déjà « factures ».
    init(saisie: String) { debuts = Self.mots(saisie) }

    /// Une question entière : sans ses mots de liaison, et sans la fin des mots, qui change avec le nombre et la conjugaison.
    /// « décidé » doit trouver « décision ».
    init(question: String) {
        debuts = Self.mots(question).filter { ($0.count > 2 || $0.contains(where: \.isNumber)) && !Self.liaisons.contains($0) }
            .map { $0.contains(where: \.isNumber) ? $0 : String($0.prefix(max(4, $0.count - 2))) }
            .reduce(into: []) { liste, mot in if !liste.contains(mot) { liste.append(mot) } }
    }

    /// Rangs des mots présents.
    func presents(dans texte: String) -> Set<Int> {
        let simple = Self.simplifier(texte)
        return Set(debuts.indices.filter { Self.place(debuts[$0], dans: simple) != nil })
    }

    func tousPresents(dans texte: String) -> Bool {
        let simple = Self.simplifier(texte)
        return !debuts.isEmpty && debuts.allSatisfy { Self.place($0, dans: simple) != nil }
    }

    /// 160 caractères au plus autour du premier mot trouvé, sur une ligne et, si possible, sans couper un mot.
    func extrait(_ texte: String) -> String {
        let ligne = texte.surUneLigne
        guard ligne.count > 160 else { return ligne }
        // Le texte simplifié garde le nombre de caractères, à un « œ » près.
        let simple = Self.simplifier(ligne)
        let avant = debuts.compactMap { Self.place($0, dans: simple) }.min().map { simple[..<$0].count } ?? 0
        var debut = ligne.index(ligne.startIndex, offsetBy: max(0, avant - 60), limitedBy: ligne.endIndex) ?? ligne.startIndex
        // Une longue adresse n'a pas d'espace : couper au-delà du mot trouvé le ferait disparaître de l'extrait.
        let mot = ligne.index(debut, offsetBy: min(avant, 60), limitedBy: ligne.endIndex) ?? ligne.endIndex
        if debut > ligne.startIndex { debut = ligne[debut..<mot].firstIndex(of: " ").map(ligne.index(after:)) ?? debut }
        var fin = ligne.index(debut, offsetBy: 158, limitedBy: ligne.endIndex) ?? ligne.endIndex
        if fin < ligne.endIndex { fin = ligne[mot..<fin].lastIndex(of: " ") ?? fin }
        return (debut > ligne.startIndex ? "…" : "") + ligne[debut..<fin] + (fin < ligne.endIndex ? "…" : "")
    }

    /// Premier mot qui commence ainsi.
    private static func place(_ debut: String, dans simple: String) -> String.Index? {
        var depart = 0
        while let octet = simple.octet(de: debut, depuis: depart) {
            let place = simple.utf8.index(simple.startIndex, offsetBy: octet)
            if !(simple[..<place].last.map { $0.isLetter || $0.isNumber } ?? false) { return place }
            depart = octet + debut.utf8.count
        }
        return nil
    }

    private static func simplifier(_ texte: String) -> String {
        let simple = texte.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return simple.octet(de: "œ") != nil ? simple.replacing("œ", with: "oe") : simple
    }

    /// « l'espace » donne « espace » : la lettre élidée trouverait la moitié des mots en l.
    private static func mots(_ texte: String) -> [String] {
        simplifier(texte).replacing(/\b[a-z]{1,2}['’]/, with: " ").split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static let liaisons = Set(
        """
        les des une aux par pour sur sous dans avec sans entre vers chez depuis pendant avant apres mais donc car puis
        que qui quoi dont est sont ete etait etaient etre sera avoir avait avons avez ont suis sommes etes
        quel quelle quels quelles quand comment pourquoi combien lequel laquelle
        elle ils elles nous vous leur leurs lui eux moi toi son ses mes tes nos vos notre votre mon ton cette ces cet cela
        tout tous toute toutes plus moins tres bien aussi encore deja pas non oui
        fait faire faut doit doivent peut dit dire parle parler reunion reunions
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}

extension String {
    /// Place de `autre`, qui n'est pas vide, en octets. Mesuré sur 4 Mo : 7 ms, contre 200 à 500 avec `range(of:)` ou `contains`.
    func octet(de autre: String, depuis depart: Int = 0) -> Int? {
        var ici = self, la = autre
        return ici.withUTF8 { i in
            la.withUTF8 { l in
                guard let base = i.baseAddress, let trouve = memmem(base + depart, i.count - depart, l.baseAddress!, l.count) else { return nil }
                return UnsafeRawPointer(base).distance(to: trouve)
            }
        }
    }

    var surUneLigne: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
