import Foundation
import Noyau

/// Une ligne de l'onglet Transcription, dans l'ordre du temps.
package enum Element: Identifiable, Equatable {
    case parole(Replique)
    case incident(Int, Incident)
    /// Parole entendue, aucun mot écrit, et aucune prise de parole où le signaler.
    case sansTexte(Controle.ARelire)

    package var id: String {
        switch self {
        case .parole(let r): "parole \(r.numero)"
        case .incident(let rang, _): "incident \(rang)"
        case .sansTexte(let a): "vide \(a.piste.rawValue) \(a.passage.debut)"
        }
    }

    var position: Double {
        switch self {
        case .parole(let r): r.debut
        case .incident(_, let i): i.position
        case .sansTexte(let a): a.passage.debut
        }
    }
}

extension Lecture {
    package var elements: [Element] {
        guard let transcription else { return [] }
        let paroles = avecEchos ? transcription.repliques : transcription.visibles
        let vides = (reunion.controle?.aRelire ?? []).filter { a in
            a.raison == .sansTexte
                && !paroles.contains { $0.piste == a.piste && $0.debut < a.passage.fin && a.passage.debut < $0.fin }
        }
        return (paroles.map(Element.parole) + vides.map(Element.sansTexte)
            + reunion.incidents.enumerated().filter { aSignaler($0.element) }.map { Element.incident($0.offset, $0.element) })
            .sorted { $0.position < $1.position }
    }

    /// Les premières versions notaient tout silence du son du Mac, même de quelques secondes et sans personne à distance.
    private func aSignaler(_ i: Incident) -> Bool {
        guard i.genre == .pisteMuette(.autres) else { return true }
        let aDistance = reunion.visio == true || transcription?.repliques.contains { $0.piste == .autres } == true
        return aDistance && (i.fin.map { $0.timeIntervalSince(i.debut) >= Seuils.visioMuette } ?? true)
    }

    var echos: Int { transcription.map { $0.repliques.count - $0.visibles.count } ?? 0 }

    private func raisons(_ r: Replique) -> Set<Controle.Raison> {
        (reunion.controle?.raisons(r) ?? []).subtracting(marquees.contains(r.numero) ? [] : [.peuSur])
    }

    func signalements(_ r: Replique) -> [String] {
        let raisons = raisons(r)
        let phrases: [(Controle.Raison, String)] = [
            (.sansTexte, "Des paroles ont été entendues ici sans être écrites."),
            (.peuSur, "Passage peu sûr : des mots peuvent être faux."),
            (.voixMelees, "Deux personnes parlent en même temps : des mots peuvent manquer."),
        ]
        return phrases.filter { raisons.contains($0.0) }.map(\.1)
    }

    var comparaisonParticipants: String? {
        guard let prevus = reunion.participantsPrevus, prevus > 0, transcription != nil else { return nil }
        let effectif = participants.count
        let attendus = Phrases.compter(prevus, "participant prévu", "participants prévus")
        let releves = Phrases.compter(effectif, "personne dans la transcription", "personnes dans la transcription")
        let aide = effectif < prevus ? " Une personne silencieuse peut manquer." :
            effectif > prevus ? " Vérifiez si des voix sont à regrouper." : ""
        return "\(attendus), \(releves)." + aide
    }

    /// Une ancienne voix 0 a déjà son nom.
    package var voixSansNom: Int {
        (transcription?.voix ?? []).filter { $0 != 0 && (reunion.noms[$0] ?? "").estVide }.count
    }

    /// Un autre découpage distingue plus de voix, et rien n'est encore validé.
    var peutChercherQuelquun: Bool {
        guard reunion.nomsReglesLe == nil, presence.mots, let separation, let transcription else { return false }
        return !separation.pistesARedecouper(transcription).isEmpty
    }

    /// Toute la réunion est sous le nom du propriétaire du Mac, et il n'a pas encore confirmé qu'il était seul.
    var uneSeuleVoix: Bool { reunion.nomsReglesLe == nil && transcription?.voix == [0] }

    /// Plusieurs personnes devant le même micro : les paroles de l'une se retrouvent parfois sous le nom d'une autre. Mesuré autour
    /// d'une table : 8 % du temps de parole à quatre, 26 % à cinq.
    var unNomPeutEtreFaux: Bool {
        etiquettes.participants((transcription?.visibles ?? []).filter { $0.piste == .moi }.map(\.voix)).count > 1
    }

