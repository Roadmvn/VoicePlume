import Foundation
import Noyau

/// Une ligne dépassée, et celle qui l'a remplacée.
typealias Remplacement = (ancien: Releve.Element, nouveau: Releve.Element)

extension Etape {
    // MARK: Récapitulatif

    /// Vrai si une phrase de récapitulatif redit cette ligne. Un vrai changement annoncé à voix haute passe comme une ligne neuve.
    func redite(_ rappel: Releve.Element, _ ligne: Releve.Element) -> Bool {
        let n = rappel.preuves[0]
        if rappel.genre == .decision, Controle.annonceUnChangement(lecture.prises[n - 1].texte) { return false }
        let x = sujet(rappel)
        let communs = x.intersection(lecture.sujetComplet(ligne)).count
        return communs > 0 && (2 * communs >= x.count || rappel.qui == ligne.qui && memeDelai(rappel, ligne))
    }

    /// Deux délais qui peuvent être le même : « janvier » et « mi-janvier », ou un seul des deux dit.
    private func memeDelai(_ a: Releve.Element, _ b: Releve.Element) -> Bool {
        guard let p = a.quand.map({ Set(Texte.mots($0)) }), let q = b.quand.map({ Set(Texte.mots($0)) }) else { return true }
        return p.isSubset(of: q) || q.isSubset(of: p)
    }

    /// Le récapitulatif corrige une tâche seulement si quelqu'un le dit clairement.
    func rectifier(_ lignes: [Releve.Element], _ rappels: [ClosedRange<Int>]) throws -> [Releve.Element] {
        /// Répliques du récapitulatif qui parlent de la tâche, suivies de la réponse des autres.
        func passage(_ e: Releve.Element) -> (rappel: ClosedRange<Int>, numeros: [Int])? {
            guard e.genre == .tache, let rappel = rappels.last(where: { $0.lowerBound > e.preuves.max()! }) else { return nil }
            let dites = rappel.filter { lecture.redit($0, lecture.sujetComplet(e)) }
            let suites = Set(dites.flatMap { [$0, $0 + 1, $0 + 2] }).filter(rappel.contains).sorted()
            let texte = suites.map { lecture.prises[$0 - 1].texte }
            let dates = suites.reduce(into: Set<String>()) { $0.formUnion(Texte.dates(lecture.prises[$1 - 1].texte)) }
            let connues = Texte.dates(e.texte + " " + (e.quand ?? ""))
            return texte.contains(where: Controle.rectifie) || !connues.isEmpty && !dates.isEmpty && connues.isDisjoint(with: dates) ? (rappel, suites) : nil
        }
        let concernees = lignes.indices.compactMap { i in passage(lignes[i]).map { (i, $0) } }
        let avis = try demander(concernees.map { i, passage in
            DemandeAuModele(
                consigne: Consignes.correction, socle: lecture.texte(passage.rappel) + "\n\n", entree: Consignes.demandeDeCorrection(lignes[i]),
                grammaire: Consignes.grammaireDeCorrection(lecture.noms), maximum: 160)
        })
        var rectifiees = lignes
        for ((i, passage), ecrit) in zip(concernees, avis) where ecrit.complet {
            let a = Avis(ecrit.texte)
            guard a["ETAT"] == "corrigée" else { continue }
            var ligne = lignes[i]
            // La nouvelle personne doit le dire elle-même, le nouveau délai doit être dit mot pour mot.
            if let qui = a.qui, qui != ligne.qui, passage.numeros.contains(where: { lecture.prises[$0 - 1].nom == qui && Controle.sEngage(lecture.prises[$0 - 1].texte) }),
                !passage.numeros.contains(where: { lecture.prises[$0 - 1].nom == ligne.qui && Controle.sEngage(lecture.prises[$0 - 1].texte) })
            {
                ligne.qui = qui
            }
            // « La poste, je le ferai mardi » ne change pas la tâche citée juste avant.
            if let quand = a.quand, let n = passage.numeros.last(where: { n in
                lecture.redit(n, lecture.sujetComplet(ligne)) && Controle.delaiDit(quand, dans: lecture.prises[n - 1].texte) != nil && (ligne.quand.map { !Controle.estMotPourMot($0, dans: quand) } ?? true)
            }) {
                ligne.quand = Controle.delaiDit(quand, dans: lecture.prises[n - 1].texte)
                ligne.preuves.append(n)
            }
            if ligne.qui != lignes[i].qui || ligne.quand != lignes[i].quand {
                ligne.doute = true
                rectifiees[i] = ligne
            }
        }
        return rectifiees
    }

