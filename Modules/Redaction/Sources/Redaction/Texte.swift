import Foundation
import Synchronization

/// Compare des textes français sans modèle : accents, nombres écrits en lettres, mots qui comptent.
enum Texte {
    static func plat(_ texte: String) -> String {
        texte.lowercased().replacing("œ", with: "oe").replacing("’", with: "'")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
    }

    private static let unites: [String: Int] = {
        let suite = "zero un deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze seize"
        var u = Dictionary(uniqueKeysWithValues: suite.split(separator: " ").enumerated().map { (String($1), $0) })
        u.merge(["une": 1, "vingt": 20, "vingts": 20, "trente": 30, "quarante": 40, "cinquante": 50, "soixante": 60]) { $1 }
        return u
    }()

    private static let motsConnus = Memoire<String, [String]>()

    /// Mots en minuscules, sans accents, nombres en chiffres : « douze mille cinq cents » et « 12 500 » donnent 12500, « midi » 12.
    static func mots(_ texte: String) -> [String] {
        motsConnus.lire(texte) { lireMots(texte) }
    }

    private static func lireMots(_ texte: String) -> [String] {
        let t = plat(texte)
            .replacing(/\bapres-midi\b/, with: "apresmidi").replacing(/\bmidi\b/, with: "12")
            .replacing(/\b\d{1,3}(?:[ .\u{a0}\u{202f}]\d{3})+\b/) { $0.output.filter(\.isNumber) }
            .replacing(/\b1er\b|\bpremier (?=janv|fevr|mars|avril|mai|juin|juil|aout|sept|octo|nove|dece)/, with: "1 ")
            .replacing(/\b(\d{1,6})(?:,(\d))? ?k ?(?:€|euros?)/) { "\((Int($0.output.1) ?? 0) * 1000 + (Int($0.output.2 ?? "") ?? 0) * 100) euros" }
        // Pas \d : il accepte aussi le « ³ » de « 20 m³ ».
        let bruts = t.matches(of: /[0-9]+|[a-z]+|%/).map { String($0.output) }
        var sortie: [String] = []
        var i = 0
        while i < bruts.count {
            let (valeur, lus) = nombre(bruts[i...])
            // « un » seul est presque toujours un article.
            if lus == 0 || (lus == 1 && ["un", "une"].contains(bruts[i])) {
                sortie.append(bruts[i])
                i += 1
            } else {
                sortie.append(String(valeur))
                i += lus
            }
        }
        return sortie
    }

    /// Nombre écrit en lettres au début de la suite, et combien de mots il occupe.
    private static func nombre(_ mots: ArraySlice<String>) -> (valeur: Int, lus: Int) {
        var (total, bloc, lus) = (0, 0, 0)
        var i = mots.startIndex
        while i < mots.endIndex {
            let mot = mots[i]
            let reste = bloc % 100
            if mot == "et", lus > 0, (20...60).contains(reste), i + 1 < mots.endIndex, ["un", "une", "onze"].contains(mots[i + 1]) {
                i += 1
                lus += 1
                continue
            }
            if mot == "mille", total == 0 {
                (total, bloc) = (max(bloc, 1) * 1000, 0)
            } else if mot == "cent" || mot == "cents", bloc < 20 {
                bloc = max(bloc, 1) * 100
            } else if mot == "vingt" || mot == "vingts", reste == 4 {
                bloc += 76
            } else if let u = unites[mot], suit(reste, u) || lus == 0 || (bloc == 0 && total > 0) {
                bloc += u
            } else {
                break
            }
            i += 1
            lus += 1
        }
        return (total + bloc, lus)
    }

    /// « deux, trois jours » fait deux nombres, « soixante-douze » un seul.
    private static func suit(_ reste: Int, _ unite: Int) -> Bool {
        switch reste {
        case 0: unite > 0
        case 10, 70, 90: (7...9).contains(unite)
        case 20, 30, 40, 50: (1...9).contains(unite)
        case 60, 80: (1...19).contains(unite)
        default: false
        }
    }

    static func nombres(_ texte: String) -> Set<String> {
        Set(mots(texte).filter { $0.first?.isNumber == true }.map { String(Int($0) ?? 0) })
    }

    /// Jours et mois cités.
    static func dates(_ texte: String) -> Set<String> { Set(mots(texte)).intersection(calendrier) }

    private static let calendrier = Set("""
        lundi mardi mercredi jeudi vendredi samedi dimanche janvier fevrier mars avril mai juin juillet aout septembre \
        octobre novembre decembre
        """.split(separator: " ").map(String.init))

    private static let petits = Set("""
        a afin ai ainsi alors apres as au aucun aucune aussi autre autres aux avait avant avec avoir bien bon c ca car ce ceci \
        cela celle celui ces cet cette ceux chaque chez comme comment d dans de dela des deja depuis derriere dit dire donc dont \
        du elle elles en encore entre est et etaient etait ete etre eux faire fais fait faut fera il ils j je jusqu l la le les leur \
        leurs lors lui m ma mais me meme merci mes moi moins mon n ne ni non nos notre nous oh ok on ont or ou oui par parce pas \
        pendant peu peut peux plus pour pourra pourrait pourront qu quand que quel quelle quelles quels qui quoi s sa sans sera \
        seront ses si soit son sont sous sur t ta tant te tes toi ton toujours tous tout toute toutes tres trop tu un une va vais \
        vers voila vont vos votre vous voir vu y chose choses fois euros euro mettre mise merci bonjour accord vraiment juste peu \
        veut veux voudrait bientot quelqu sait savoir decide decision valide valider retenu prevoir prevu doit doivent devra
        """.split(separator: " ").map(String.init))

