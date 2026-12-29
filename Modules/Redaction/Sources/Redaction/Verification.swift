import Foundation
import Noyau

/// Réponse du modèle, une ligne « MOT-CLÉ | valeur » par champ.
struct Avis {
    private var champs: [String: String]

    init(_ reponse: String) {
        champs = Controle.sansNumeros(reponse).split(separator: "\n").reduce(into: [:]) { champs, ligne in
            let parties = ligne.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parties.count == 2 { champs[parties[0]] = parties[1] }
        }
    }

    subscript(_ cle: String) -> String? { champs[cle] }
    var constat: String { champs["CONSTAT"] ?? "" }
    var nature: String { champs["NATURE"] ?? "" }
    var texte: String {
        get { champs["ACTION"] ?? champs["CHOIX"] ?? "" }
        set { champs["ACTION"] = newValue }
    }
    var qui: String? { champs["FAIT PAR"].flatMap(dit) }
    var quand: String? { champs["POUR QUAND"].flatMap(dit) }
    /// Mots recopiés de la réunion.
    /// Coupés au milieu d'un mot quand le modèle recopie trop : ce mot ne se retrouverait pas.
    var mots: String? {
        champs["MOTS"].flatMap { mots in
            if Texte.plat(mots).hasPrefix("aucun") { return nil }
            return mots.count < Consignes.longueurDesMots - 1 ? mots : mots.split(separator: " ").dropLast().joined(separator: " ")
        }
    }
}

extension Etape {
    /// Fait juger chaque ligne seule, face au morceau d'où elle vient. Une ligne n'est gardée que si la réunion la prouve :
    /// quelqu'un s'engage, quelqu'un est chargé du travail, ou le groupe tranche. Sinon elle reste dans le résumé.
    /// Morceau par morceau : tout ce qui se demande sur un morceau l'est pendant qu'il est en mémoire. Le relire coûte quinze secondes.
    func verifier(_ releve: Releve, _ morceaux: [ClosedRange<Int>], _ avancement: Avancement) throws -> (lignes: [Releve.Element], parties: [Releve.Partie]) {
        let trouvees = releve.elements.filter { $0.preuves[0] <= lecture.prises.count }.map(recaler)
        let rappels = lecture.recapitulatifs(trouvees)
        func rappelee(_ e: Releve.Element) -> Bool { rappels.contains { $0.contains(e.preuves[0]) } }
        let premieres = trouvees.filter { !rappelee($0) }

        var jugees: [Releve.Element] = []
        var valides: [Releve.Element] = []
        var parties: [Releve.Partie] = []
        var contredites: [Releve.Element] = []
        for (rang, morceau) in morceaux.enumerated() {
            avancement(Double(rang) / Double(morceaux.count))
            func ici(_ e: Releve.Element) -> Bool { morceau.contains(e.preuves[0]) }
            func passer(_ candidats: [Releve.Element]) throws {
                let nouveaux = grouper(candidats.sorted { $0.preuves[0] < $1.preuves[0] }).filter { !dejaJugee($0, jugees) }
                jugees += nouveaux
                valides += try juger(nouveaux, morceau, &contredites)
            }
            let sujets = releve.parties.filter { p in
                // Le résumé du récapitulatif redirait tout une seconde fois.
                morceau.contains(p.debut) && !rappels.contains { $0.contains(p.debut) && $0.contains(p.fin) }
            }
            try passer(premieres.filter(ici) + lecture.oublis(premieres, dans: morceau, sauf: rappels))
            // Second tour, une fois retirées les lignes refusées. Un récapitulatif redit mal ce qui précède :
            // seules ses lignes vraiment nouvelles comptent, et elles restent à vérifier.
            let promises = rappels.filter { $0.overlaps(morceau) }.flatMap { lecture.oublis(valides, dans: $0.clamped(to: morceau), sauf: []) }
            let nouvelles = (trouvees.filter { ici($0) && rappelee($0) } + promises.filter { $0.genre == .tache }).filter { e in
                let avant = valides.filter { !$0.renoncement && $0.preuves[0] < e.preuves[0] }
                // « Hugo, l'avenant, le socle et les carrelages » : trois tâches déjà connues, en une ligne.
                let connues = avant.filter { $0.qui == e.qui }.reduce(into: Set<String>()) { $0.formUnion(lecture.sujetComplet($1)) }
                return !avant.contains { redite(e, $0) } && 2 * sujet(e).intersection(connues).count < max(1, sujet(e).count)
            }
            try passer(lecture.oublis(valides, dans: morceau, sauf: rappels) + annonces(sujets, valides).filter { !rappelee($0) } + nouvelles)
            valides.removeAll { rappelee($0) && Controle.partInconnue($0.texte, selon: lecture.autour($0.preuves, 3)) > 0.34 }
            for i in valides.indices where rappelee(valides[i]) { valides[i].doute = true }
            parties += try relireResumes(sujets, valides, morceau)
            valides += try jugerQuestions(morceau)
            valides += try reprendre(contredites)
            contredites = []
        }
        avancement(1)
        return (try rectifier(dedoubler(valides), rappels), parties)
    }