    // MARK: Doublons et lignes dépassées

    /// Réunit les doublons sûrs, sans modèle : moins de lignes à comparer ensuite.
    func dedoubler(_ elements: [Releve.Element]) -> [Releve.Element] {
        var lignes: [Releve.Element] = []
        for e in elements.sorted(by: { $0.preuves[0] < $1.preuves[0] }) {
            if let a = lignes.lastIndex(where: { lien($0, e) == .certain }), let fusion = fusionner(lignes[a], e) {
                lignes[a] = fusion
            } else {
                // « Commander les draps et déposer les vieux » : la seconde moitié a maintenant sa ligne et son délai.
                if e.genre == .tache, let verbe = Texte.mots(e.texte).first, let a = lignes.lastIndex(where: { $0.genre == .tache && $0.preuves[0] == e.preuves[0] && $0.qui == e.qui }) {
                    let moities = lignes[a].texte.split(separator: " et ", maxSplits: 1)
                    if moities.count == 2, let second = Texte.mots(String(moities[1])).first, Controle.memeVerbe(verbe, second) { lignes[a].texte = String(moities[0]) }
                }
                lignes.append(e)
            }
        }
        return lignes.sorted { $0.preuves[0] < $1.preuves[0] }
    }

    /// `retours` : choix qui reviennent sur un point déjà discuté, sans qu'une ligne d'avant ait été retirée.
    func reunir(_ elements: [Releve.Element]) throws -> (gardes: [Releve.Element], remplaces: [Remplacement], retours: [Releve.Element]) {
        var lignes = elements
        let paires = lignes.indices.flatMap { b in lignes[..<b].indices.compactMap { a in lien(lignes[a], lignes[b]).map { (a: a, b: b, lien: $0) } } }
        let avis = try demander(paires.map { paire in
            DemandeAuModele(
                consigne: Consignes.comparaison, entree: opposer(lignes[paire.a], lignes[paire.b]), grammaire: Consignes.grammaireDeComparaison,
                maximum: 8)
        }).map(\.texte)

        // Rang où se trouve maintenant chaque ligne, une fois les doublons réunis.
        var places = Array(lignes.indices)
        // « Remplace » sans aucun changement annoncé : la même ligne, dite plus précisément.
        for (paire, reponse) in zip(paires, avis) where paire.lien == .doublon && (reponse == "pareil" || reponse == "remplace" && voisines(lignes[paire.a], lignes[paire.b]) && !annonce(lignes[paire.b].preuves[0])) {
            let (ancien, nouveau) = (min(places[paire.a], places[paire.b]), max(places[paire.a], places[paire.b]))
            guard ancien != nouveau, let fusion = fusionner(lignes[ancien], lignes[nouveau]) else { continue }
            lignes[nouveau] = fusion
            for i in places.indices where places[i] == ancien { places[i] = nouveau }
        }

        func voisines(_ a: Releve.Element, _ b: Releve.Element) -> Bool { abs(b.preuves[0] - a.preuves[0]) <= 6 }
        func annonce(_ n: Int) -> Bool { Controle.annonceUnChangement(lecture.texte((n - 3)...(n + 1))) }
        var depasses: [Int: Int] = [:]
        // « On ferme deux semaines », puis « fermeture du 3 au 14, ça vous va ? » : dans le même échange, le second choix est la version finale.
        for (paire, reponse) in zip(paires, avis) where ["pareil", "remplace"].contains(reponse) && paire.lien == .changement {
            let (a, b) = (places[paire.a], places[paire.b])
            if a != b, lignes[a].genre == .decision, lignes[b].genre == .decision, !lignes[b].renoncement, voisines(lignes[a], lignes[b]),
                lignes[a].preuves[0] < lignes[b].preuves[0], !annonce(lignes[b].preuves[0]) { depasses[a] = b }
        }
        // Une ligne ne tombe que si quelqu'un annonce un changement : sans cela, le modèle en invente un pour justifier sa réponse.
        // Le premier avis ne suffit pas à écarter un changement que la réunion annonce mot pour mot.
        var soupcons = zip(paires, avis).filter { $1 == "remplace" || $0.lien == .changement && $1 != "pareil" }.map { (ancien: places[$0.0.a], nouveau: places[$0.0.b]) }
            .filter { s in
                let n = lignes[s.nouveau].preuves[0]
                return s.ancien != s.nouveau && depasses[s.ancien] == nil && lignes[s.ancien].preuves[0] < n
                    && (lignes[s.ancien].genre == .tache || lignes[s.nouveau].genre == .decision) && annonce(n) && dement(lignes[s.nouveau], lignes[s.ancien])
            }
        // « Je commence à chercher », juste après un choix abandonné, ne tient peut-être plus non plus.
        soupcons += soupcons.filter { lignes[$0.ancien].genre == .decision }.flatMap { s in
            let choix = lignes[s.ancien]
            return Set(places).sorted().filter { i in
                lignes[i].genre == .tache && (0...4).contains(lignes[i].preuves[0] - choix.preuves[0]) && !sujet(lignes[i]).isDisjoint(with: sujet(choix))
                    && dement(lignes[s.nouveau], lignes[i])
            }.map { (ancien: $0, nouveau: s.nouveau) }
        }
        let certitudes = try demander(soupcons.map { s in
            DemandeAuModele(
                consigne: Consignes.confirmation, entree: opposer(lignes[s.ancien], lignes[s.nouveau]),
                grammaire: Consignes.grammaireDeConfirmation, maximum: 60)
        })
        for (s, ecrit) in zip(soupcons, certitudes) where ecrit.complet && ecrit.texte.hasSuffix("plus vrai") { depasses[s.ancien] = s.nouveau }

        // « Prendre trois camions » après « déménager le 27 avec deux camions » : la première ligne n'est plus vraie qu'en partie.
        for (paire, reponse) in zip(paires, avis) where ["pareil", "remplace"].contains(reponse) && paire.lien == .changement {
            let (ancien, nouveau) = (places[paire.a], places[paire.b])
            if ancien != nouveau, depasses[ancien] == nil, lignes[ancien].genre == lignes[nouveau].genre, !lignes[nouveau].renoncement, annonce(lignes[nouveau].preuves[0]) {
                lignes[ancien].doute = true
            }
        }

        let restants = Set(places).subtracting(depasses.keys).sorted { (lignes[$0].preuves[0], $0) < (lignes[$1].preuves[0], $1) }.map { lignes[$0] }
        let retours = restants.filter { $0.genre == .decision && annonce($0.preuves[0]) }
        return (restants.filter { !$0.renoncement }, depasses.map { (lignes[$0.key], lignes[$0.value]) }, retours)
    }

