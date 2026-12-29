import Foundation
import Noyau

/// Les demandes faites au modèle pour une réunion, et la lecture de ses réponses.
struct Etape {
    let lecture: Lecture
    let type: ModeleCompteRendu
    let modele: any ModeleDeLangue

    func demander(
        _ demandes: [DemandeAuModele], _ avancement: Avancement = { _ in }, finie: (Int, EcritDuModele) throws -> Void = { _, _ in }
    ) throws -> [EcritDuModele] {
        try modele.ecrire(demandes, avancement, finie: finie)
    }

    // MARK: Parcours

    func demandeDeParcours(_ numeros: ClosedRange<Int>) -> DemandeAuModele {
        DemandeAuModele(
            consigne: Consignes.lecture(type), entree: autour(numeros) + Consignes.demandeDeParcours(numeros, lecture.noms),
            grammaire: Consignes.grammaireDeParcours(numeros, lecture.noms), maximum: 1400)
    }

    /// Lit les morceaux sujet par sujet. `garder` reçoit chaque morceau dès qu'il est fini.
    func parcourir(_ morceaux: [Int: ClosedRange<Int>], _ avancement: Avancement, garder: (Int, Releve) throws -> Void) throws {
        var releves = morceaux.mapValues { _ in Releve() }
        /// Passages de chaque morceau encore à lire.
        var attendus = morceaux.mapValues { _ in 1 }
        var restes = morceaux.sorted { $0.key < $1.key }.map { (rang: $0.key, numeros: $0.value) }
        while !restes.isEmpty {
            var suivants: [(rang: Int, numeros: ClosedRange<Int>)] = []
            _ = try demander(restes.map { demandeDeParcours($0.numeros) }, avancement) { i, ecrit in
                let (rang, numeros) = restes[i]
                let (debut, fin) = (numeros.lowerBound, numeros.upperBound)
                let avant = suivants.count
                // Coupée parce qu'elle répétait une ligne, la réponse est bonne jusque-là. Coupée parce que trop longue, son dernier
                // sujet est peut-être faux : il est relu avec la suite.
                let lignes = ecrit.texte.split(separator: "\n")
                let bonne = ecrit.complet || lignes.last.map(lignes.dropLast().contains) ?? false
                let texte = bonne ? ecrit.texte : String(ecrit.texte[..<(ecrit.texte.range(of: "\nSUJET ", options: .backwards)?.lowerBound ?? ecrit.texte.startIndex)])
                let lu = Releve(reponse: texte, numeros)
                releves[rang]!.ajouter(lu)
                if let dernier = lu.parties.last?.fin {
                    if dernier < fin, lecture.texte((dernier + 1)...fin).split(separator: " ").count > 60 {
                        suivants.append((rang, (dernier + 1)...fin))
                    }
                } else if numeros.count > 8 {
                    let milieu = debut + numeros.count / 2
                    suivants += [(rang, debut...(milieu - 1)), (rang, milieu...fin)]
                } else {
                    releves[rang]!.ajouter(.illisible(numeros))
                }
                attendus[rang]! += suivants.count - avant - 1
                if attendus[rang] == 0 { try garder(rang, releves[rang]!) }
            }
            restes = suivants
        }
    }

    /// Le morceau et la façon de juger une ligne : lus une fois, gardés en mémoire pour toutes les lignes du morceau.
    func socle(_ morceau: ClosedRange<Int>) -> String { autour(morceau) + Consignes.verification }

    /// Quelques répliques avant et après, pour ne pas couper un échange en deux.
    func autour(_ numeros: ClosedRange<Int>) -> String {
        lecture.texte((numeros.lowerBound - 6)...(numeros.upperBound + 4)) + "\n\n"
    }

    // MARK: Résumés

    /// Fait récrire les résumés qui citent un nombre, une date ou un nom jamais dit dans ce passage, ou qui donnent un travail
    /// à la mauvaise personne. Ce qui reste faux après cela est retiré ; si rien ne reste, les lignes prouvées du passage le résument.
    func relireResumes(_ parties: [Releve.Partie], _ lignes: [Releve.Element], _ morceau: ClosedRange<Int>) throws -> [Releve.Partie] {
        func fautes(_ partie: Releve.Partie) -> [(phrase: String, faute: String)] {
            let source = lecture.dit((partie.debut - 4)...(partie.fin + 4))
            let taches = lignes.filter { $0.genre == .tache && $0.qui != nil && !$0.doute && (partie.debut...partie.fin).contains($0.preuves[0]) }
            let avoue = lecture.prises[(partie.debut - 1)..<min(partie.fin + 2, lecture.prises.count)].contains { Controle.aveu($0.texte) != nil }
            let phrases = Texte.phrases(partie.texte)
            guard !phrases.isEmpty else { return [("", "résumé vide")] }
            return phrases.compactMap { phrase in
                guard Controle.lisible(phrase) else { return (phrase, "phrase illisible") }
                if !avoue, Controle.ditSansReponse(phrase) { return (phrase, "personne n'a dit ne pas savoir") }
                let inventions = Controle.inventions(phrase, selon: source)
                if !inventions.isEmpty {
                    let dits = Texte.nombres(source).compactMap(Int.init).filter { $0 > 9 }.sorted().map(String.init).joined(separator: ", ")
                    let rappel = inventions.contains { $0.first!.isNumber } && !dits.isEmpty ? ". Nombres dits : \(dits)" : ""
                    return (phrase, "\(inventions.joined(separator: ", ")) : jamais dit dans ce passage\(rappel)")
                }
                let cites = lecture.noms.filter { Controle.estMotPourMot($0, dans: phrase) }
                guard cites.count == 1, let tache = taches.first(where: { t in
                    t.qui != cites[0] && sujet(t).intersection(Texte.sujet(phrase, sauf: lecture.motsDesNoms)).count > 1
                }) else { return nil }
                return (phrase, "c'est \(tache.qui!) qui doit : \(tache.texte)")
            }
        }
        let rates = parties.indices.filter { !fautes(parties[$0]).isEmpty }
        let seconds = try demander(rates.map { i in
            DemandeAuModele(
                consigne: Consignes.lecture(type), socle: socle(morceau), entree: Consignes.demandeDeResume(parties[i], fautes(parties[i]).map(\.faute)),
                grammaire: Consignes.grammaireDuResumeDUnSujet, maximum: 160)
        })
        var relues = parties
        for (i, second) in zip(rates, seconds) {
            func garder(_ texte: String) -> String {
                var partie = parties[i]
                partie.texte = texte
                let faux = Set(fautes(partie).map(\.phrase))
                return Controle.retirer(de: texte, faux.contains)
            }
            let corrige = second.complet ? garder(Avis(second.texte)["RESUME"] ?? "") : ""
            relues[i].texte = [corrige, garder(parties[i].texte)].first { Texte.mots($0).count > 4 } ?? resumer(parties[i], par: lignes)
        }
        return relues
    }

