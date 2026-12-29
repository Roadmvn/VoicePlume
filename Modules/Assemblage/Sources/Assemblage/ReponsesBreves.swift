import Noyau

/// Une courte intervention peut être visible dans les fenêtres de segmentation puis disparaître
/// lors du regroupement par voix. Les pauses seules ne constituent jamais un indice de changement.
struct ReponsesBreves {
    private struct Reponse {
        let passage: Intervalle
        let debut: Double
        let fin: Double
        let mots: Range<Int>
    }

    private var reponses: [Reponse] = []

    init(_ voix: VoixSeparees, mots: [Mot], repetitions: [Intervalle]) {
        guard !voix.reponsesBreves.isEmpty, mots.count >= 3 else { return }
        let bornes = PisteTranscrite(mots: mots, paroles: []).motsSansDeborder
        var i = 0
        for p in voix.reponsesBreves {
            guard p.debut >= 0, (0.32...4.5).contains(p.duree),
                !repetitions.contains(where: { $0.debut < p.fin && p.debut < $0.fin }),
                !voix.superpositions.contains(where: { $0.debut < p.fin && p.debut < $0.fin })
            else { continue }
            while i < mots.count && bornes[i].milieu < p.debut - 0.08 { i += 1 }
            var premier = i
            while i < mots.count && bornes[i].milieu <= p.fin + 0.08 { i += 1 }
            // Un point ou un point d'interrogation isolé reste avec la question.
            while premier < i && !Self.estUnMot(mots[premier]) { premier += 1 }
            guard premier > 0, premier < i else { continue }
            while i < mots.count && !Self.estUnMot(mots[i]) && mots[i].debut < p.fin + 0.25 { i += 1 }
            // Le contexte autour de la réponse doit venir de la même piste. Un écho
            // du son du Mac avant ou après une réponse locale n'est pas une autre personne dans la pièce.
            guard i < mots.count,
                let gauche = mots[..<premier].lastIndex(where: Self.estUnMot),
                let droite = mots[i...].firstIndex(where: Self.estUnMot),
                mots[premier..<i].contains(where: { $0.confiance >= 0.5 && Self.estUnMot($0) }),
                p.debut - bornes[gauche].fin < 2.5, bornes[droite].debut - p.fin < 2.5,
                !repetitions.contains(where: { $0.debut < bornes[droite].fin && bornes[gauche].debut < $0.fin })
            else { continue }
            // Le modèle peut étirer la fin de la question jusque dans la réponse.
            // Le regroupement utilise le milieu brut. Une frontière ambiguë reste à vérifier manuellement.
            guard mots[gauche].milieu < p.debut - 0.08,
                (premier..<i).allSatisfy({ !Self.estUnMot(mots[$0]) || mots[$0].milieu <= p.fin + 0.08 }),
                (gauche..<i).allSatisfy({ mots[$0].milieu <= mots[$0 + 1].milieu })
            else { continue }
            let debut = (mots[premier - 1].milieu + mots[premier].milieu) / 2
            let fin = (mots[i - 1].milieu + mots[i].milieu) / 2
            guard debut < fin, mots[premier].milieu > debut, mots[i].milieu > fin else { continue }
            reponses.append(Reponse(passage: p, debut: debut, fin: fin, mots: premier..<i))
        }
    }

    private static func estUnMot(_ m: Mot) -> Bool { m.texte.contains { $0.isLetter || $0.isNumber } }

    /// Une voix déjà séparée mais sous le seuil de mots doit être confirmée par ses deux voisins.
    func confirmees(_ variante: Variante, mots: [Mot]) -> Set<Int> {
        guard variante.nombreDeVoix > 1 else { return [] }
        var confirmees: Set<Int> = []
        var couverts = Set<Int>()
        for r in reponses {
            guard let avant = variante.voix(a: mots[r.mots.lowerBound - 1].milieu),
                variante.voix(a: mots[r.mots.upperBound].milieu) == avant,
                let autre = variante.voix(a: mots[r.mots.lowerBound].milieu), autre != avant,
                mots[r.mots].allSatisfy({ variante.voix(a: $0.milieu) == autre })
            else { continue }
            confirmees.insert(autre)
            couverts.formUnion(r.mots)
        }
        // Ne pas rattacher une intervention non corroborée à une autre sur la seule foi d'un groupe court.
        guard !confirmees.isEmpty else { return [] }
        for (i, mot) in mots.enumerated() where !couverts.contains(i) && Self.estUnMot(mot) {
            if let voix = variante.voix(a: mot.milieu) { confirmees.remove(voix) }
        }
        return confirmees
    }

    /// Une seule voix restante, une réponse corroborée. Plusieurs réponses isolées pourraient
    /// appartenir à des personnes différentes : ne pas leur donner arbitrairement la même identité.
    func enIsolantLaReponse(_ v: Variante, originale: Variante? = nil, mots: [Mot] = []) -> Variante? {
        guard reponses.count == 1, let r = reponses.first,
            v.nombreDeVoix == 1, let principale = v.tours.first?.voix
        else { return nil }
        // Si un autre passage a déjà sa propre voix, le réduire à la voix principale
        // effacerait une possibilité de séparation que la personne peut vouloir écouter.
        if let originale, originale.nombreDeVoix > 1 {
            for (i, mot) in mots.enumerated() where !r.mots.contains(i) && Self.estUnMot(mot) {
                guard originale.voix(a: mot.milieu) == principale else { return nil }
            }
        }
        var avant = v.tours.filter { $0.debut < r.debut }
        var apres = v.tours.filter { $0.fin > r.fin }
        guard let gauche = avant.popLast(), let droite = apres.first else { return nil }
        let autre = principale + 1
        avant.append(Tour(voix: principale, gauche.debut, r.debut))
        avant.append(Tour(voix: autre, r.debut, r.fin))
        apres[0] = Tour(voix: principale, r.fin, droite.fin)
        // Le premier extrait ne doit pas faire entendre la nouvelle voix. Ne jamais l'allonger :
        // la sélection d'origine évite déjà les répétitions de la piste à distance.
        var extraits = [autre: r.passage]
        if let extrait = v.extraits[principale] {
            let parties = [Intervalle(extrait.debut, min(extrait.fin, r.passage.debut)),
                Intervalle(max(extrait.debut, r.passage.fin), extrait.fin)]
            if let meilleur = parties.max(by: { $0.duree < $1.duree }), meilleur.duree >= 0.3 {
                extraits[principale] = meilleur
            }
        }
        return Variante(tours: avant + apres, extraits: extraits)
    }
}