    /// Passage suivant ou précédent, pour les flèches du clavier.
    package func deplacer(_ sens: Int) {
        guard let visibles = transcription?.visibles, !visibles.isEmpty else { return }
        let actuel = contexte.aiguillage.instant.flatMap { passage(a: $0) }
        let rang = actuel.flatMap { a in visibles.firstIndex { $0.numero == a.numero } }.map { $0 + sens } ?? 0
        if visibles.indices.contains(rang) { contexte.aiguillage.instant = visibles[rang].debut }
    }

    func son(_ piste: Piste, _ passage: Intervalle) -> LecteurDeSon.Extrait? {
        guard ecoutables.contains(piste) else { return nil }
        return LecteurDeSon.Extrait(url: contexte.rangement.dossier(id).url(.prepare(piste)), passage: passage)
    }

    /// Une parole s'écoute quand il y a une raison de le faire. Celle qui joue garde toujours de quoi l'arrêter.
    func son(_ r: Replique, ouverte: Bool) -> LecteurDeSon.Extrait? {
        let extrait = son(r.piste, Intervalle(r.debut, r.fin))
        // Pendant la correction, tout s'écoute : le signalement, lui, part à la première lettre tapée.
        // Pas pendant une visio : le même avertissement se répéterait sous chaque ligne.
        let correction = enCorrection && !contexte.seance.visioEnCours
        return correction || ouverte || !raisons(r).isEmpty || lecteur.enCours == extrait ? extrait : nil
    }

    /// Ce qu'il faut savoir avant d'écouter, ou pourquoi rien ne s'entend.
    func avisDEcoute(_ son: LecteurDeSon.Extrait?) -> [String] {
        guard let son else { return [] }
        if lecteur.illisible == son { return ["Ce passage ne peut pas être lu."] }
        return contexte.seance.visioEnCours ? [Phrases.ecouteADistance] : []
    }

    // MARK: Corriger la transcription

    package func corriger(replique numero: Int, _ texte: String) {
        corriger { (t: inout Transcription) in
            if let rang = t.repliques.firstIndex(where: { $0.numero == numero }) { t.repliques[rang].corriger(texte) }
        }
    }

    /// `partout` : tous les passages de la même personne, même si elle porte deux numéros.
    package func attribuer(_ r: Replique, a voix: Int, partout: Bool, annulation: UndoManager?) {
        guard !r.echo, transcription?.repliques.contains(r) == true else { return }
        let nom = etiquettes.nom(r.voix)
        let concernees = (transcription?.visibles ?? []).filter { partout ? etiquettes.nom($0.voix) == nom : $0.numero == r.numero }
        attribuer(Dictionary(uniqueKeysWithValues: concernees.map { ($0.numero, voix) }), annulation: annulation)
    }

    /// Repart toujours du passage affiché. Une frappe ou un autre découpage entre la sélection
    /// et le choix de l'auteur rend la commande caduque.
    package func attribuer(_ r: Replique, selection: Range<String.Index>, a voix: Int, annulation: UndoManager?) {
        guard let t = transcription, t.repliques.contains(r), presence.transcription, catalogue[id] != nil,
            let dernier = t.repliques.map(\.numero).max(), dernier < Int.max - 1
        else { return }
        let mots = presence.mots ? (try? contexte.rangement.mots(id))?[r.piste].motsSansDeborder ?? [] : []
        guard let parties = r.attribuer(selection, a: voix, libre: dernier + 1, mots: mots) else { return }
        if parties.count == 1 { return attribuer(r, a: voix, partout: false, annulation: annulation) }
        remplacer([r], par: parties, annulation: annulation)
    }

    /// Une annulation porte uniquement sur les fragments tels qu'ils ont été laissés.
    /// Elle ne fait revenir ni un passage effacé ni un texte retouché entre-temps.
    private func remplacer(_ sources: [Replique], par suite: [Replique], annulation: UndoManager?) {
        let anciens = Set(sources.map(\.numero)), nouveaux = Set(suite.map(\.numero))
        guard let actuel = transcription, presence.transcription, catalogue[id] != nil,
            actuel.repliques.filter({ anciens.contains($0.numero) }) == sources,
            !actuel.repliques.contains(where: { !anciens.contains($0.numero) && nouveaux.contains($0.numero) })
        else { return }
        lecteur.arreter()
        corriger { (t: inout Transcription) in
            guard let rang = t.repliques.firstIndex(where: { anciens.contains($0.numero) }) else { return }
            t.repliques.removeAll { anciens.contains($0.numero) }
            t.repliques.insert(contentsOf: suite, at: rang)
            t.repliques.sort { $0.debut < $1.debut }
        }
        releverLesVoix()
        let variantes = Piste.allCases.map(actuel.variante)
        surAnnulation(annulation) { lecture, gestionnaire in
            guard let t = lecture.transcription, Piste.allCases.map(t.variante) == variantes else { return }
            lecture.remplacer(suite, par: sources, annulation: gestionnaire)
        }
    }