    /// Le changement vise bien cette ligne : une valeur qui la contredit, ou un mot que le groupe abandonne.
    /// « On oublie le 12, on ouvre le 2 février » ne touche ni le choix du logiciel, ni l'affiche à faire.
    private func dement(_ nouveau: Releve.Element, _ ancien: Releve.Element) -> Bool {
        let n = nouveau.preuves[0]
        let dit = lecture.paroles((n - 2)...(n + 1))
        // « On garde le 27 février » : la date de l'ancienne ligne tient toujours.
        if !Texte.dates(ancien.texte).isEmpty, Texte.dates(ancien.texte).isDisjoint(with: Texte.dates(nouveau.texte)),
            Texte.dates(ancien.texte).isSubset(of: Texte.dates(lecture.prises[n - 1].texte)) { return false }
        let vises = Controle.abandonnes(dit)
        // « Finir le guide le 18 novembre » et « ouvrir le 1er décembre » : deux dates, deux sujets.
        return memeSujet(ancien, nouveau) && Controle.seContredisent(ancien.texte, nouveau.texte) || nouveau.renoncement || !vises.isDisjoint(with: reperes(ancien))
    }

    /// L'ancienne ligne et la nouvelle, ou ce qui est dit autour de la nouvelle, ont un mot de sujet en commun, verbe compris :
    /// « installer les caisses » et « décaler l'installation ».
    private func memeSujet(_ ancien: Releve.Element, _ nouveau: Releve.Element) -> Bool {
        !sujet(ancien).isDisjoint(with: sujet(nouveau).union(Texte.sujet(lecture.prises[nouveau.preuves[0] - 1].texte, sauf: lecture.motsDesNoms)))
    }

