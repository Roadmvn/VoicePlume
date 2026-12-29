import Foundation
import Noyau

/// Une réplique telle que le modèle la lit : un numéro, un nom, un texte court.
struct Prise: Sendable {
    let numero: Int
    let nom: String
    let texte: String
    /// Début de la réplique, la preuve montrée à l'écran.
    let instant: Double

    var ligne: String { "\(numero) \(nom) : \(texte)" }
}

/// La réunion découpée en prises, et de quoi retrouver un sujet plus loin.
struct Lecture: Sendable {
    /// Au-delà, une réplique est coupée en fin de phrase : la preuve doit tenir dans quelques lignes.
    private static let motsParPrise = 90

    let prises: [Prise]
    /// Noms affichés, dans l'ordre des voix.
    let noms: [String]
    let motsDesNoms: Set<String>
    let voixParNom: [String: Int]
    private let clesParPrise: [Set<String>]
    private let presence: [String: Int]
    /// Mots de sujet de chaque prise, et dans combien de prises chacun revient.
    private let sujetsParPrise: [Set<String>]
    private let presenceDuSujet: [String: Int]

    init(_ repliques: [Replique], noms etiquettes: [Int: String]) {
        let e = Etiquettes(etiquettes)
        let voix = Set(repliques.map(\.voix)).sorted()
        noms = e.participants(voix)
        voixParNom = Dictionary(voix.map { (e.nom($0), $0) }, uniquingKeysWith: { premiere, _ in premiere })
        motsDesNoms = Set(noms.flatMap(Texte.mots))
        var liste: [Prise] = []
        for r in repliques {
            for morceau in Self.couper(r.texte) {
                liste.append(Prise(numero: liste.count + 1, nom: e.nom(r.voix), texte: morceau, instant: r.debut))
            }
        }
        prises = liste
        let exclus = motsDesNoms
        clesParPrise = liste.map { Texte.cles($0.texte, sauf: exclus) }
        sujetsParPrise = liste.map { Texte.sujet($0.texte, sauf: exclus) }
        func compter(_ mots: [Set<String>]) -> [String: Int] { mots.reduce(into: [:]) { compte, m in for c in m { compte[c, default: 0] += 1 } } }
        presence = compter(clesParPrise)
        presenceDuSujet = compter(sujetsParPrise)
    }

    static func couper(_ texte: String) -> [String] {
        var morceaux: [[Substring]] = [[]]
        for phrase in Texte.phrases(texte) {
            var mots = phrase.split(separator: " ")[...]
            if !morceaux[morceaux.count - 1].isEmpty, morceaux[morceaux.count - 1].count + mots.count > motsParPrise { morceaux.append([]) }
            // Une transcription sans ponctuation n'a qu'une seule phrase : elle est coupée au nombre de mots.
            while morceaux[morceaux.count - 1].count + mots.count > motsParPrise {
                morceaux[morceaux.count - 1] += mots.prefix(motsParPrise)
                mots = mots.dropFirst(motsParPrise)
                morceaux.append([])
            }
            morceaux[morceaux.count - 1] += mots
        }
        return morceaux.filter { !$0.isEmpty }.map { $0.joined(separator: " ") }
    }

    /// Numéros gardés entre 1 et le nombre de prises.
    func texte(_ numeros: ClosedRange<Int>) -> String {
        prises[(max(numeros.lowerBound, 1) - 1)..<min(numeros.upperBound, prises.count)].map(\.ligne).joined(separator: "\n")
    }

    /// Passages qui reparlent plus loin de la même chose, chacun avec la réponse qui suit.
    func suites(de texte: String, apres numero: Int, limite: Int) -> [ClosedRange<Int>] {
        let cles = Texte.cles(texte, sauf: motsDesNoms)
        guard numero < prises.count else { return [] }
        let notes = ((numero + 1)...prises.count).compactMap { n -> (n: Int, note: Double)? in
            let communs = clesParPrise[n - 1].intersection(cles)
            let note = communs.reduce(0) { $0 + log(Double(prises.count + 1) / Double(presence[$1] ?? 1)) }
            return communs.count > 1 || (communs.count == 1 && note > log(Double(prises.count + 1) / 4)) ? (n, note) : nil
        }
        var passages: [ClosedRange<Int>] = []
        for (n, _) in notes.sorted(by: { ($1.note, $0.n) < ($0.note, $1.n) }).prefix(limite).sorted(by: { $0.n < $1.n }) {
            let fin = min(n + 2, prises.count)
            if let dernier = passages.last, dernier.upperBound >= n - 1 {
                passages[passages.count - 1] = dernier.lowerBound...fin
            } else {
                passages.append(n...fin)
            }
        }
        return passages
    }

