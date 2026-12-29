import Foundation

extension Replique {
    /// Ne pas proposer une personne pour une virgule. Un pictogramme peut en revanche faire partie de la réponse.
    public func selectionAttribuable(_ plage: Range<String.Index>) -> Bool {
        !echo && !plage.isEmpty && texte.indices.contains(plage.lowerBound)
            && (plage.upperBound == texte.endIndex || texte.indices.contains(plage.upperBound))
            && texte[plage].contains { !$0.isWhitespace && !$0.isPunctuation }
    }

    /// Attribuer une sélection continue. Les caractères sont ceux du champ, y compris les espaces et les accents.
    /// Les autres passages gardent leur numéro, même si deux personnes parlent en même temps sur deux pistes.
    public func attribuer(_ selection: Range<String.Index>, a personne: Int, libre: Int, mots: [Mot]) -> [Replique]? {
        guard personne != voix, personne >= 0, selectionAttribuable(selection) else { return nil }
        // Un double-clic dans « Oui ! » sélectionne souvent « Oui » seul. Ne jamais fabriquer une
        // nouvelle réplique avec le point ou les guillemets restants. Les espaces gardent leur place.
        let vide: (Character) -> Bool = { $0.isWhitespace || $0.isPunctuation }
        let gauche = texte[..<selection.lowerBound].allSatisfy(vide)
            ? texte.startIndex : (texte[selection.lowerBound...].firstIndex { !$0.isWhitespace } ?? selection.lowerBound)
        let suite = texte[selection.upperBound...]
        let droite = suite.allSatisfy(vide) ? texte.endIndex
            : (suite.firstIndex { !$0.isWhitespace && !".,!?…:;»”)]".contains($0) } ?? texte.endIndex)
        if gauche == texte.startIndex, droite == texte.endIndex {
            var entiere = self
            entiere.voix = personne
            return [entiere]
        }
        guard fin > debut, debut.isFinite, fin.isFinite, libre > numero, libre < Int.max else { return nil }
        let coupures = [gauche, droite].filter { $0 > texte.startIndex && $0 < texte.endIndex }
        let indices = [texte.startIndex] + coupures + [texte.endIndex]
        let reperees = reperes(coupures, mots)
        let heures = [debut] + (reperees ?? coupures.map {
            debut + (fin - debut) * Double(texte.distance(from: texte.startIndex, to: $0)) / Double(texte.count)
        }) + [fin]
        guard zip(heures, heures.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        return (0..<(indices.count - 1)).map { i in
            fragment(
                indices[i]..<indices[i + 1], numero: i == 0 ? numero : libre + (i - 1),
                voix: indices[i] == gauche ? personne : voix, du: heures[i], au: heures[i + 1], estime: reperees == nil)
        }
    }

    /// N'utiliser les heures des mots que si le texte correspond exactement, en défaisant pour la comparaison
    /// les substitutions du vocabulaire. Une phrase retapée ou une coupe au milieu d'un mot reste une estimation.
    private func reperes(_ coupures: [String.Index], _ mots: [Mot]) -> [Double]? {
        let bruts = mots.filter { debut <= $0.milieu && $0.milieu < fin }
        guard !bruts.isEmpty else { return nil }
        let texteBrut = bruts.map(\.texte).joined(separator: " ")
        var retabli = self
        var decalages = coupures.map { texte.distance(from: texte.startIndex, to: $0) }
        for r in remplacements.reversed() {
            guard let place = place(de: r) else { return nil }
            for (i, limite) in coupures.enumerated() {
                if limite > place.lowerBound && limite < place.upperBound { return nil }
                if limite >= place.upperBound { decalages[i] += r.origine.count - r.mot.count }
            }
            retabli.retablir(r)
        }
        guard texteBrut == retabli.texte.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        var rang = texte.prefix(while: \.isWhitespace).count
        var heures: [Double] = []
        for mot in bruts {
            if decalages.contains(rang) { heures.append(mot.debut) }
            rang += mot.texte.count + 1
        }
        let bornes = [debut] + heures + [fin]
        // Deux mots peuvent commencer au même instant. Le premier, de durée ramenée à zéro,
        // appartiendrait aux deux fragments et pourrait revenir après une suppression.
        guard heures.count == coupures.count, zip(bornes, bornes.dropFirst()).allSatisfy({ $0 < $1 }),
            !bruts.contains(where: { $0.fin <= $0.debut && heures.contains($0.debut) })
        else { return nil }
        return heures
    }
}

extension Transcription {
    /// Une suppression après une coupe approximative ne permet plus de savoir quels mots bruts conserver.
    /// Les fragments qui restent à l'écran font foi pour cette piste.
    public func fragmentsIncomplets(_ piste: Piste) -> [Intervalle] {
        let groupes = Dictionary(grouping: repliques.filter { $0.piste == piste && $0.origineEstimee != nil }, by: \.origineEstimee)
        return groupes.compactMap { plage, parties in
            guard let plage else { return nil }
            if parties.first?.debut != plage.debut || parties.last?.fin != plage.fin { return plage }
            return zip(parties, parties.dropFirst()).allSatisfy { $0.fin == $1.debut } ? nil : plage
        }
    }
}
