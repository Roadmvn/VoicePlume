import Foundation
import Noyau

/// Ce qui prouve qu'une personne prend un travail, du plus sûr au plus faible.
enum Appui: Int, Codable {
    /// Personne ne le prend et rien ne dit qu'il reste à faire : simple annonce, travail d'un tiers, possibilité.
    case aucun
    /// « Il faut que quelqu'un le fasse. »
    case besoin
    /// Demandé à une personne présente, qui ne refuse pas.
    case demande
    /// La personne le dit elle-même.
    case engagement
}

/// Recherche des mots qui prouvent une ligne. Le modèle propose, la réplique décide.
extension Lecture {
    /// Le texte seul, sans les noms : « Léa » et « Omar » ne sont pas des mots de la réunion.
    func paroles(_ numeros: ClosedRange<Int>) -> String {
        prises[(max(numeros.lowerBound, 1) - 1)..<min(numeros.upperBound, prises.count)].map(\.texte).joined(separator: "\n")
    }

    /// Réplique où se trouvent ces mots, la plus proche de la preuve. Un mot sur cinq peut manquer : le modèle en saute parfois.
    func retrouver(_ mots: String, pres n: Int) -> Int? {
        let voulus = Texte.mots(mots)
        guard !voulus.isEmpty else { return nil }
        let voisines = prises[max(0, n - 7)..<min(prises.count, n + 8)].sorted { abs($0.numero - n) < abs($1.numero - n) }
        if let exacte = voisines.first(where: { Controle.estMotPourMot(mots, dans: $0.texte) }) { return exacte.numero }
        guard voulus.count > 4 else { return nil }
        return voisines.first { p in
            let dits = Set(Texte.mots(p.texte))
            return 5 * voulus.filter(dits.contains).count >= 4 * voulus.count
        }?.numero
    }

    /// Répliques à regarder autour d'une preuve, de la plus sûre à la moins sûre.
    func voisines(_ m: Int?, _ n: Int) -> [Int] {
        [m, n, n + 1, m.map { $0 + 1 }, n - 1].compactMap { $0 }.reduce(into: []) { if prises.indices.contains($1 - 1), !$0.contains($1) { $0.append($1) } }
    }

    // MARK: Personnes

    /// Qui fait la tâche, et ce qui le prouve. Chaque indice vaut une voix, un engagement dit à la première personne en vaut deux.
    /// Seul, le modèle confond parfois celui qui fait et celui qui reçoit.
    func preneur(verifie: String?, propose: String?, constat: String, sujet: Set<String> = [], citee m: Int?, preuve n: Int) -> (qui: String?, appui: Appui) {
        let lieux = voisines(m, n)
        let ici = lieux.filter { $0 == m || $0 == n }
        let mots = Texte.mots(constat).joined(separator: " ") + " "
        // Le nom entier : « Personne 1 » et « Personne 2 » commencent pareil. Le plus long : « Julien Martin » n'est pas « Julien ».
        let premier = noms.compactMap { nom in mots.range(of: Texte.mots(nom).joined(separator: " ") + " ").map { (nom, $0.lowerBound) } }.min { ($0.1, $1.0.count) < ($1.1, $0.0.count) }?.0
        let parle = ici.filter { Controle.sEngage(prises[$0 - 1].texte) }.map { prises[$0 - 1].nom }
        var voix: [String: Int] = [:]
        for nom in [verifie, propose, premier].compactMap({ $0 }) + Set(parle) { voix[nom, default: 0] += 1 }
        // « Et le gardien, il faut lui dire. - Je lui en parlerai. » : celui qui répond prend le travail.
        for k in ici where k < prises.count && prises[k].nom != prises[k - 1].nom && (Controle.besoin(prises[k - 1].texte) || Controle.demande(prises[k - 1].texte)) {
            if Controle.leFera(prises[k].texte) { voix[prises[k].nom, default: 0] += 2 }
        }
        let notes = voix.compactMap { nom, compte -> (nom: String, note: Int, appui: Appui)? in
            // Juste avant, on parlait peut-être d'autre chose : « je vous préviens, je coupe » n'engage pas sur la suite.
            let siens = lieux.filter { $0 >= n || $0 == m || sujet.isEmpty || !Texte.sujet(prises[$0 - 1].texte, sauf: motsDesNoms).isDisjoint(with: sujet) }
            let appui = noms.contains(nom) ? appui(de: nom, siens) : appuiDUnAbsent(nom, siens)
            return appui == .aucun ? nil : (nom, compte + (appui == .engagement ? 2 : 0), appui)
        }
        let reste = ici.contains { Controle.besoin(prises[$0 - 1].texte) && !Controle.faitParUnTiers(prises[$0 - 1].texte) }
        guard let meilleur = notes.max(by: { ($0.note, $1.nom) < ($1.note, $0.nom) }),
            // Mieux vaut « non précisé » qu'un nom inventé : contre l'avis de la vérification, il faut tous les autres indices.
            verifie != nil || meilleur.note > 3 || !reste && meilleur.appui == .engagement
        else { return (nil, reste ? .besoin : .aucun) }
        return (meilleur.nom, meilleur.appui)
    }