    /// Mots et nombres par lesquels le groupe peut désigner une ligne qu'il abandonne.
    private func reperes(_ e: Releve.Element) -> Set<String> { Texte.cles(e.texte).union(Texte.sujet(e.texte)).union(Texte.nombres(e.texte)) }

    private func opposer(_ a: Releve.Element, _ b: Releve.Element) -> String {
        "A : \(a.texte)\nB : \(b.texte)\nDit pour B : « \(lecture.prises[b.preuves[0] - 1].texte) »"
    }

    /// Ce que le modèle a le droit de conclure sur deux lignes. Laissé libre, il réunit des lignes qui n'ont qu'un mot
    /// en commun et fait perdre de vraies décisions.
    private enum Lien {
        /// La même ligne, sans demander.
        case certain
        /// Peut-être la même ligne, ou une ligne changée.
        case doublon
        /// Peut-être une ligne changée, jamais la même.
        case changement
    }

    /// `nil` : les deux lignes ne se ressemblent pas, rien à demander.
    private func lien(_ a: Releve.Element, _ b: Releve.Element) -> Lien? {
        // Deux fois la même liste de dates ou de montants, tirée de la même réplique.
        let (nombres, autres) = (Texte.nombres(a.texte), Texte.nombres(b.texte))
        if a.genre == b.genre, a.preuves[0] == b.preuves[0], nombres.count > 1, nombres == autres { return .certain }
        let (x, y) = (objet(a), objet(b))
        guard (a.genre == .question) == (b.genre == .question), !x.isEmpty, !y.isEmpty else { return nil }
        let n = b.preuves[0]
        let communs = Double(x.intersection(y).count)
        let part = communs / Double(min(x.count, y.count))
        // Un seul mot commun ne suffit qu'entre deux lignes courtes : « ouverture » est aussi dans « dès l'ouverture ».
        let proches = communs > 0 && part >= 0.5 && (communs > 1 || max(x.count, y.count) < 3)
        // « Annuler l'achat » ressemble à « acheter », et dit le contraire.
        if a.renoncement { return nil }
        if b.renoncement {
            // « Le brunch, ce n'est pas raisonnable. On laisse tomber. » : la ligne ne nomme pas toujours ce qu'elle annule.
            let vise = communs > 0 || !Controle.abandonnes(lecture.paroles((n - 1)...n)).isDisjoint(with: reperes(a))
            return n > a.preuves[0] && vise && a.genre != .question ? .changement : nil
        }
        // « Décaler la première soirée » ne change pas « une soirée par mois ».
        let partiel = Controle.neParleQueDUnePartie(b.texte) && !Controle.neParleQueDUnePartie(a.texte)
        if a.genre == b.genre {
            if a.texte == b.texte { return .certain }
            // La même promesse écrite de deux façons : « appeler la conteuse », « contacter Odile Garnier ».
            if a.genre == .tache, a.qui != nil, a.qui == b.qui, a.quand.map(Texte.plat) == b.quand.map(Texte.plat), a.preuves[0] == n, seulePromesse(n, x, y) { return .certain }
            // « Tu peux voir avec l'imprimeur ? », puis « j'en commande deux mille lundi » : la demande et sa réponse.
            if a.genre == .tache, communs > 0, let qui = a.qui, qui == b.qui, n - a.preuves[0] <= 5, lecture.prises[a.preuves[0] - 1].nom != qui, lecture.prises[n - 1].nom == qui { return .certain }
            let verbe = Texte.mots(a.texte).first ?? ""
            let memeVerbe = Controle.memeVerbe(verbe, Texte.mots(b.texte).first ?? "")
            // Deux verbes et deux délais dans la même réplique : deux promesses.
            if a.genre == .tache, a.preuves[0] == n, !memeVerbe, !memeDelai(a, b) { return nil }
            if a.preuves[0] == n, proches, memesChiffres(a, b) || a.genre == .decision { return .certain }
            if a.genre == .tache, proches, a.qui == b.qui, n - a.preuves[0] <= (a.qui == nil || memeVerbe ? 4 : 2), memesChiffres(a, b) { return .certain }
            // « Souscrire l'assurance », puis « souscrire l'assurance pour l'exposition » ; « réserver la salle », dit une seule fois et écrit deux fois.
            if a.genre == .tache, memeVerbe, a.qui == b.qui, a.preuves[0] == n && communs > 0 || memeDelai(a, b) && n - a.preuves[0] <= 4 && (sansObjet(a) || sansObjet(b)) { return .certain }
            // « Il faudra changer le panneau. - Je le repeins ce week-end. » : le besoin, puis celui qui s'en charge.
            if a.genre == .tache, part >= 0.5, a.qui == nil, b.appui == .engagement, n - a.preuves[0] <= 5, memeDelai(a, b) { return .certain }
            if b.genre == .question, proches, n - a.preuves[0] <= 6 { return .certain }
            // « On n'a toujours pas la réponse pour les badges ? » : la même question, plus tard.
            if b.genre == .question, communs > 0, Texte.plat(b.texte).contains("reponse") { return .certain }
            // « Ce n'est plus Julien, c'est Émilie » : la même tâche change de main.
            if communs > 0, let p = a.qui, let q = b.qui, p != q, Controle.passeLaMain(de: p, lecture.dit((n - 1)...(n + 2))),
                Texte.mots(b.texte + " " + lecture.prises[n - 1].texte).contains(where: { Controle.memeVerbe(verbe, $0) }) { return .certain }
            if communs > 0, let p = a.qui, let q = b.qui, let r = a.quand, let s = b.quand {
                // Autre personne et autre délai : deux tâches. Même personne et même délai, dans la foulée : une seule, sauf « je relis
                // le bail et j'appelle l'agence mercredi ». Plus loin, « je fais la maquette » et « je vous la montre le 12 » restent
                // deux tâches : mieux vaut un doublon qu'un oubli.
                if p != q, r != s { return nil }
                if p == q, r == s, n - a.preuves[0] <= 3, part >= 0.5 { return .certain }
            }
            // Dans un même échange, un choix en précise souvent un autre.
            if proches || communs > 0 && b.genre == .decision && n - a.preuves[0] <= 6 { return memesChiffres(a, b) ? .doublon : partiel ? nil : .changement }
        } else if communs / Double(max(x.count, y.count)) >= 0.6, memesChiffres(a, b) {
            return .doublon
        }
        // « Acheter une camionnette d'occasion », puis plus loin « on oublie l'occasion, on loue une camionnette ».
        guard b.genre == .decision, !partiel, Controle.annonceUnChangement(lecture.texte((n - 2)...(n + 1))) else { return nil }
        // « On décale au lundi 8 » vise le rendez-vous d'avant, même si la phrase ne le nomme qu'à moitié.
        if a.genre == .decision, Controle.decale(lecture.prises[n - 1].texte + " " + b.texte), Controle.seContredisent(a.texte, b.texte), memeSujet(a, b) { return .changement }
        if !Controle.abandonnes(lecture.paroles((n - 2)...(n + 1))).isDisjoint(with: reperes(a)) { return .changement }
        let ditPourB = lecture.prises[n - 1].texte
        let repris = x.intersection(y.union(Texte.sujet(ditPourB))).count + Texte.nombres(a.texte).intersection(Texte.nombres(ditPourB)).count
        return repris >= min(2, x.count) ? .changement : nil
    }