    // MARK: Lignes à juger

    /// Le parcours se trompe parfois de quelques répliques : la preuve est celle qui parle de la ligne.
    private func recaler(_ e: Releve.Element) -> Releve.Element {
        let (n, mots) = (e.preuves[0], sujet(e))
        guard commun(n, mots) == 0 else { return e }
        let zone = max(1, n - 4)...min(n + 4, lecture.prises.count)
        guard let mieux = zone.max(by: { (commun($0, mots), -abs($0 - n)) < (commun($1, mots), -abs($1 - n)) }), commun(mieux, mots) > 1 else { return e }
        var recalee = e
        recalee.preuves = [mieux]
        return recalee
    }

    /// Une même ligne écrite deux fois dans le parcours, en décision et en tâche, ne se vérifie qu'une fois.
    private func grouper(_ elements: [Releve.Element]) -> [Releve.Element] {
        var groupes: [Releve.Element] = []
        for e in elements {
            if let rang = groupes.firstIndex(where: { abs($0.preuves[0] - e.preuves[0]) <= 3 && memesMots($0, e) }) {
                if groupes[rang].brut && !e.brut || e.genre == .tache && groupes[rang].genre != .tache && !e.brut { groupes[rang] = e }
            } else {
                groupes.append(e)
            }
        }
        return groupes
    }

    private func dejaJugee(_ e: Releve.Element, _ jugees: [Releve.Element]) -> Bool {
        jugees.contains { deja in
            if abs(deja.preuves[0] - e.preuves[0]) <= 1, memesMots(deja, e) { return true }
            guard deja.preuves[0] == e.preuves[0], deja.brut, e.brut else { return false }
            // La même réplique, sauf si c'en est une autre promesse.
            return deja.texte == e.texte || deja.genre == e.genre && (e.genre == .decision || !sujet(deja).isDisjoint(with: sujet(e)))
        }
    }

    func memesMots(_ a: Releve.Element, _ b: Releve.Element) -> Bool {
        let (x, y) = (sujet(a), sujet(b))
        return !x.isEmpty && Double(x.intersection(y).count) >= 0.7 * Double(max(x.count, y.count)) && memesChiffres(a, b)
    }

    /// Les nombres et les dates de l'une sont tous dans l'autre.
    func memesChiffres(_ a: Releve.Element, _ b: Releve.Element) -> Bool {
        func chiffres(_ e: Releve.Element) -> Set<String> { Texte.nombres(e.texte).union(Texte.dates(e.texte)) }
        return chiffres(a).isSubset(of: chiffres(b)) || chiffres(b).isSubset(of: chiffres(a))
    }