    /// Numéro de la prise de parole, puis de la voix. L'annulation ne touche pas au texte, peut-être corrigé depuis.
    private func attribuer(_ voix: [Int: Int], annulation: UndoManager?) {
        guard let avant = transcription else { return }
        corriger { (t: inout Transcription) in
            for rang in t.repliques.indices { t.repliques[rang].voix = voix[t.repliques[rang].numero] ?? t.repliques[rang].voix }
        }
        releverLesVoix()
        let anciennes = Dictionary(
            uniqueKeysWithValues: avant.repliques.filter { voix[$0.numero] != nil }.map { ($0.numero, $0) })
        let variantes = Piste.allCases.map(avant.variante)
        surAnnulation(annulation) { lecture, gestionnaire in
            guard let t = lecture.transcription, Piste.allCases.map(t.variante) == variantes else { return }
            // Un numéro supprimé peut être repris par une nouvelle sélection. La piste et les
            // bornes identifient le passage même si l'on a corrigé son texte entre-temps.
            var retours: [Int: Int] = [:]
            for r in t.visibles {
                guard let ancien = anciennes[r.numero], ancien.piste == r.piste,
                    ancien.debut == r.debut, ancien.fin == r.fin, voix[r.numero] == r.voix else { continue }
                retours[r.numero] = ancien.voix
            }
            if !retours.isEmpty { lecture.attribuer(retours, annulation: gestionnaire) }
        }
    }

    /// Numéro libre pour une personne que le découpage n'a pas distinguée. Ceux des autres découpages restent réservés.
    package var voixNouvelle: Int {
        (voix + (separation?.numeros ?? [])).reduce(0, max) + 1
    }

    package func retablir(_ remplacement: Remplacement, dans r: Replique, annulation: UndoManager?) {
        var corrigee = r
        corrigee.retablir(remplacement)
        remplacer(r, par: corrigee, annulation: annulation)
    }

    /// Sans effet si cette parole a changé entre-temps.
    private func remplacer(_ ancienne: Replique, par nouvelle: Replique, annulation: UndoManager?) {
        guard let rang = transcription?.repliques.firstIndex(of: ancienne) else { return }
        corriger { (t: inout Transcription) in t.repliques[rang] = nouvelle }
        surAnnulation(annulation) { $0.remplacer(nouvelle, par: ancienne, annulation: $1) }
    }

    /// Les répétitions masquées qui redisent ce passage partent avec lui, comme ses mots bruts et les extraits de voix. Dans le doute,
    /// une répétition part : elle ne fait que redire. Le dernier passage visible emporte celles qui restent.
    package func supprimer(_ r: Replique) {
        lecteur.arreter()
        let retard = r.piste == .autres ? Seuils.retardEcho.upperBound : 0
        corriger { (t: inout Transcription) in
            t.repliques.removeAll { $0.numero == r.numero || ($0.echo && $0.debut < r.fin + retard && r.debut < $0.fin) }
            if t.visibles.isEmpty { t.repliques = [] }
        }
        catalogue.oublierLesParoles(id)
    }
}

extension Incident {
    var phrase: String {
        switch genre {
        case .veille: "Pas d'enregistrement \(moment) : le Mac était en veille."
        case .coupure where fin == nil: "L'enregistrement s'est interrompu ici."
        case .coupure: "Pas d'enregistrement \(moment) : l'enregistrement a été coupé."
        case .micro(let nom): "Changement de micro : \(nom)"
        case .microAbsent: "Plus aucun micro \(moment) : les voix autour du Mac n'ont pas été enregistrées."
        case .pisteMuette(.moi): "Aucun son reçu du micro \(moment)."
        case .pisteMuette(.autres): "Aucun son reçu des participants à distance \(moment)."
        case .rappel: "Une personne est arrivée. Elle a été prévenue à \(Horaire.heure(debut))."
        case .autreVisio: "Une réunion à distance a commencé. Tout le monde a été prévenu à \(Horaire.heure(debut))."
        }
    }

    /// « de 14:12 à 14:20 », « vers 14:12 » dans la même minute, « à partir de 14:12 » sans fin.
    private var moment: String {
        let de = Horaire.heure(debut)
        guard let a = fin.map(Horaire.heure) else { return "à partir de \(de)" }
        return a == de ? "vers \(de)" : "de \(de) à \(a)"
    }
}
