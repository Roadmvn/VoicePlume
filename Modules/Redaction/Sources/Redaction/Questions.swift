import Foundation
import Noyau

extension RedacteurLocal {
    /// Répond à partir des passages donnés, avec un passage retrouvé dans la réunion et une réponse relue une seconde fois.
    /// Au moindre doute, « pas trouvé » : une réponse fausse coûte plus cher qu'une recherche à la main.
    /// Une question posée dans la réunion et restée sans réponse le dit, avec son passage.
    public func repondre(_ question: Question, avec modele: any ModeleDeLangue) throws -> Reponse {
        guard !question.passages.isEmpty else { return .pasTrouve }
        if let trouvee = try chercher(question, modele) { return trouvee }
        guard let aveu = resteeOuverte(question) else { return .pasTrouve }
        return .trouvee(texte: "La question a été posée dans la réunion, mais personne n'avait la réponse à ce moment-là.", preuves: [aveu])
    }

    /// « Et la garantie, elle dure combien de temps ? - Aucune idée. » : le passage où personne ne sait.
    private func resteeOuverte(_ question: Question) -> Passage? {
        let voulus = Texte.sujet(question.texte.replacing(/[Cc]ombien|[Pp]ourquoi/, with: ""))
        let passages = question.passages
        return passages.indices.first { i in
            guard Controle.aveu(passages[i].texte) != nil else { return false }
            let echange = passages[max(0, i - 3)...i].filter { $0.reunion == passages[i].reunion }
            guard echange.contains(where: { Texte.phrases($0.texte).contains(where: Controle.poseUneQuestion) }) else { return false }
            let dits = Texte.sujet(echange.map(\.texte).joined(separator: " "))
            // « Combien coûte la garantie ? » n'est pas « elle dure combien de temps ? », malgré les mots en commun.
            return !voulus.isEmpty && 4 * voulus.intersection(dits).count >= 3 * voulus.count
        }.map { passages[$0] }
    }

    /// Le modèle se trompe parfois d'une ligne, ou résume le passage au lieu de le recopier. Sa ligne passe d'abord : celle d'où
    /// vient le passage ne la remplace que si elle contient mieux la réponse.
    private func preuve(de reponse: String, passage: String, ligne n: Int, _ textes: [String]) -> Int? {
        func communs(_ rang: Int, _ texte: String) -> Int { Texte.cles(textes[rang - 1]).intersection(Texte.cles(texte)).count }
        let proches = [n, n - 1, n + 1, n - 2, n + 2].filter { (1...textes.count).contains($0) }
        let copiee = proches.first { Controle.estMotPourMot(passage, dans: textes[$0 - 1]) }
        let ressemblante = (1...textes.count).max { communs($0, passage) < communs($1, passage) }.flatMap { communs($0, passage) > 0 ? $0 : nil }
        let candidates = [proches.first { $0 == n }, copiee ?? ressemblante].compactMap { $0 }
        return candidates.max { communs($0, reponse) < communs($1, reponse) }
    }

    /// Quarante répliques de plusieurs minutes ne tiennent pas dans le modèle. Au-delà de `place` octets, soit la moitié du contexte,
    /// chacune est ramenée à la partie qui ressemble le plus à la question.
    private func raccourcir(_ question: Question, a place: Int) -> [String] {
        let textes = question.passages.map(\.texte)
        guard textes.reduce(0, { $0 + $1.utf8.count }) > place else { return textes }
        let (voulus, part) = (Texte.cles(question.texte), place / textes.count)
        return textes.map { texte in
            guard texte.utf8.count > part else { return texte }
            let parties = Lecture.couper(texte)
            func communs(_ i: Int) -> Int { Texte.cles(parties[i]).intersection(voulus).count }
            guard let i = parties.indices.max(by: { (communs($0), $1) < (communs($1), $0) }) else { return "" }
            let nom = i == 0 ? "" : texte.firstRange(of: " : ").map { String(texte[..<$0.upperBound]) } ?? ""
            return Texte.debut(nom + parties[i], part)
        }
    }

    private func chercher(_ question: Question, _ modele: any ModeleDeLangue) throws -> Reponse? {
        let plusieurs = Set(question.passages.map(\.reunion)).count > 1
        let textes = raccourcir(question, a: modele.contexte * 3 / 2)
        let lignes = question.passages.enumerated().map { rang, p in
            "\(rang + 1) " + (plusieurs ? "[\(p.titre), \(Horaire.jour(p.date))] " : "") + textes[rang]
        }
        /// Une réponse coupée ne vaut rien : ni la phrase, ni l'avis ne sont finis.
        func demander(_ d: DemandeAuModele) throws -> String {
            let ecrit = try modele.ecrire([d], { _ in }, finie: { _, _ in })[0]
            return ecrit.complet ? ecrit.texte : ""
        }

        let socle = lignes.joined(separator: "\n") + "\n\n"
        let reponse = try demander(DemandeAuModele(
            consigne: Consignes.question, socle: socle, entree: "Demande REPONSE. Question : \(question.texte)",
            grammaire: Consignes.grammaireDeQuestion, maximum: 260))
        let champs = reponse.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard champs.count == 3, let n = champs[0].firstMatch(of: /\d+/).flatMap({ Int($0.output) }) else { return nil }
        guard Texte.nombres(champs[2]).isSubset(of: Texte.nombres(lignes.joined(separator: " ") + question.texte)),
            // « Combien ? » attend une quantité : « le même prix » est celui d'autre chose.
            Controle.motInterrogatif(question.texte) != "combien" || champs[2].contient(/\d|\b([Uu]ne?|[Aa]ucune?)\b/) || !Texte.nombres(champs[2]).isEmpty,
            // « On ne sait pas » n'est pas une réponse : la question est restée ouverte.
            Controle.lisible(champs[2]), Controle.aveu(champs[1]) == nil, Controle.aveu(champs[2]) == nil,
            let trouve = preuve(de: champs[2], passage: champs[1], ligne: n, question.passages.map(\.texte))
        else { return nil }

        let extrait = lignes[max(0, trouve - 3)..<min(lignes.count, trouve + 2)].joined(separator: "\n")
        let avis = try demander(DemandeAuModele(
            consigne: Consignes.question, socle: socle,
            entree: "Demande RELECTURE.\n\(extrait)\nQuestion : \(question.texte)\nRéponse proposée, d'après la ligne \(trouve) : \(champs[2])",
            grammaire: Consignes.grammaireDeRelecture, maximum: 80))
        guard avis.hasSuffix("juste") else { return nil }
        // « Non, c'est Karim » répond de travers à « qui rappelle les clients ? ».
        let fermee = Texte.plat(question.texte).contient(/^(est-ce|(\S+ ){0,6}\S+-t?-?(il|elle|ils|elles|on|ce)\b)/)
        let texte = fermee ? champs[2] : champs[2].replacing(/^(Non|Oui), */, with: "")
        return .trouvee(texte: texte.prefix(1).uppercased() + texte.dropFirst(), preuves: [question.passages[trouve - 1]])
    }
}