    /// Mots de sujet sans le verbe qui ouvre la ligne : « réserver une benne » n'est pas « réserver les camions ».
    private func objet(_ e: Releve.Element) -> Set<String> {
        let reste = Texte.sujet(apresLeVerbe(e), sauf: lecture.motsDesNoms)
        return reste.isEmpty ? sujet(e) : reste
    }

    /// La ligne ne dit que des mots passe-partout après son verbe.
    private func sansObjet(_ e: Releve.Element) -> Bool { Texte.sujet(apresLeVerbe(e), sauf: lecture.motsDesNoms).isEmpty }

    private func apresLeVerbe(_ e: Releve.Element) -> String { Texte.plat(e.texte).replacing(Self.premierVerbe, with: "") }

    nonisolated(unsafe) private static let premierVerbe = /^[a-z]+(er|ir|re)\b/

    /// La réplique ne promet qu'une chose. « Je m'occupe de la benne et de la plaque » en promet deux : chacune a ses mots dans la réplique.
    private func seulePromesse(_ n: Int, _ x: Set<String>, _ y: Set<String>) -> Bool {
        let dits = Texte.sujet(lecture.prises[n - 1].texte)
        return Controle.engagements(lecture.prises[n - 1].texte) < 2 && (x.subtracting(y).isDisjoint(with: dits) || y.subtracting(x).isDisjoint(with: dits))
    }

