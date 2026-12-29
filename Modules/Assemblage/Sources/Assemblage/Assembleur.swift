import Foundation
import Noyau

public struct AssembleurStandard: Assembleur {
    private let dictionnaire: any Dictionnaire
    private let attente: Duration

    public init() { self.init(DictionnaireDuMac(), attente: Vocabulaire.attente) }

    init(_ dictionnaire: any Dictionnaire, attente: Duration) {
        self.dictionnaire = dictionnaire
        self.attente = attente
    }

    public func assembler(_ mots: MotsTranscrits, _ separation: Separation, vocabulaire: [Terme]) -> Transcription {
        let v = Vocabulaire(vocabulaire, dictionnaire, attente: attente)
        return Transcription(repliques: Self.ranger(Piste.allCases.flatMap { Self.repliques($0, 0, mots, separation, v) }))
    }

    public func changer(
        _ transcription: Transcription, _ piste: Piste, variante: Int, _ mots: MotsTranscrits, _ separation: Separation, vocabulaire: [Terme]
    ) -> Transcription {
        let v = Vocabulaire(vocabulaire, dictionnaire, attente: attente)
        var t = transcription
        if piste == .moi { t.varianteMicro = variante } else { t.variante = variante }
        // Une courte suppression laisse moins de 1,2 s entre les mots. Ne surtout pas
        // ressouder le son de part et d'autre de la coupure dans l'aperçu ou la transcription.
        var plages: [Intervalle] = []
        for r in transcription.repliques where r.piste == piste {
            if let fin = plages.last, r.debut <= fin.fin {
                plages[plages.count - 1] = Intervalle(fin.debut, max(r.fin, fin.fin))
            } else {
                plages.append(Intervalle(r.debut, r.fin))
            }
        }
        let refaites = Self.repliques(piste, variante, mots, separation, v, dans: plages)
        t.repliques = Self.ranger(t.repliques.filter { $0.piste != piste } + refaites)
        return t
    }

    // MARK: Voix