    /// Une phrase du résumé qui annonce un choix absent des listes : le parcours l'a compris, puis oublié.
    private func annonces(_ parties: [Releve.Partie], _ lignes: [Releve.Element]) -> [Releve.Element] {
        parties.flatMap { partie in
            Texte.phrases(partie.texte).compactMap { phrase -> Releve.Element? in
                let p = Texte.plat(phrase)
                guard !p.contient(/\b(plus tard|pas|sans)\b/), p.contient(/\b(decide\w*|choisi\w*|valide\w*|retien\w*|retenu\w*|fixe\w*|adopte\w*|opte\w*|tranche\w*)\b/) else { return nil }
                let mots = Texte.sujet(phrase, sauf: lecture.motsDesNoms)
                let zone = max(1, partie.debut - 4)...max(1, min(partie.fin, lecture.prises.count))
                let dite = lignes.contains { e in
                    e.genre != .question && e.preuves.contains { zone.contains($0) } && lecture.sujetComplet(e).intersection(mots).count >= min(2, mots.count)
                }
                guard !dite, let n = zone.max(by: { commun($0, mots) < commun($1, mots) }), commun(n, mots) > 0 else { return nil }
                return .init(genre: .decision, texte: phrase, preuves: [n], brut: true)
            }
        }
    }

    private func commun(_ n: Int, _ mots: Set<String>) -> Int { Texte.sujet(lecture.prises[n - 1].texte, sauf: lecture.motsDesNoms).intersection(mots).count }

    // MARK: Décisions et tâches