    private func appui(de nom: String, _ lieux: [Int]) -> Appui {
        var meilleur = Appui.aucun
        for k in lieux {
            let prise = prises[k - 1]
            if prise.nom == nom {
                if Controle.sEngage(prise.texte) { return .engagement }
                // « Oui, pas de souci » après « tu peux l'écrire ? »
                if Controle.accepte(prise.texte), (max(1, k - 4)..<k).contains(where: { prises[$0 - 1].nom != nom && sAdresse(prises[$0 - 1], a: nom) }) { return .engagement }
            } else if sAdresse(prise, a: nom), !refuse(nom, apres: k) {
                meilleur = .demande
            }
        }
        return meilleur
    }

    /// La réplique demande quelque chose à cette personne : elle est nommée, ou c'est elle qui répond juste après.
    private func sAdresse(_ prise: Prise, a nom: String) -> Bool {
        // Sans nom, la voix du Mac s'appelle « Moi » : un mot que tout le monde dit.
        let nommee = nom != "Moi" && Controle.interpelle(nom, prise.texte)
        guard nommee || Controle.demande(prise.texte) else { return false }
        if nommee { return true }
        let suivante = prises[prise.numero...].first { $0.nom != prise.nom }
        return suivante?.nom == nom
    }

    private func refuse(_ nom: String, apres k: Int) -> Bool {
        prises[k..<min(k + 3, prises.count)].contains { $0.nom == nom && Controle.refuse($0.texte) }
    }

    /// Un collègue absent peut recevoir un travail (« il faut que Marc l'envoie »). Un artisan qui « passe jeudi » n'est pas une tâche.
    private func appuiDUnAbsent(_ nom: String, _ lieux: [Int]) -> Appui {
        guard !Self.collectif.contains(Texte.plat(nom)) else { return .aucun }
        let n = Texte.plat(nom)
        return lieux.contains { k in
            let p = Texte.plat(prises[k - 1].texte)
            return p.contains("que \(n) ") || p.contains("\(n) doit") || p.contains("a \(n) de ")
        } ? .demande : .aucun
    }

    /// Ce que le modèle écrit quand tout le monde est concerné.
    static let collectif: Set<String> = ["chacun", "tous", "toutes", "tout le monde", "equipe", "groupe", "nous", "quelqu'un", "personne"]

    /// Une personne de la réunion devient sa voix. Une autre n'est gardée que si elle a été nommée près des preuves.
    func responsable(_ nom: String?, pres preuves: [Int]) -> Responsable {
        guard let nom, !Self.collectif.contains(Texte.plat(nom)) else { return .nonPrecise }
        if let voix = voixParNom[nom] { return .voix(voix) }
        return Controle.lisible(nom) && Set(Texte.mots(nom)).isSubset(of: Texte.mots(autour(preuves, 5))) ? .nom(nom) : .nonPrecise
    }

    /// Cette personne promet elle-même ce travail, ici ou juste après. Un simple « oui, ça me va » ne le promet pas,
    /// « on tire un câble, j'appelle l'électricien » promet l'appel et pas le câble.
    func promet(_ nom: String?, _ action: String, _ m: Int?, _ n: Int) -> Bool {
        voisines(m, n).contains { k in
            prises[k - 1].nom == nom && Texte.phrases(prises[k - 1].texte).contains { Controle.leFera($0) || Controle.sEngage($0) && contient(action, $0) }
        }
    }