    /// « Je prépare la note et je l'affiche lundi » : deux verbes promis pour la même chose, aucun ne doit se perdre.
    private func lesDeux(_ a: Releve.Element, _ b: Releve.Element, _ garde: String) -> String? {
        let dit = lecture.paroles(a.preuves[0]...a.preuves[0]) + "\n" + lecture.paroles(b.preuves[0]...b.preuves[0])
        let verbes = [a, b].compactMap { $0.texte.firstMatch(of: /^\S+(er|ir|re)\b/).map { String($0.output.0) } }
        guard verbes.count == 2, verbes.allSatisfy({ Controle.ditJe($0, dit) }), let suite = garde.firstIndex(of: " ").map({ garde[$0...] }),
            verbes.allSatisfy({ verbe in !garde.split(separator: " ").dropFirst().contains { Controle.memeVerbe(verbe, String($0)) } }), !Controle.memeVerbe(verbes[0], verbes[1])
        else { return nil }
        return "\(verbes[0]) et \(verbes[1].lowercased())\(suite)"
    }

    /// Même point dit deux fois : la dernière version, toutes les preuves. `nil` : garder les deux lignes.
    private func fusionner(_ ancien: Releve.Element, _ nouveau: Releve.Element) -> Releve.Element? {
        var garde = nouveau
        if ancien.genre == nouveau.genre {
            // Le texte qui reprend le mieux ce qui a été dit, sinon le plus long, sauf si les chiffres ont changé.
            let source = lecture.autour(ancien.preuves + nouveau.preuves, 3)
            let (p, q) = (Controle.partInconnue(ancien.texte, selon: source), Controle.partInconnue(nouveau.texte, selon: source))
            if p < q || p == q && ancien.texte.count > nouveau.texte.count, Texte.nombres(nouveau.texte).isSubset(of: Texte.nombres(ancien.texte)) { garde = ancien }
            // « On n'a toujours pas la réponse pour les badges ? » dit moins que la question d'origine.
            if ancien.genre == .question { garde = ancien }
            if ancien.genre == .tache, let deux = lesDeux(ancien, nouveau, garde.texte) { garde.texte = deux }
            garde.doute = ancien.doute && nouveau.doute
            // Une remarque faite plus tard ne donne pas la tâche à son auteur : il faut qu'il s'engage mieux que le premier,
            // ou que quelqu'un annonce le changement.
            if let p = ancien.qui, let q = nouveau.qui, p != q {
                let change = Controle.rectifie(lecture.texte((nouveau.preuves[0] - 2)...(nouveau.preuves[0] + 2)))
                // Deux personnes qui s'engagent chacune : deux tâches, même si elles se ressemblent. Sauf si la même tâche change de main.
                let memeTache = Controle.memeVerbe(Texte.mots(ancien.texte).first ?? "", Texte.mots(nouveau.texte).first ?? "")
                if ancien.appui == .engagement, nouveau.appui == .engagement, !change || !memeTache { return nil }
                garde.qui = nouveau.appui.rawValue > ancien.appui.rawValue || nouveau.appui == ancien.appui && change ? q : p
                garde.doute = nouveau.appui == ancien.appui
            } else {
                garde.qui = nouveau.qui ?? ancien.qui
            }
            let quands = [nouveau.quand, ancien.quand].compactMap { $0 }
            garde.quand = quands.count == 2 && Set(Texte.mots(quands[0])).isSubset(of: Texte.mots(quands[1])) ? quands[1] : quands.first
        } else {
            // Une vraie tâche a une personne, et dit plus que la décision. Sinon, elle n'est que la décision reformulée.
            let (tache, decision) = ancien.genre == .tache ? (ancien, nouveau) : (nouveau, ancien)
            let delai = tache.quand.map { !Controle.estMotPourMot($0, dans: decision.texte) } ?? false
            if let qui = tache.qui, delai || Controle.estMotPourMot(qui, dans: decision.texte) { return nil }
            garde = decision
            garde.doute = ancien.doute && nouveau.doute
        }
        garde.appui = max(ancien.appui.rawValue, nouveau.appui.rawValue) == ancien.appui.rawValue ? ancien.appui : nouveau.appui
        garde.preuves = [garde.preuves[0]] + Set(ancien.preuves + nouveau.preuves).subtracting([garde.preuves[0]]).sorted()
        return garde
    }
}