    /// Ce qui a été dit, sans les numéros de réplique : ils passeraient pour des nombres de la réunion.
    func dit(_ numeros: ClosedRange<Int>) -> String {
        prises[(max(numeros.lowerBound, 1) - 1)..<min(numeros.upperBound, prises.count)].map { "\($0.nom) : \($0.texte)" }.joined(separator: "\n")
    }

    /// Répliques voisines des preuves, là où une ligne doit se retrouver.
    func autour(_ preuves: [Int], _ marge: Int = 7) -> String {
        preuves.map { dit(($0 - marge)...($0 + marge)) }.joined(separator: "\n")
    }

    // MARK: Récapitulatif

    /// Vrai si la réplique redit cette ligne : un mot de sujet rare dans la réunion, ou deux mots.
    func redit(_ numero: Int, _ sujet: Set<String>) -> Bool {
        let communs = sujetsParPrise[numero - 1].intersection(sujet)
        let rare = max(4, prises.count / 20)
        return communs.count > 1 || communs.contains { presenceDuSujet[$0]! <= rare }
    }

    /// Passages où quelqu'un redit ce qui a été décidé, réponses et corrections comprises.
    /// Un récapitulatif dure tant que ses répliques reviennent sur des lignes déjà trouvées.
    func recapitulatifs(_ lignes: [Releve.Element]) -> [ClosedRange<Int>] {
        let sujets = lignes.filter { $0.genre != .question }.map { (n: $0.preuves[0], mots: Texte.sujet($0.texte, sauf: motsDesNoms)) }
        func redites(_ k: Int) -> Set<Int> { Set(sujets.indices.filter { sujets[$0].n < k - 3 && redit(k, sujets[$0].mots) }) }
        var passages: [ClosedRange<Int>] = []
        var k = 1
        while k <= prises.count {
            guard Controle.annonceUnRappel(prises[k - 1].texte) else { k += 1; continue }
            var vues = redites(k)
            var fin = k
            var j = k + 1
            while j <= prises.count, j - fin <= 5, !Controle.changeDeSujet(prises[j - 1].texte) {
                let suite = redites(j)
                if !suite.isEmpty { fin = j }
                vues.formUnion(suite)
                j += 1
            }
            // Plus long, ce n'est pas un récapitulatif : « pour résumer » n'ouvrait qu'une phrase, et la réunion a continué.
            if vues.count > 1, fin - k < 30 {
                // La dernière réplique a sa réponse juste après.
                passages.append(k...min(fin + 1, prises.count))
                k = fin + 1
            }
            k += 1
        }
        return passages
    }

    // MARK: Ce que le parcours a pu oublier

    /// Répliques où quelqu'un s'engage, tranche ou laisse un travail à prendre, loin de toute ligne déjà trouvée.
    func oublis(_ trouves: [Releve.Element], dans morceau: ClosedRange<Int>, sauf rappels: [ClosedRange<Int>]) -> [Releve.Element] {
        /// Une ligne voisine ne compte que si elle parle de la même chose, avec au moins un chiffre commun s'il y en a.
        func couvert(_ n: Int, _ texte: String, _ genre: Releve.Genre) -> Bool {
            let sujet = Texte.sujet(texte, sauf: motsDesNoms)
            let nombres = Texte.nombres(texte)
            // Autant de lignes que de promesses ou de choix dans la réplique : elle a tout donné.
            let siennes = trouves.filter { $0.genre == genre && $0.preuves[0] == n && (genre == .decision || $0.qui == prises[n - 1].nom) }
            if !siennes.isEmpty, siennes.count >= (genre == .decision ? Controle.phrasesTranchees(texte).count : Controle.engagements(texte)) { return true }
            return trouves.contains { e in
                let ecart = e.preuves.map { abs($0 - n) }.min()!
                // À une réplique de distance, une tâche ne couvre que le travail de la même personne.
                if genre == .decision, e.genre == .tache {
                    let choix = Texte.sujet(Controle.phrasesTranchees(texte).first ?? texte, sauf: motsDesNoms)
                    return ecart <= 2 && 10 * choix.intersection(Texte.sujet(e.texte, sauf: motsDesNoms)).count >= 7 * choix.count
                }
                guard e.genre != .question, ecart <= 2, ecart == 0 || genre == .decision || e.qui == nil || e.qui == prises[n - 1].nom else { return false }
                return (sujet.isEmpty || !sujet.isDisjoint(with: Texte.sujet(e.texte, sauf: motsDesNoms)))
                    && (nombres.isEmpty || !nombres.isDisjoint(with: Texte.nombres(e.texte + " " + (e.quand ?? ""))))
            }
        }
        var oublis: [Releve.Element] = []
        for prise in prises[(morceau.lowerBound - 1)..<morceau.upperBound] where !rappels.contains(where: { $0.contains(prise.numero) }) {
            let n = prise.numero
            // « Adopté. On fait une permanence. » : la suite de la réplique dit ce qui est adopté.
            func depuis(_ marque: (String) -> Bool) -> String? {
                // « Le 1er décembre, tout le monde est d'accord ? » : ce qui est accepté vient avant.
                let toutes = Texte.phrases(prise.texte)
                let phrases = toutes.contains(where: Controle.demandeAccord) ? toutes[...] : toutes.drop { !marque($0) }
                return phrases.isEmpty ? nil : Texte.debut(phrases.joined(separator: " "), 200)
            }
            // Une tâche voisine ne couvre un choix que si elle dit la même chose : « on tire un câble, j'appelle l'électricien » fait les deux.
            if let suite = depuis({ Controle.tranche($0) || Controle.fixeUneDate($0) }) {
                let choix = Texte.phrases(suite).prefix { Controle.tranche($0) || !Controle.phraseEngage($0) }.joined(separator: " ")
                if !couvert(n, choix, .decision) { oublis.append(.init(genre: .decision, texte: choix, preuves: [n], brut: true)) }
            }
            if let texte = depuis({ Controle.engage($0) || Controle.resteAPrendre($0) }), !couvert(n, texte, .tache) {
                oublis.append(.init(genre: .tache, texte: texte, preuves: [n], brut: true))
            } else {
                // Une ligne pour deux promesses n'en garde parfois qu'une, ou qu'un délai : l'autre est reprise à part.
                oublis += Controle.promesses(prise.texte).filter { promesse in
                    !trouves.contains { e in
                        e.genre == .tache && abs(e.preuves[0] - n) <= 2 && contient(e.texte, promesse)
                            && (e.quand.map { q in
                                !Controle.contientUnDelai(promesse) || Controle.delaiDit(q, dans: promesse) != nil || Controle.seulDelai(promesse).map { Controle.estMotPourMot($0, dans: q) } ?? false
                            } ?? true)
                    }
                }.map { .init(genre: .tache, texte: $0, preuves: [n], brut: true) }
            }
        }
        return oublis
    }