    /// Radicaux des mots qui portent le sens, nombres compris.
    static func cles(_ texte: String, sauf noms: Set<String> = []) -> Set<String> {
        Set(mots(texte).filter { !petits.contains($0) && !noms.contains($0) && ($0.count > 1 || $0.first!.isNumber) }
            .map { $0.first!.isNumber ? $0 : String($0.trimmingSuffix { "sx".contains($0) }.prefix(6)) })
    }

    /// Mots qui disent de quoi parle une ligne : sans verbe passe-partout, sans nombre, sans date ni durée.
    static func sujet(_ texte: String, sauf noms: Set<String> = []) -> Set<String> {
        let sansDate = mots(texte).filter { !calendrier.contains($0) && !$0.first!.isNumber }.joined(separator: " ")
        return Set(cles(sansDate, sauf: noms).map { String($0.prefix(5)) }).subtracting(passePartout)
    }

    private static let passePartout = Set("""
        chois prend garde deman envoy organ prepa passe donne valid fixer utili effec reali assur confi conti lance termi finir part parti tout monde \
        noel fixe group equip decid accep propo souha perso membr repon mois semai jour matin soir annee ans heure premi derni proch debut fin milie duree delai date
        """.split(separator: " ").map(String.init))

    /// Les premiers mots, sans en couper un.
    static func debut(_ texte: String, _ limite: Int) -> String {
        guard texte.count > limite else { return texte }
        let coupe = texte.prefix(limite)
        return (coupe.lastIndex(of: " ").map { String(coupe[..<$0]) } ?? String(coupe)) + "…"
    }

    /// Lettres et signes que la grammaire laisse écrire au modèle.
    static func estLatin(_ s: Unicode.Scalar) -> Bool {
        (0x20...0x7E).contains(s.value) || (0xA0...0xFF).contains(s.value) || "Œœ’…€".unicodeScalars.contains(s)
    }

    /// Un nom que le modèle peut recopier sans casser sa réponse : « Karim (2) | Compta » devient « Karim 2 Compta », « Łukasz » « Lukasz ».
    /// Le compte rendu garde le vrai nom : le texte rendu ne contient que la marque de la voix.
    static func nomSimple(_ nom: String) -> String {
        nom.precomposedStringWithCanonicalMapping.map { c in
            c.unicodeScalars.allSatisfy(estLatin) ? String(c) : String(c).applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? ""
        }.joined().replacing(/[^\p{L}\p{N}'’.\-]+/, with: " ").trimmingCharacters(in: .whitespaces)
    }

    nonisolated(unsafe) private static let finDePhrase = /([.!?…]) +(?=[A-ZÀ-ÖØ-Þ«])/

    static func phrases(_ texte: String) -> [String] {
        texte.replacing(finDePhrase) { "\($0.output.1)\n" }
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

extension BidirectionalCollection where SubSequence == Substring {
    /// Comme `contains`, avec un motif préparé une seule fois. Écrit dans une fonction, un motif est sinon relu à chaque appel :
    /// neuf dixièmes du temps de calcul y passaient.
    func contient<Sortie>(_ motif: @autoclosure () -> Regex<Sortie>, fichier: String = #fileID, ligne: Int = #line, colonne: Int = #column) -> Bool {
        contains(MotifPret.connus.lire(MotifPret.Place(fichier: fichier, ligne: ligne, colonne: colonne)) { MotifPret(motif: Regex(motif())) }.motif)
    }
}

/// Un motif ne change plus une fois préparé : il peut servir partout.
private struct MotifPret: @unchecked Sendable {
    /// Endroit du code où le motif est écrit.
    struct Place: Hashable { let fichier: String, ligne: Int, colonne: Int }

    static let connus = Memoire<Place, MotifPret>()
    let motif: Regex<AnyRegexOutput>
}

/// Garde ce qui a déjà été calculé. Chaque ligne est comparée à toutes les autres : sans cela, une longue réunion
/// demandait onze minutes de calcul, le modèle à l'arrêt.
/// En mémoire seulement : le moteur se ferme après chaque demande, et rien n'en reste.
final class Memoire<Cle: Hashable & Sendable, Valeur: Sendable>: Sendable {
    private let connus = Mutex<[Cle: Valeur]>([:])

    func lire(_ cle: Cle, _ calculer: () -> Valeur) -> Valeur {
        if let valeur = connus.withLock({ $0[cle] }) { return valeur }
        let valeur = calculer()
        connus.withLock { $0[cle] = valeur }
        return valeur
    }
}

private extension String {
    func trimmingSuffix(while condition: (Character) -> Bool) -> Substring {
        var s = self[...]
        while let c = s.last, condition(c) { s.removeLast() }
        return s
    }
}