    private func uniques(_ numeros: [Int]) -> [Int] { numeros.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    private func demande(_ morceau: ClosedRange<Int>, _ entree: String, _ grammaire: String) -> DemandeAuModele {
        DemandeAuModele(consigne: Consignes.lecture(type), socle: socle(morceau), entree: entree, grammaire: grammaire, maximum: 240)
    }

    /// Ligne du parcours que la réplique dit elle-même, sans rien à interpréter : la faire juger n'apporterait que du temps.
    /// Une tâche : celui qui parle dit « je » avec le même verbe et ne promet qu'une chose, ou accepte aussitôt ce qu'on lui demande.
    /// Une décision : la formule qui tranche reprend les mots de la ligne. Dans les deux cas, personne n'y revient aussitôt.
    private func evidente(_ e: Releve.Element) -> Releve.Element? {
        let n = e.preuves[0]
        let prise = lecture.prises[n - 1]
        let source = lecture.autour([n], 3)
        let suite = lecture.prises[n..<min(n + 3, lecture.prises.count)]
        let mots = sujet(e)
        guard !e.brut, !commenceParUnNom(e), Controle.lisible(e.texte), Controle.partInconnue(e.texte, selon: source) < 0.34, Controle.tient(e.texte, selon: source),
            !Controle.eventuel(prise.texte), !Controle.renonce(e.texte),
            !suite.contains(where: { p in
                let dits = Texte.sujet(p.texte, sauf: lecture.motsDesNoms)
                return (Controle.rectifie(p.texte) || Controle.refuse(p.texte)) && (dits.count < 3 || !dits.isDisjoint(with: mots))
            })
        else { return nil }
        if e.genre == .decision {
            let dite = Controle.phrasesTranchees(prise.texte).contains { phrase in
                let dits = Texte.sujet(phrase, sauf: lecture.motsDesNoms)
                return !Controle.demandeAccord(phrase) && !Texte.plat(phrase).contient(/\bsi\b/) && !dits.isEmpty && 2 * mots.intersection(dits).count >= min(mots.count, dits.count)
            }
            return dite ? e : nil
        }
        guard !lecture.estDejaFait(n, n), !Controle.estUnePresence(e.texte), !Controle.estUnePriseDeParole(e.texte), !suite.contains(where: { Controle.demandeQuand($0.texte) }) else { return nil }
        var ligne = e
        if e.qui == prise.nom {
            guard Controle.engagements(prise.texte) == 1, Texte.phrases(prise.texte).contains(where: { Controle.phraseEngage($0) && Controle.ditJe(e.texte, $0) }) else { return nil }
        } else {
            guard let reponse = suite.first, reponse.nom == e.qui, Controle.demande(prise.texte), !Controle.demandeQuand(prise.texte), Controle.partInconnue(e.texte, selon: prise.texte) < 0.34,
                Controle.accepte(reponse.texte), !Controle.eventuel(reponse.texte), Controle.engagements(reponse.texte) < 2, !Controle.donneLaParole(prise.texte)
            else { return nil }
            ligne.preuves = [n, n + 1]
        }
        // Un délai dit et pas relevé, ou relevé ailleurs : à regarder de plus près.
        let delai = lecture.delai(e.quand, action: e.texte, citee: ligne.preuves.last, preuve: n)
        guard delai.map({ ligne.preuves.contains($0.numero) }) ?? (e.quand == nil && !ligne.preuves.contains { Controle.contientUnDelai(lecture.prises[$0 - 1].texte) }) else { return nil }
        (ligne.quand, ligne.appui) = (delai?.texte, .engagement)
        return ligne
    }

    /// `contredites` reçoit les promesses que le modèle prend pour de simples informations.
    private func juger(_ lignes: [Releve.Element], _ morceau: ClosedRange<Int>, _ contredites: inout [Releve.Element]) throws -> [Releve.Element] {
        var gardees: [Releve.Element] = []
        var candidats: [Releve.Element] = []
        for e in lignes { if let sure = evidente(e) { gardees.append(sure) } else { candidats.append(e) } }
        let ecrits = try demander(candidats.map { e in
            demande(
                morceau, Consignes.demandeDeVerification(e, lecture.prises[e.preuves[0] - 1]),
                Consignes.grammaireDeVerification(lecture.noms, formulee: bienFormulee(e) ? e.genre : nil))
        })
        for (e, ecrit) in zip(candidats, ecrits) where ecrit.complet {
            var avis = Avis(ecrit.texte)
            if avis.texte.isEmpty { avis.texte = e.texte }
            if let ligne = lire(e, avis) {
                gardees.append(ligne)
            } else if e.genre == .tache, ["information", "idée", "déjà fait"].contains(avis.nature), Controle.promet(lecture.prises[e.preuves[0] - 1].texte), !lecture.estDejaFait(nil, e.preuves[0]) {
                contredites.append(e)
            }
        }
        return gardees
    }

    /// « J'appelle l'agence mercredi », classé en information : la réplique suffit, il ne reste qu'à l'écrire comme une tâche.
    /// Sans le reste du morceau : le modèle y prenait la tâche d'après.
    private func reprendre(_ contredites: [Releve.Element]) throws -> [Releve.Element] {
        let seconds = try demander(contredites.map { e in
            DemandeAuModele(
                consigne: Consignes.lecture(type), entree: Consignes.demandeDEngagement(lecture.prises[e.preuves[0] - 1]), grammaire: Consignes.grammaireDEngagement,
                maximum: 120)
        })
        var gardees: [Releve.Element] = []
        for (e, second) in zip(contredites, seconds) where second.complet {
            let avis = Avis(second.texte)
            let n = e.preuves[0]
            // Une action écrite avec d'autres mots que ceux de la réplique est inventée : la réplique elle-même vaut mieux.
            let sure = Controle.lisible(avis.texte) && Controle.partInconnue(avis.texte, selon: lecture.prises[n - 1].texte) < 0.34
            if Controle.estUnePresence(avis.texte) { continue }
            var ligne = Releve.Element(genre: .tache, texte: sure ? avis.texte : e.brut || !Controle.lisible(e.texte) ? citer(n) : e.texte, preuves: [n], qui: lecture.prises[n - 1].nom)
            ligne.quand = lecture.delai(avis.quand ?? e.quand, action: ligne.texte, citee: n, preuve: n)?.texte
            // Le modèle et le code ne sont pas d'accord : à relire.
            (ligne.doute, ligne.appui) = (true, .engagement)
            gardees.append(ligne)
        }
        return gardees
    }

    /// Le parcours a déjà écrit cette ligne avec les mots de la réunion.
    private func bienFormulee(_ e: Releve.Element) -> Bool {
        let source = lecture.autour(e.preuves, 3)
        return !e.brut && !commenceParUnNom(e) && Controle.lisible(e.texte) && Controle.partInconnue(e.texte, selon: source) <= 0.15 && Controle.tient(e.texte, selon: source)
    }

    /// « Karim appellera les clients » se récrit : la personne a sa propre place.
    private func commenceParUnNom(_ e: Releve.Element) -> Bool { e.genre == .tache && lecture.motsDesNoms.contains(Texte.mots(e.texte).first ?? "") }

    /// `nil` : la réunion ne prouve ni une décision, ni une tâche.
    private func lire(_ e: Releve.Element, _ avis: Avis) -> Releve.Element? {
        let n = e.preuves[0]
        let m = avis.mots.flatMap { lecture.retrouver($0, pres: n) }
        switch avis.nature {
        case "tâche":
            if e.genre == .decision, !e.brut, sujet(e).isDisjoint(with: Texte.sujet(avis.texte, sauf: lecture.motsDesNoms)) {
                // « La cantine passe à l'est. Moussa, tu peux redessiner ? » : le modèle a jugé le travail, pas le choix.
                var choix = avis
                choix.texte = e.texte
                return decision(e, choix, m)
            }
            let ligne = tache(e, avis, m)
            // « Donc deux séances de deux heures », « on ouvre à six heures » : un choix du groupe, dont personne ne se charge.
            let dit = lecture.prises[(m ?? n) - 1].texte
            guard e.genre == .decision, !lecture.promet(ligne?.qui, avis.texte, m, n), Controle.tranche(dit) || Controle.trancheSansVerbe(dit), !Controle.eventuel(dit) else { return ligne }
            return decision(e, avis, m) ?? ligne
        case "décision":
            // « Il faut inscrire deux personnes » : un travail, même si tout le monde est d'accord.
            let dit = phrase(lecture.prises[(m ?? n) - 1].texte, sur: avis.texte)
            let travail = !Controle.tranche(dit) && (Controle.engage(dit) || Controle.resteAPrendre(dit)) ? tache(e, avis, m) : nil
            return travail ?? decision(e, avis, m)
        case "idée", "information":
            guard e.genre == .decision, Controle.renonce(e.texte) else { return nil }
            var ligne = e
            ligne.renoncement = true
            return ligne
        default: return nil
        }
    }

    /// La phrase qui parle de la ligne : « je vais continuer », juste avant, n'engage à rien.
    private func phrase(_ replique: String, sur ligne: String) -> String {
        let cles = Texte.cles(ligne)
        return Texte.phrases(replique).max { Texte.cles($0).intersection(cles).count < Texte.cles($1).intersection(cles).count } ?? replique
    }

    private func decision(_ e: Releve.Element, _ avis: Avis, _ m: Int?) -> Releve.Element? {
        let n = e.preuves[0]
        var ligne = Releve.Element(genre: .decision, texte: "", preuves: uniques([n, m ?? n]))
        (ligne.texte, ligne.doute) = formuler(e, avis, .decision, ligne.preuves)
        let tranchee = lecture.estTranche(m, n, sujet(ligne), Texte.nombres(ligne.texte))
        let dit = phrase(lecture.prises[(m ?? n) - 1].texte, sur: ligne.texte)
        guard tranchee || !e.brut && e.genre == .decision && !Controle.remetAPlusTard(dit) else { return nil }
        ligne.renoncement = Controle.renonce(ligne.texte)
        ligne.doute = ligne.doute || !tranchee
        return ligne
    }

    private func tache(_ e: Releve.Element, _ avis: Avis, _ m: Int?) -> Releve.Element? {
        let n = e.preuves[0]
        guard !lecture.estDejaFait(m, n), !Controle.estUnePresence(avis.texte) else { return nil }
        let dit = lecture.prises[(m ?? n) - 1].texte
        let nomme = avis.qui.flatMap { Lecture.collectif.contains(Texte.plat($0)) ? nil : $0 }
        let (qui, appui) = Controle.demandeAChacun(dit) ? (nil, .besoin) : lecture.preneur(
            verifie: nomme, propose: e.qui, constat: avis.constat, sujet: Texte.sujet(avis.texte, sauf: lecture.motsDesNoms), citee: m, preuve: n)
        guard appui != .aucun else { return nil }
        if appui != .engagement, Controle.eventuel(dit), !Controle.resteAPrendre(dit) { return nil }
        // Un travail que personne ne prend doit être dit tel quel, ou trouvé aussi par le parcours.
        if appui == .besoin, !Controle.resteAPrendre(dit), e.brut && !Controle.besoinDUneAction(dit) || Controle.explique(phrase(dit, sur: avis.texte)) { return nil }
        if avis.quand == nil, Controle.estUnePriseDeParole(avis.texte), [m ?? n, n].contains(where: { Controle.donneLaParole(lecture.prises[$0 - 1].texte) }) { return nil }

        var ligne = Releve.Element(genre: .tache, texte: "", preuves: [n], qui: qui, appui: appui)
        (ligne.texte, ligne.doute) = formuler(e, avis, .tache, [n, m ?? n])
        let verifie = lecture.delai(avis.quand, action: ligne.texte, citee: m, preuve: n)
        // Le parcours seul ne suffit pas pour un délai, sauf s'il est dans la phrase même de l'engagement
        // ou s'il répond à « pour quand ? ».
        let delai = verifie ?? lecture.delai(e.quand, action: ligne.texte, citee: m, preuve: n).flatMap { trouve in
            let k = trouve.numero
            return k == n || k == m || k > n && (n..<k).contains { Controle.demandeQuand(lecture.prises[$0 - 1].texte) } ? trouve : nil
        }
        let promis = lecture.prises[(m ?? n) - 1].nom == qui ? Controle.seulDelai(dit) : nil
        ligne.quand = delai?.texte ?? promis
        // « Je réserve l'imprimante. Et j'imprime le socle la semaine du 18. » : le délai de l'autre promesse.
        if let quand = ligne.quand, let datee = Controle.promesses(dit).first(where: { Controle.estMotPourMot(quand, dans: $0) }), !lecture.contient(ligne.texte, datee) { ligne.quand = nil }
        ligne.preuves = uniques([n, m ?? n, delai?.numero ?? n])
        // « Je prends le 25 » : une disponibilité, déjà dans la décision du groupe.
        if e.brut, sujet(ligne).isEmpty { return nil }
        ligne.doute = ligne.doute || appui == .demande || nomme != qui || !e.brut && e.genre == .tache && e.qui != qui
        return ligne
    }

    /// La mieux prouvée des deux formulations, et vrai si même celle-là s'éloigne de ce qui a été dit.
    /// À égalité, le parcours formule mieux que la vérification, qui oublie des détails. Une réplique brute doit être récrite.
    private func formuler(_ e: Releve.Element, _ avis: Avis, _ genre: Releve.Genre, _ preuves: [Int]) -> (String, Bool) {
        // À plus de trois répliques, on parle déjà d'autre chose : la vérification y prend parfois un détail de trop.
        let (source, large) = (lecture.autour(preuves, 3), lecture.autour(preuves, 12))
        func note(_ texte: String) -> Double { Controle.partInconnue(texte, selon: source) + (Controle.tient(texte, selon: source) ? 0 : 1) }
        let lue = !e.brut && !commenceParUnNom(e) && e.genre == genre && Controle.lisible(e.texte) ? e.texte : nil
        let ecrite = Controle.lisible(avis.texte) ? avis.texte : nil
        let choix: String
        if let lue, let ecrite { choix = note(lue) <= note(ecrite) + 0.15 ? lue : ecrite } else { choix = lue ?? ecrite ?? citer(preuves[0]) }
        return (choix, Controle.partInconnue(choix, selon: large) > 0.34 || !Controle.tient(choix, selon: large))
    }

    /// Faute de mieux, ce qui a été dit, tel quel.
    private func citer(_ n: Int) -> String { "« \(Texte.debut(lecture.prises[n - 1].texte, 180)) »" }

    // MARK: Questions ouvertes

    /// Une question n'est ouverte que si quelqu'un avoue ne pas savoir juste après, et si le modèle ne trouve pas de réponse.
    private func jugerQuestions(_ morceau: ClosedRange<Int>) throws -> [Releve.Element] {
        let candidates = lecture.sansReponse(dans: morceau).reduce(into: [(question: Int, texte: String, aveu: Int)]()) { liste, q in
            // Reposée aussitôt avec d'autres mots, c'est la même question.
            let mots = Texte.sujet(q.texte, sauf: lecture.motsDesNoms)
            guard !liste.contains(where: { deja in
                let autres = Texte.sujet(deja.texte, sauf: lecture.motsDesNoms)
                return deja.question == q.question || q.question - deja.aveu <= 3 && 2 * autres.intersection(mots).count >= max(1, min(mots.count, autres.count))
            }) else { return }
            liste.append(q)
        }
        let ecrits = try demander(candidates.map { q in
            // Sans le reste du morceau : le modèle y prenait la réponse à une autre question.
            let fin = q.aveu + 5
            let suites = lecture.suites(de: q.texte, apres: fin, limite: 3).map(lecture.texte)
            return DemandeAuModele(
                consigne: Consignes.lecture(type), entree: Consignes.demandeDeQuestion(q.texte, lecture.texte((q.question - 3)...fin), suites),
                grammaire: Consignes.grammaireDeVerificationDeQuestion, maximum: 240)
        })
        return zip(candidates, ecrits).compactMap { q, ecrit in
            let avis = Avis(ecrit.texte)
            guard ecrit.complet, avis.nature == "sans réponse" else { return nil }
            // Le modèle conclut parfois « sans réponse » juste après avoir recopié la réponse. Après une autre question, c'est à elle qu'on répond.
            if let mots = avis.mots, let r = lecture.retrouver(mots, pres: q.aveu), r > q.question, r != q.aveu, Controle.aveu(lecture.prises[r - 1].texte) == nil,
                !(q.aveu..<max(q.aveu, r)).contains(where: { Texte.phrases(lecture.prises[$0 - 1].texte).contains(where: Controle.poseUneQuestion) }) { return nil }
            let source = lecture.autour([q.question, q.aveu])
            // La question telle qu'elle a été posée ne se trompe pas de point. Celle du modèle ne la remplace que si elle la complète.
            let posee = q.texte.hasSuffix("?") ? q.texte.replacing(/^((Et|Ah|Mais|Bon|Alors|Euh|Au fait|Du coup)\b,? *)+/, with: "") : ""
            let dites = Texte.cles(posee, sauf: lecture.motsDesNoms)
            let sansSujet = Texte.plat(posee).contient(/^(c'est|ca|cela|ils?|elles?)\b/)
            // « On m'a demandé si elle serait versée en décembre » : le modèle écrivait « quand aura-t-on les chiffres ? », une autre question.
            let ecrite = avis["QUESTION"].flatMap { e in
                let autre = !q.texte.hasSuffix("?") && Controle.motInterrogatif(e).map { !Texte.plat(lecture.prises[q.question - 1].texte).contains($0) } ?? false
                return Controle.lisible(e) && !autre && (Controle.interroge(e) || Texte.mots(e).prefix(2) == Texte.mots(posee).prefix(2)) ? e : nil
            }
            // « On est obligé de les garder combien de temps ? » ne dit pas quoi : « combien de temps faut-il garder les tickets ? » le dit.
            let complete = ecrite.flatMap { e in
                let siennes = Texte.cles(e, sauf: lecture.motsDesNoms)
                let precise = Controle.motInterrogatif(posee) == Controle.motInterrogatif(e) && (sansSujet || Controle.motInterrogatif(posee) != nil)
                    && !siennes.isSubset(of: dites) && 2 * siennes.intersection(dites).count >= siennes.count
                return Controle.partInconnue(e, selon: source) <= 0.2 && Controle.tient(e, selon: source) && (dites.isSubset(of: siennes) || precise) ? e : nil
            }
            let texte = complete ?? (dites.count > 1 ? posee.prefix(1).uppercased() + posee.dropFirst() : ecrite ?? citer(q.question))
            return Releve.Element(
                genre: .question, texte: texte, preuves: uniques([q.question, q.aveu]),
                doute: Controle.partInconnue(texte, selon: source) > 0.34 || !Controle.tient(texte, selon: source))
        }
    }
}