    /// L'action reprend cette promesse : la moitié de ses mots, ou un de ses verbes. « Je te l'envoie vendredi » n'a pas d'objet à elle.
    func contient(_ action: String, _ promesse: String) -> Bool {
        if Texte.plat(promesse).contient(/\bje (te |vous |me |nous )?(l'|les? |la )/) { return true }
        let mots = Texte.sujet(promesse, sauf: motsDesNoms)
        let verbes = Texte.mots(action).filter { $0.hasSuffix("er") || $0.hasSuffix("ir") || $0.hasSuffix("re") }
        return mots.isEmpty || 2 * mots.intersection(Texte.sujet(action, sauf: motsDesNoms)).count >= mots.count || verbes.contains { Controle.ditJe($0, promesse) }
    }

    /// Questions suivies d'un aveu d'ignorance qui porte bien sur elles.
    func sansReponse(dans morceau: ClosedRange<Int>) -> [(question: Int, texte: String, aveu: Int)] {
        prises[(morceau.lowerBound - 1)..<morceau.upperBound].compactMap { prise in
            guard let suite = Controle.aveu(prise.texte) else { return nil }
            let k = prise.numero
            // L'aveu répond à la dernière question posée avant lui, pas à une plus ancienne.
            let avant = Texte.phrases(prise.texte).prefix { Controle.aveu($0) == nil || $0.hasSuffix("?") }
            let posees = (max(1, k - 3)...k).reversed().lazy.compactMap { m -> (Int, String)? in
                (m == k ? Array(avant) : Texte.phrases(self.prises[m - 1].texte)).last(where: Controle.poseUneQuestion).map { (m, $0) }
            }
            let contenu = Texte.sujet(suite, sauf: motsDesNoms)
            // « Je ne sais pas si je serai rentré » : l'aveu dit lui-même sur quoi il porte.
            let precis = suite.contient(/^ ?(si|quand|combien|comment|ou|qui|a quel|quel|ce que)\b/)
            if let (m, question) = posees.first {
                let vise = contenu.isEmpty ? !precis : !contenu.isDisjoint(with: Texte.sujet(self.texte(m...max(m, k - 1)), sauf: motsDesNoms)) || !precis
                if vise { return (m, question, k) }
            }
            // « On ne sait toujours pas si l'agrément sera renouvelé » : la question est dans l'aveu. Pas « on ne sait pas qui le fera ».
            guard !contenu.isEmpty, precis, !suite.contient(/^ ?(qui|ce que)\b/), prise.texte.contient(/\b[Oo]n (ne )?sait\b/) else { return nil }
            return (k, prise.texte, k)
        }
    }
}
