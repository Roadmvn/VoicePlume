/// Ce que le modèle a trouvé dans un morceau de réunion. Gardé sur le disque pour reprendre après une coupure.
struct Releve: Codable, Sendable {
    enum Genre: String, Codable { case decision, tache, question }

    struct Element: Codable {
        var genre: Genre
        var texte: String
        /// Numéros des prises qui le prouvent. La première est celle où la ligne est dite, les autres la complètent.
        var preuves: [Int]
        var qui: String?
        var quand: String?
        /// Réplique telle quelle, repérée par le code et non par le modèle.
        var brut = false
        /// Le groupe renonce à quelque chose. Retire le choix qu'elle annule, mais n'est pas montrée : le résumé détaillé le dit.
        var renoncement = false
        /// Les indices se contredisent : à faire relire par la personne.
        var doute = false
        /// Ce qui prouve la personne. Départage deux lignes qui parlent du même travail.
        var appui = Appui.aucun
    }

    struct Partie: Codable {
        let debut: Int
        let fin: Int
        let titre: String
        var texte: String
    }

    /// Un trou se voit : le lecteur sait qu'il doit relire ce passage.
    static let nonResume = "Ce passage n'a pas pu être résumé. Il est à relire dans la transcription."

    var parties: [Partie] = []
    var elements: [Element] = []

    static func illisible(_ numeros: ClosedRange<Int>) -> Releve {
        Releve(parties: [Partie(debut: numeros.lowerBound, fin: numeros.upperBound, titre: "Passage non résumé", texte: nonResume)])
    }

    mutating func ajouter(_ autre: Releve) {
        parties += autre.parties
        elements += autre.elements
    }
}

extension Releve {
    /// Lit une réponse au parcours. La grammaire garantit la forme, pas les numéros.
    init(reponse: String, _ numeros: ClosedRange<Int>) {
        // Un échange à cheval sur deux morceaux a parfois sa preuve juste à côté. Les doublons sont réunis ensuite.
        let visibles = max(1, numeros.lowerBound - 6)...(numeros.upperBound + 4)
        var entete: (debut: Int, fin: Int, titre: String)?
        var redit = false
        for ligne in Controle.sansNumeros(reponse).split(separator: "\n") {
            let champs = ligne.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard champs.count > 1, let mot = champs[0].split(separator: " ").first, mot == "SUJET" || !redit else { continue }
            let chiffres = champs[0].matches(of: /\d+/).compactMap { Int($0.output) }
            switch mot {
            case "SUJET" where chiffres.count == 2:
                let debut = max(chiffres[0], numeros.lowerBound)
                // Un sujet qui repart en arrière redit ce qui a déjà été traité : il est sauté avec ses lignes.
                redit = parties.last.map { debut < $0.debut || chiffres[1] < debut || (debut == $0.debut && chiffres[1] <= $0.fin) } ?? false
                guard !redit else { continue }
                // Un sujet qui commence après le morceau est résumé avec le suivant, mais ses lignes sont bonnes à prendre.
                entete = debut > numeros.upperBound ? nil : (debut, min(max(chiffres[1], debut), numeros.upperBound), Controle.lisible(champs[1]) ? Texte.debut(champs[1], 79) : "Sujet sans titre")
            case "RESUME":
                guard let e = entete else { continue }
                parties.append(Partie(debut: e.debut, fin: e.fin, titre: e.titre, texte: champs[1]))
            case "DECISION", "TACHE":
                guard let n = chiffres.first, visibles.contains(n), !Texte.plat(champs[1]).hasPrefix("aucun") else { continue }
                elements.append(Element(
                    genre: mot == "TACHE" ? .tache : .decision, texte: champs[1], preuves: [n], qui: champs.count > 2 ? dit(champs[2]) : nil,
                    quand: champs.count > 3 ? dit(champs[3]) : nil))
            default: continue
            }
        }
    }
}

/// `nil` si le modèle a écrit « non précisé ».
func dit(_ champ: String) -> String? {
    let c = champ.trimmingCharacters(in: .whitespaces)
    return c.isEmpty || Texte.plat(c).hasPrefix("non precise") ? nil : c
}