    private func resumer(_ partie: Releve.Partie, par lignes: [Releve.Element]) -> String {
        let dites = lignes.filter { !$0.renoncement && (partie.debut...partie.fin).contains($0.preuves[0]) }
        return dites.isEmpty ? Releve.nonResume : dites.map { "\($0.genre == .decision ? "Décision" : "À faire") : \($0.texte)." }.joined(separator: " ")
    }

    func sujet(_ e: Releve.Element) -> Set<String> { Texte.sujet(e.texte, sauf: lecture.motsDesNoms) }

    /// La phrase redit ce choix : la moitié de ses mots, et ses chiffres et ses dates s'il en a.
    private func reprend(_ phrase: String, _ choix: Releve.Element) -> Bool {
        let communs = 2 * sujet(choix).intersection(Texte.sujet(phrase, sauf: lecture.motsDesNoms)).count
        let reperes = Texte.nombres(choix.texte).union(Texte.dates(choix.texte))
        let dits = Texte.nombres(phrase).union(Texte.dates(phrase))
        return reperes.isEmpty || !reperes.isSubset(of: dits) ? communs > sujet(choix).count : communs >= sujet(choix).count
    }

    // MARK: Résumé court

    /// Une réunion presque vide n'est pas résumée une seconde fois : le modèle y ajoute une cause et une suite.
    /// Un choix douteux y est donné comme tel : une phrase qui le présente comme acquis est retirée.
    func resumer(_ parties: [Releve.Partie], _ elements: [Releve.Element]) throws -> String {
        let abordes = parties.isEmpty ? elements.map(\.texte) : parties.map(\.titre)
        guard !abordes.isEmpty else { return "Aucun sujet précis n'a été relevé dans cette réunion." }
        if parties.count < 3, elements.isEmpty { return parties.map(\.texte).joined(separator: " ") }
        let douteuses = elements.filter { $0.genre == .decision && $0.doute }
        func ligne(_ e: Releve.Element) -> String { [e.texte, e.qui, e.quand].compactMap { $0 }.joined(separator: ", ") }
        func liste(_ titre: String, _ lignes: [String]) -> String {
            lignes.isEmpty ? "" : "\(titre) :\n" + lignes.map { "- \($0)\n" }.joined()
        }
        let lignes = liste("Décisions", elements.filter { $0.genre == .decision && !$0.doute }.map(ligne))
            + liste("À confirmer", douteuses.map(ligne))
            + liste("Tâches", elements.filter { $0.genre == .tache && !$0.doute }.map(ligne))
        var notes = liste("Sujets", parties.filter { $0.texte != Releve.nonResume }.map { "\($0.titre) : \($0.texte)" }) + lignes
        // Trois octets par token au moins : les notes prennent moins de la moitié du contexte.
        let place = modele.contexte * 3 / 2
        if notes.utf8.count > place { notes = Texte.debut(liste("Sujets", parties.map(\.titre)) + lignes, place) }
        let ecrit = try demander([DemandeAuModele(
            consigne: Consignes.resume(type), entree: "\(notes)\nÉcris le résumé court.", grammaire: Consignes.grammaireDeResume,
            maximum: 300)])[0]
        // La dernière phrase d'une réponse coupée est restée en route.
        let texte = ecrit.complet ? ecrit.texte : Texte.phrases(ecrit.texte).dropLast().joined(separator: " ")
        let resume = Controle.retirer(de: texte) { phrase in
            !Controle.lisible(phrase) || !Controle.tient(phrase, selon: notes) || !Controle.ditIncertain(phrase) && douteuses.contains { reprend(phrase, $0) }
        }
        return resume.isEmpty ? "Sujets abordés : \(abordes.prefix(8).joined(separator: ", "))." : resume
    }
}