    /// Le groupe a tranché ici : une formule d'accord, ou une proposition acceptée par quelqu'un d'autre juste après.
    /// Une formule dite à côté ne compte que si elle parle de la même chose, ou de rien d'autre (« Vendu, on fait comme ça »).
    /// « Allez, treize et vingt-deux », deux répliques plus loin, tranche aussi : les mêmes chiffres.
    func estTranche(_ m: Int?, _ n: Int, _ sujet: Set<String>, _ chiffres: Set<String>) -> Bool {
        let ici = [m, n].compactMap { $0 }
        if !chiffres.isEmpty, prises[(n - 1)..<min(n + 3, prises.count)].contains(where: { p in
            Texte.phrases(p.texte).contains { Controle.trancheSansVerbe($0) && chiffres.isSubset(of: Texte.nombres($0)) }
        }) { return true }
        if ici.contains(where: { Controle.tranche(prises[$0 - 1].texte) || Controle.trancheSansVerbe(prises[$0 - 1].texte) }) { return true }
        if ici.contains(where: { k in prises[k..<min(k + 2, prises.count)].contains { $0.nom != prises[k - 1].nom && Controle.accepte($0.texte) } }) { return true }
        return voisines(m, n).contains { k in
            Controle.phrasesTranchees(prises[k - 1].texte).contains { phrase in
                let mots = Texte.sujet(phrase, sauf: motsDesNoms)
                return mots.isEmpty || !mots.isDisjoint(with: sujet)
            }
        }
    }

    /// Vrai si le travail était déjà fait au moment où l'on en parle.
    func estDejaFait(_ m: Int?, _ n: Int) -> Bool {
        let k = m ?? n
        let texte = prises[k - 1].texte
        if Controle.raconteLePasse(texte) { return true }
        if Controle.ditCEstFait(texte), !Controle.engage(texte) { return true }
        // « Tu peux la réparer ? - C'est fait. » La réplique d'après ne compte que si elle répond à celle-ci.
        guard k < prises.count, texte.contains("?") else { return false }
        return Controle.ditCEstFait(prises[k].texte) && !Controle.engage(prises[k].texte)
    }

    /// Mots de sujet d'une ligne et de la réplique qui la prouve : le récapitulatif reprend tantôt l'une, tantôt l'autre.
    func sujetComplet(_ e: Releve.Element) -> Set<String> {
        Texte.sujet(e.texte + " " + (Texte.phrases(prises[e.preuves[0] - 1].texte).max { commun($0, e) < commun($1, e) } ?? ""), sauf: motsDesNoms)
    }

    private func commun(_ phrase: String, _ e: Releve.Element) -> Int { Texte.cles(phrase).intersection(Texte.cles(e.texte)).count }

    // MARK: Délai

    /// Le délai de cette tâche, avec les mots exacts, et la réplique où il est dit.
    /// Il doit être dit dans la réplique de la tâche, ou dans une réplique voisine qui ne parle que de cela.
    func delai(_ quand: String?, action: String, citee m: Int?, preuve n: Int) -> (texte: String, numero: Int)? {
        guard let quand else { return nil }
        let sujet = Texte.sujet(action, sauf: motsDesNoms)
        let proches = voisines(m, n)
        let suite = (1...4).flatMap { [n + $0, n - $0] }.filter { prises.indices.contains($0 - 1) && !proches.contains($0) }
        for k in proches + suite {
            let texte = prises[k - 1].texte
            guard let dit = Controle.delaiDit(quand, dans: texte) else { continue }
            if Controle.faitPartieDuTravail(dit, action: action, replique: texte) { return nil }
            if Controle.estLeDelaiDUnAutre(dit, dans: texte) { continue }
            let phrases = Texte.phrases(texte)
            let phrase = phrases.first { Controle.estMotPourMot(dit, dans: $0) } ?? texte
            let parleDuTravail = !sujet.isDisjoint(with: Texte.sujet(phrase, sauf: motsDesNoms)) || Controle.engage(phrase)
            // « Avant vendredi », « mi-janvier, que ça parte vite » : une réponse courte à « pour quand ? ».
            let court = Texte.mots(phrase).count <= 12 && !Controle.raconteLePasse(phrase)
            if k == m || k == n ? parleDuTravail || court || phrases.count == 1 : court || abs(k - n) < 3 && Controle.besoin(phrase) { return (dit, k) }
        }
        return nil
    }
}