    public func reunir(distance: VoixSeparees, micro: VoixSeparees, _ mots: MotsTranscrits, repetitions: [Intervalle]) -> Separation {
        let locaux = micro.variantes.isEmpty ? VoixSeparees.vide.variantes : micro.variantes
        let dits = locaux.map { Self.motsDeLaPiece($0, mots.moi.mots, repetitions) }
        var variantes = zip(locaux, dits).map { $0.gardant($1.keys) }
        let breves = ReponsesBreves(micro, mots: mots.moi.mots, repetitions: repetitions)
        var retenues = Set(dits[0].filter { $0.value >= Seuils.motsDUneVoix }.keys)
        if let principale = dits[0].sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }).first {
            retenues.insert(principale.key)
        }
        // Quand la séparation a perdu ou mal borné une réponse, repartir de la voix principale
        // et des mots réellement prononcés, y compris si la ponctuation déborde sur le silence.
        if retenues.count == 1, dits[0].count <= 2,
            let precise = breves.enIsolantLaReponse(
                variantes[0].gardant(retenues), originale: variantes[0], mots: mots.moi.mots)
        {
            variantes[0] = precise
        } else if retenues.count < dits[0].count {
            retenues.formUnion(breves.confirmees(variantes[0], mots: mots.moi.mots))
            if retenues.count < dits[0].count {
                // L'aperçu pourra encore présenter les voix incertaines.
                variantes.insert(variantes[0].gardant(retenues), at: 0)
            }
        }
        var distantes = distance.variantes
        if let initiale = distantes.first, initiale.nombreDeVoix == 1,
            let precise = ReponsesBreves(distance, mots: mots.autres.mots, repetitions: []).enIsolantLaReponse(initiale)
        {
            distantes[0] = precise
        }
        return Separation(
            variantes: distantes, superpositions: distance.superpositions, micro: variantes,
            // Là où le micro répète le son du Mac, c'est la voix à distance qui se mêle : sa propre piste le signale déjà.
            superpositionsMicro: micro.superpositions.filter { s in !repetitions.contains { $0.debut < s.fin && s.debut < $0.fin } },
            repetitions: repetitions)
    }

    /// Mots de chaque voix entendue dans la pièce. Celle dont la moitié des mots répètent le son du Mac est à distance, et reprise par
    /// le micro. Mesuré : 80 à 100 % de ses mots, contre 0 à 19 % pour une personne de la pièce.
    private static func motsDeLaPiece(_ variante: Variante, _ mots: [Mot], _ repetitions: [Intervalle]) -> [Int: Int] {
        var siens: [Int: Int] = [:], repetes: [Int: Int] = [:]
        for m in mots {
            guard let voix = variante.voix(a: m.milieu) else { continue }
            if repete(m, repetitions) { repetes[voix, default: 0] += 1 } else { siens[voix, default: 0] += 1 }
        }
        return siens.filter { $0.value > repetes[$0.key] ?? 0 }
    }

    private static func repete(_ m: Mot, _ repetitions: [Intervalle]) -> Bool { repetitions.contains { $0.contient(m) } }

    // MARK: Répliques

    /// Une réplique s'arrête quand la voix change, quand l'écho commence ou finit, ou après 1,2 s de silence.
    private static func repliques(
        _ piste: Piste, _ variante: Int, _ mots: MotsTranscrits, _ separation: Separation, _ vocabulaire: Vocabulaire,
        dans plages: [Intervalle]? = nil
    ) -> [Replique] {
        let decoupage = separation.variantes(piste).dropFirst(variante).first
        let repetitions = piste == .moi ? separation.repetitions ?? [] : []
        // Deux pistes sans tour ne doivent jamais partager le même numéro. Seuls les anciens fichiers sans
        // séparation du micro utilisaient systématiquement 0 pour le propriétaire.
        let libre = (separation.numeros.max() ?? 0) + 1
        let inconnue = piste == .autres ? libre : separation.micro == nil ? 0 : libre + (mots.autres.mots.isEmpty ? 0 : 1)
        typealias Place = (mot: Mot, voix: Int, echo: Bool, plage: Int)
        var rang = 0
        let places: [Place] = zip(mots[piste].mots, mots[piste].motsSansDeborder).compactMap { brut, m in
            var garde = m
            if let plages {
                while rang < plages.count, plages[rang].fin <= m.debut { rang += 1 }
                guard rang < plages.count else { return nil }
                let plage = plages[rang]
                guard m.fin >= plage.debut else { return nil }
                garde = Mot(m.texte, max(m.debut, plage.debut), min(m.fin, plage.fin), confiance: m.confiance)
            }
            let echo = repete(m, repetitions)
            // La voix se lit sur le mot entier, comme dans « Qui parle ? ».
            return (garde, echo ? 0 : decoupage?.voix(a: brut.milieu) ?? inconnue, echo, rang)
        }
        return couper(places) {
            $0.voix != $1.voix || $0.echo != $1.echo || $0.plage != $1.plage || $1.mot.debut - $0.mot.fin > 1.2
        }.map { groupe in
            let (texte, remplacements) = vocabulaire.corriger(groupe.map(\.mot.texte))
            return Replique(
                numero: 0, piste: piste, voix: groupe[0].voix, debut: groupe[0].mot.debut, fin: groupe.last!.mot.fin, texte: texte,
                remplacements: remplacements, echo: groupe[0].echo,
                confiance: groupe.reduce(0) { $0 + $1.mot.confiance } / Float(groupe.count))
        }
    }

    private static func ranger(_ repliques: [Replique]) -> [Replique] {
        repliques.sorted { $0.debut < $1.debut }.enumerated().map { i, r in
            // Tout le reste suit, y compris ce que la personne a corrigé à la main.
            var rangee = r
            rangee.numero = i + 1
            return rangee
        }
    }

    private static func couper<T>(_ liste: [T], _ entre: (T, T) -> Bool) -> [[T]] {
        liste.reduce(into: []) { groupes, x in
            if let dernier = groupes.last?.last, !entre(dernier, x) { groupes[groupes.count - 1].append(x) } else { groupes.append([x]) }
        }
    }

    // MARK: Écho

    public func repetitions(_ mots: MotsTranscrits, son: SonPrepare) throws -> [Intervalle] {
        guard !mots.autres.paroles.isEmpty, !mots.moi.mots.isEmpty else { return [] }
        let repetes = try Echo(mots.autres.mots, son).repetes(Self.decouper(mots.moi.mots))
        return zip(Self.decouper(mots.moi.motsSansDeborder), repetes).compactMap { phrase, r in
            r.isEmpty ? nil : Intervalle(phrase[r.lowerBound].debut, phrase[r.upperBound - 1].fin)
        }
    }

    private static func decouper(_ mots: [Mot]) -> [[Mot]] {
        couper(mots) { $1.debut - $0.fin > 0.6 || ".?!".contains($0.texte.last ?? " ") }
    }

    /// Une réponse courte que le son du Mac n'a pas écrite n'existe que dans une répétition : masquée, elle laisserait une question sans
    /// réponse. Rien ne s'ajoute au milieu d'une phrase écrite : à cet endroit, c'est elle que le micro a mal entendue.
    public func completer(_ mots: MotsTranscrits, repetitions: [Intervalle]) -> MotsTranscrits {
        guard !repetitions.isEmpty else { return mots }
        let retard = Self.retards(mots, repetitions), ecrites = Self.decouper(mots.autres.mots)
        let oublies = repetitions.flatMap { r -> [Mot] in
            let dits = mots.moi.mots.filter(r.contient)
            guard let premier = dits.first, let dernier = dits.last, let retard = retard(r.debut) else { return [] }
            // Un dixième de seconde : la fin d'un mot est souvent étirée sur le début du suivant.
            let ecrite = ecrites.contains { min(dernier.fin - retard, $0.last!.fin) - max(premier.debut - retard, $0[0].debut) > 0.1 }
            return ecrite ? [] : dits.map { Mot($0.texte, max(0, $0.debut - retard), max(0, $0.fin - retard), confiance: $0.confiance) }
        }
        return MotsTranscrits(
            moi: mots.moi,
            autres: PisteTranscrite(mots: (mots.autres.mots + oublies).sorted { $0.debut < $1.debut }, paroles: mots.autres.paroles))
    }

    /// Retard de l'écho à un instant : celui de la répétition la plus proche. Il se lit dans les mots écrits des deux côtés, celui sur
    /// lequel trois mots au moins s'accordent.
    private static func retards(_ mots: MotsTranscrits, _ repetitions: [Intervalle]) -> (Double) -> Double? {
        let connus = repetitions.compactMap { r -> (debut: Double, retard: Double)? in
            let dits = mots.moi.mots.filter(r.contient)
            let ecarts = dits.flatMap { m in mots.autres.mots.filter { $0.texte == m.texte }.map { m.debut - $0.debut } }
                .filter { -0.2 < $0 && $0 <= Seuils.retardEcho.upperBound }
            let accords = ecarts.map { e in ecarts.filter { abs($0 - e) < 0.15 }.sorted() }
            guard let meilleur = accords.max(by: { $0.count < $1.count }), meilleur.count >= 3 else { return nil }
            return (r.debut, max(0, meilleur[meilleur.count / 2]))
        }
        return { instant in connus.min { abs($0.debut - instant) < abs($1.debut - instant) }?.retard }
    }

    // MARK: Contrôle

    public func controler(_ mots: MotsTranscrits, _ separation: Separation, _ transcription: Transcription) -> Controle {
        var points: [Controle.ARelire] = []
        for piste in Piste.allCases {
            let t = mots[piste]
            for p in Self.passages(t.paroles) {
                let siens = t.mots.filter(p.contient)
                let paroles = t.paroles.filter { p.debut <= $0.debut && $0.fin <= p.fin }
                guard !siens.isEmpty else {
                    if paroles.reduce(0, { $0 + $1.duree }) >= Seuils.parolesSansTexte { points.append(.init(piste, p, .sansTexte)) }
                    continue
                }
                if siens.reduce(0, { $0 + $1.confiance }) / Float(siens.count) < Seuils.confianceMinimale {
                    points.append(.init(piste, p, .peuSur))
                }
                points += paroles.flatMap { Self.trous($0, siens) }.map { .init(piste, $0, .sansTexte) }
            }
        }
        points += Self.parDessus(mots, separation.repetitions ?? []).map { .init(.moi, $0, .peuSur) }
        points += Piste.allCases.flatMap { piste in separation.superpositions(piste).map { .init(piste, $0, .voixMelees) } }
        return Controle(
            parole: Piste.allCases.flatMap { mots[$0].paroles }.reduce(0) { $0 + $1.duree },
            aRelire: points.sorted { $0.passage.debut < $1.passage.debut }, pistesVides: Piste.allCases.filter { mots[$0].paroles.isEmpty },
            voix: transcription.voix.count { $0 > 0 })
    }

    /// Ce qui est dit par-dessus la visio, sans casque : gardé, mais l'écho s'y mêle et la confiance ne le voit pas toujours.
    private static func parDessus(_ mots: MotsTranscrits, _ repetitions: [Intervalle]) -> [Intervalle] {
        guard !repetitions.isEmpty else { return [] }
        let retard = retards(mots, repetitions)
        let siennes = decouper(mots.moi.motsSansDeborder).filter { !repete($0[0], repetitions) }
        return siennes.map { Intervalle($0[0].debut, $0.last!.fin) }.filter { p in
            let r = retard(p.debut) ?? 0
            return mots.autres.mots.reduce(0) { $0 + max(0, min(p.fin, $1.fin + r) - max(p.debut, $1.debut + r)) } > 0.5
        }
    }

    /// Parole où aucun mot ne commence. Le début seul compte : la fin du dernier mot avant un oubli est étirée.
    private static func trous(_ parole: Intervalle, _ mots: [Mot]) -> [Intervalle] {
        let bornes = [parole.debut] + mots.map(\.debut).filter { parole.debut < $0 && $0 < parole.fin } + [parole.fin]
        return zip(bornes, bornes.dropFirst()).map { Intervalle($0, $1) }.filter { $0.duree >= Seuils.parolesSansTexte }
    }

    /// Regroupe la parole en passages d'environ 30 s, silences compris.
    static func passages(_ paroles: [Intervalle]) -> [Intervalle] {
        var (sortie, duree): ([Intervalle], Double) = ([], .infinity)
        for q in paroles {
            if duree + q.duree > Seuils.passageControle {
                sortie.append(q)
                duree = q.duree
            } else {
                sortie[sortie.count - 1] = Intervalle(sortie.last!.debut, q.fin)
                duree += q.duree
            }
        }
        return sortie
    }
}

private extension Variante {
    /// Les mots des voix retirées iront à la plus proche de celles qui restent.
    func gardant(_ voix: some Collection<Int>) -> Variante {
        Variante(tours: tours.filter { voix.contains($0.voix) }, extraits: extraits.filter { voix.contains($0.key) })
    }
}
