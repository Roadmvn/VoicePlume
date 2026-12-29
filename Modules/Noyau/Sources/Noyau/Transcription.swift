import Foundation

/// Un passage du son, en secondes.
public struct Intervalle: Codable, Sendable, Hashable {
    public let debut: Double
    public let fin: Double

    public init(_ debut: Double, _ fin: Double) {
        self.debut = debut
        self.fin = fin
    }

    public var duree: Double { fin - debut }

    /// Un mot est du passage où il commence.
    public func contient(_ m: Mot) -> Bool { debut <= m.debut && m.debut < fin }
}

public struct Mot: Codable, Sendable, Equatable {
    public let texte: String
    public let debut: Double
    /// Bornée par la parole détectée. Parakeet étire le dernier mot d'une phrase
    /// jusqu'au mot suivant : 22 s mesurées sur « ? » dans la réunion d'essai « equipe ».
    public let fin: Double
    public let confiance: Float

    public init(_ texte: String, _ debut: Double, _ fin: Double, confiance: Float = 1) {
        self.texte = texte
        self.debut = debut
        self.fin = fin
        self.confiance = confiance
    }

    /// L'instant qui dit à quelle voix il est.
    public var milieu: Double { (debut + fin) / 2 }
}

public struct PisteTranscrite: Codable, Sendable, Equatable {
    public let mots: [Mot]
    /// Parole détectée sans regarder le texte. Sert à vérifier qu'aucun passage n'a été sauté.
    public let paroles: [Intervalle]

    public init(mots: [Mot], paroles: [Intervalle]) {
        self.mots = mots
        self.paroles = paroles
    }

    public static let vide = PisteTranscrite(mots: [], paroles: [])

    /// Le modèle étire parfois un mot sur le suivant. Ici, chacun finit au plus tard quand le suivant commence : un passage qui finirait
    /// par un mot étiré garderait le premier mot du passage d'après, même supprimé.
    public var motsSansDeborder: [Mot] {
        zip(mots, mots.dropFirst().map(\.debut) + [.infinity]).map { Mot($0.texte, $0.debut, min($0.fin, $1), confiance: $0.confiance) }
    }
}

/// Sortie brute de la transcription, fichier `mots.json`, complétée par `Assembleur.completer`. Supprimée avec les extraits de voix.
public struct MotsTranscrits: Codable, Sendable, Equatable {
    public let moi: PisteTranscrite
    public let autres: PisteTranscrite

    public init(moi: PisteTranscrite, autres: PisteTranscrite) {
        self.moi = moi
        self.autres = autres
    }

    public subscript(_ piste: Piste) -> PisteTranscrite { piste == .moi ? moi : autres }

    /// Sans les mots des passages que la personne a supprimés : un autre découpage des voix les ferait revenir.
    public func encoreDans(_ t: Transcription, retrait: (Piste, Mot) -> Void = { _, _ in }) -> MotsTranscrits {
        func garder(_ piste: Piste) -> PisteTranscrite {
            let incomplets = t.fragmentsIncomplets(piste)
            let passages = t.repliques.filter { $0.piste == piste }
            let bruts = self[piste].mots, bornes = self[piste].motsSansDeborder
            var gardes: [Mot] = []
            var finPrecedente: Double?
            for (i, m) in bornes.enumerated() {
                // Dans les anciens fichiers, un passage déborde parfois sur le début du suivant.
                if !incomplets.contains(where: { $0.debut <= m.milieu && m.milieu <= $0.fin }),
                    let passage = passages.first(where: { $0.debut <= m.milieu && m.milieu <= $0.fin })
                {
                    gardes.append(bruts[i])
                    finPrecedente = passage.fin
                } else {
                    // Sans le mot suivant pour le borner, un mot étiré pourrait tomber dans la coupure
                    // à la relecture. Conserver son repère et ne signaler que le mot réellement retiré.
                    if let finPrecedente, let dernier = gardes.last, dernier.fin > finPrecedente, dernier.fin > m.debut {
                        gardes[gardes.count - 1] = bornes[i - 1]
                    }
                    finPrecedente = nil
                    // Un mot retiré peut lui aussi déborder sur celui qui reste. Si la borne
                    // est indécidable (deux débuts égaux), écarter par prudence tout le son suspect.
                    retrait(piste, m.fin > m.debut ? m : bruts[i])
                }
            }
            return PisteTranscrite(mots: gardes, paroles: self[piste].paroles)
        }
        return MotsTranscrits(moi: garder(.moi), autres: garder(.autres))
    }
}

/// Une voix parle sans interruption. Numéros à partir de 1, dans l'ordre d'apparition.
public struct Tour: Codable, Sendable, Equatable {
    public let voix: Int
    public let debut: Double
    public let fin: Double

    public init(voix: Int, _ debut: Double, _ fin: Double) {
        self.voix = voix
        self.debut = debut
        self.fin = fin
    }
}

public struct Variante: Codable, Sendable, Equatable {
    public let tours: [Tour]
    /// Passage à faire écouter pour chaque voix, 8 s au plus.
    public let extraits: [Int: Intervalle]

    public init(tours: [Tour], extraits: [Int: Intervalle]) {
        self.tours = tours
        self.extraits = extraits
    }

    static let vide = Variante(tours: [], extraits: [:])

    public var nombreDeVoix: Int { Set(tours.map(\.voix)).count }

    /// La voix qui parle à cet instant, sinon la plus proche. `nil` : aucun tour.
    public func voix(a instant: Double) -> Int? {
        func ecart(_ t: Tour) -> Double { max(t.debut - instant, instant - t.fin, 0) }
        return tours.min { ecart($0) < ecart($1) }?.voix
    }

    /// Chaque numéro d'`avant` reste à la voix qui garde le plus de ses paroles, si elle ne vient pas surtout de quelqu'un d'autre :
    /// plus de la moitié de ce qu'elle dit était déjà sous ce numéro. Toute autre voix prend un numéro neuf, à partir de `libre`.
    /// Mesuré sur 60 sons, un nom écrit avant chaque « Il manque quelqu'un » : 2 noms sur 304 passent sur une autre personne. Exiger
    /// les deux tiers ou les quatre cinquièmes n'en retient aucun de plus, et fait perdre 17 ou 27 noms justes au lieu de 12.
    fileprivate func renumerotee(apres avant: Variante, libre: inout Int) -> Variante {
        var communs: [[Int]: Double] = [:], durees: [Int: Double] = [:]
        for t in tours {
            durees[t.voix, default: 0] += t.fin - t.debut
            for a in avant.tours where t.debut < a.fin && a.debut < t.fin {
                communs[[a.voix, t.voix], default: 0] += min(t.fin, a.fin) - max(t.debut, a.debut)
            }
        }
        var numeros: [Int: Int] = [:], vus: Set<Int> = []
        for (paire, commun) in communs.sorted(by: { ($1.value, $0.key[0], $0.key[1]) < ($0.value, $1.key[0], $1.key[1]) }) {
            let (ancienne, voix) = (paire[0], paire[1])
            // La première paire d'un numéro est celle de la voix qui garde le plus de ses paroles.
            guard vus.insert(ancienne).inserted, numeros[voix] == nil, 2 * commun > durees[voix]! else { continue }
            numeros[voix] = ancienne
        }
        for t in tours where numeros[t.voix] == nil {
            numeros[t.voix] = libre
            libre += 1
        }
        return Variante(
            tours: tours.map { Tour(voix: numeros[$0.voix]!, $0.debut, $0.fin) },
            extraits: extraits.reduce(into: [:]) { sortie, e in if let n = numeros[e.key] { sortie[n] = e.value } })
    }

}

/// Voix trouvées dans une piste, avant de recevoir leurs numéros définitifs. Mêmes variantes que `Separation`.
public struct VoixSeparees: Sendable, Equatable {
    public let variantes: [Variante]
    public let superpositions: [Intervalle]

    /// Interventions locales corroborées sur plusieurs fenêtres. Indices temporaires, sans empreinte vocale.
    public let reponsesBreves: [Intervalle]

    public init(variantes: [Variante], superpositions: [Intervalle] = [], reponsesBreves: [Intervalle] = []) {
        self.variantes = variantes
        self.superpositions = superpositions
        self.reponsesBreves = reponsesBreves
    }

    /// Une piste sans parole.
    public static let vide = VoixSeparees(variantes: [.vide])
}

/// Voix des deux pistes, fichier `separation.json`. Aucune empreinte de voix : seulement des numéros et des heures.
public struct Separation: Codable, Sendable, Equatable {
    /// Voix du son du Mac. 0 : nombre de voix trouvé par le modèle. 1 et 2 : une et deux voix de plus.
    /// Une voix en trop se corrige en donnant deux fois le même nom, une voix manquante ne se corrige pas.
    /// Mesuré avec quatre participants à distance : 130 répliques sur 191 bien attribuées avec 0, 152 avec 1.
    public let variantes: [Variante]
    /// Passages où deux voix du son du Mac parlent en même temps.
    public let superpositions: [Intervalle]
    /// Voix du micro. `nil` : réunion préparée par une version plus ancienne, tout le micro est la voix 0.
    public let micro: [Variante]?
    public let superpositionsMicro: [Intervalle]?
    /// Passages du micro qui répètent le son du Mac.
    public let repetitions: [Intervalle]?

    /// Donne les numéros définitifs, chacun à une seule voix d'une seule piste :
    /// 1. les voix du son du Mac gardent les leurs, à partir de 1 ;
    /// 2. les voix du micro, même isolées, suivent. Les anciens fichiers gardent leur numéro 0 ;
    /// 3. les voix ajoutées par les autres variantes viennent après, son du Mac d'abord.
    ///
    /// Chaque variante se numérote d'après la précédente de sa piste. Le calcul des voix distribue ses numéros au hasard : mesuré
    /// sur « equipe », 1 devient 4, 2 devient 3 et 3 devient 1. Un nom ou une tâche passerait alors à quelqu'un d'autre. Pour la
    /// même raison, un numéro abandonné par une variante ne sert plus jamais.
    public init(
        variantes: [Variante], superpositions: [Intervalle] = [], micro: [Variante]? = nil,
        superpositionsMicro: [Intervalle]? = nil, repetitions: [Intervalle]? = nil
    ) {
        var distances = Array(variantes.prefix(1)), micros: [Variante] = []
        var libre = (distances.flatMap(\.tours).map(\.voix).max() ?? 0) + 1
        func suivante(_ v: Variante, apres precedente: Variante?) -> Variante {
            // Le nom d'une voix unique ne doit pas migrer arbitrairement sur l'une des personnes du nouveau découpage.
            let avant = precedente ?? .vide
            let changeDeGroupe = (avant.nombreDeVoix == 1) != (v.nombreDeVoix == 1)
            return v.renumerotee(apres: changeDeGroupe ? .vide : avant, libre: &libre)
        }
        if let premiere = micro?.first { micros.append(suivante(premiere, apres: nil)) }
        for v in variantes.dropFirst() { distances.append(suivante(v, apres: distances.last)) }
        for v in (micro ?? []).dropFirst() { micros.append(suivante(v, apres: micros.last)) }
        self.variantes = distances
        self.micro = micro.map { _ in micros }
        self.superpositions = superpositions
        self.superpositionsMicro = superpositionsMicro
        self.repetitions = repetitions
    }

    /// Vide pour le micro d'une ancienne réunion.
    public func variantes(_ piste: Piste) -> [Variante] { piste == .moi ? micro ?? [] : variantes }

    public func superpositions(_ piste: Piste) -> [Intervalle] { piste == .moi ? superpositionsMicro ?? [] : superpositions }

    /// Tous les numéros déjà pris, toutes variantes et pistes.
    public var numeros: Set<Int> { Set((variantes + (micro ?? [])).flatMap(\.tours).map(\.voix)) }
}

/// Mot remplacé par le vocabulaire de l'entreprise.
public struct Remplacement: Codable, Sendable, Hashable {
    /// Ce que le modèle avait écrit, par exemple « tilver ne ».
    public let origine: String
    /// Le mot juste, par exemple « Tilverne ».
    public let mot: String
    /// Rang du premier caractère du mot dans la réplique. `nil` : place inconnue.
    public let place: Int?

    public init(origine: String, mot: String, place: Int? = nil) {
        self.origine = origine
        self.mot = mot
        self.place = place
    }

    fileprivate func deplace(a place: Int) -> Remplacement { Remplacement(origine: origine, mot: mot, place: place) }
}

/// Une prise de parole.
public struct Replique: Codable, Sendable, Equatable, Identifiable {
    /// Unique dans la transcription. Une subdivision manuelle garde les numéros des passages voisins.
    public var numero: Int
    public let piste: Piste
    /// Numéro anonyme, sauf 0 pour les échos ou le propriétaire d'une ancienne réunion.
    public var voix: Int
    public let debut: Double
    /// Au plus tard au début du mot suivant de la même piste.
    public let fin: Double
    public var texte: String
    /// Dans l'ordre du texte.
    public var remplacements: [Remplacement]
    /// Le micro a repris le son du Mac. Masquée à l'écran, jamais effacée.
    public var echo: Bool
    public let confiance: Float
    /// La personne a retapé ce texte : ses mots font foi.
    public private(set) var corrigee: Bool?
    /// La personne a rétabli le texte d'origine d'un mot remplacé : un nouveau découpage des voix le remplacerait encore.
    public private(set) var motRetabli: Bool?
    /// Sans repères fiables par mot, garder les bornes initiales pour ne jamais réintroduire
    /// les mots d'un fragment supprimé lors d'une nouvelle séparation des voix.
    public private(set) var origineEstimee: Intervalle?

    public var id: Int { numero }

    public init(
        numero: Int, piste: Piste, voix: Int, debut: Double, fin: Double, texte: String,
        remplacements: [Remplacement] = [], echo: Bool = false, confiance: Float = 1, corrigee: Bool? = nil
    ) {
        self.numero = numero
        self.piste = piste
        self.voix = voix
        self.debut = debut
        self.fin = fin
        self.texte = texte
        self.remplacements = remplacements
        self.echo = echo
        self.confiance = confiance
        self.corrigee = corrigee
    }

    /// Reprendre les métadonnées des mots encore présents sans remettre le texte brut à la place du texte corrigé.
    func fragment(_ plage: Range<String.Index>, numero: Int, voix: Int, du debut: Double, au fin: Double, estime: Bool) -> Replique {
        let remplacements = remplacements.compactMap { mot -> Remplacement? in
            guard let place = place(de: mot), plage.lowerBound <= place.lowerBound, place.upperBound <= plage.upperBound else { return nil }
            return mot.deplace(a: texte.distance(from: plage.lowerBound, to: place.lowerBound))
        }
        var fragment = Replique(
            numero: numero, piste: piste, voix: voix, debut: debut, fin: fin, texte: String(texte[plage]),
            remplacements: remplacements, echo: echo, confiance: confiance, corrigee: corrigee)
        fragment.motRetabli = motRetabli
        fragment.origineEstimee = origineEstimee ?? (estime ? Intervalle(self.debut, self.fin) : nil)
        return fragment
    }

    /// Où se trouve un mot remplacé. `nil` dès qu'il y a un doute. Sans rang connu, il doit être seul de son espèce.
    public func place(de r: Remplacement) -> Range<String.Index>? {
        let trouvees: [Range<String.Index>] =
            if let rang = r.place {
                texte.index(texte.startIndex, offsetBy: rang, limitedBy: texte.endIndex)
                    .flatMap { texte[$0...].range(of: r.mot, options: .anchored) }.map { [$0] } ?? []
            } else {
                texte.ranges(of: r.mot)
            }
        // « Tilverne » devenu « Tilvernes » n'est plus le mot remplacé.
        func colle(_ c: Character?) -> Bool { c.map { $0.isLetter || $0.isNumber } ?? false }
        guard trouvees.count == 1, let place = trouvees.first, !colle(texte[..<place.lowerBound].last),
            !colle(texte[place.upperBound...].first)
        else { return nil }
        return place
    }

    /// Remet le texte d'origine d'un mot remplacé. Sans effet si sa place n'est pas certaine.
    public mutating func retablir(_ r: Remplacement) {
        guard let rang = remplacements.firstIndex(of: r), let place = self.place(de: r) else { return }
        let debut = texte.distance(from: texte.startIndex, to: place.lowerBound)
        texte.replaceSubrange(place, with: r.origine)
        motRetabli = true
        remplacements.remove(at: rang)
        remplacements = remplacements.map { suivant in
            guard let p = suivant.place, p > debut else { return suivant }
            return suivant.deplace(a: p + r.origine.count - r.mot.count)
        }
    }

    /// Texte saisi à la main. Un mot remplacé n'est plus signalé si la personne l'a touché, ou si le doute est permis.
    public mutating func corriger(_ nouveau: String) {
        guard nouveau != texte else { return }
        let rangs = remplacements.map { r in place(de: r).map { texte.distance(from: texte.startIndex, to: $0.lowerBound) } }
        let ancien = Array(texte), neuf = Array(nouveau), court = min(ancien.count, neuf.count)
        let debut = zip(ancien, neuf).prefix { $0 == $1 }.count
        let fin = zip(ancien.reversed(), neuf.reversed()).prefix { $0 == $1 }.count
        // « le le » dont on efface un « le » : lequel ? Ce qui convient au début comme à la fin est tenu pour touché.
        let avant = min(debut, court - fin), apres = ancien.count - min(fin, court - debut)
        texte = nouveau
        corrigee = true
        remplacements = zip(remplacements, rangs).compactMap { r, rang in
            guard let rang else { return nil }
            if rang + r.mot.count <= avant { return r.deplace(a: rang) }
            return rang >= apres ? r.deplace(a: rang + neuf.count - ancien.count) : nil
        }.filter { place(de: $0) != nil }
    }
}

/// Fichier `transcription.json`. Créé par le moteur, puis corrigé par l'application.
public struct Transcription: Codable, Sendable, Equatable {
    /// Rang dans `Separation.variantes`.
    public var variante: Int
    /// Rang dans `Separation.micro`. `nil` = 0.
    public var varianteMicro: Int?
    /// Dans l'ordre du temps, échos compris.
    public var repliques: [Replique]

    public init(variante: Int = 0, varianteMicro: Int? = nil, repliques: [Replique]) {
        self.variante = variante
        self.varianteMicro = varianteMicro
        self.repliques = repliques
    }

    /// Rang dans `Separation.variantes(piste)`.
    public func variante(_ piste: Piste) -> Int { piste == .moi ? varianteMicro ?? 0 : variante }

    /// Ce que la personne lit et ce que reçoit la rédaction.
    public var visibles: [Replique] { repliques.filter { !$0.echo } }

    /// Voix visibles. Les anciens fichiers peuvent encore identifier le propriétaire par 0.
    public var voix: [Int] { Set(visibles.map(\.voix)).sorted() }

    /// Réplique où tombe un instant. `nil` si le passage a été supprimé.
    /// Deux personnes peuvent parler en même temps : la réplique qui commence le plus près l'emporte.
    public func replique(a instant: Double) -> Replique? {
        repliques.filter { $0.debut - 0.05 <= instant && instant <= $0.fin }
            .min { abs($0.debut - instant) < abs($1.debut - instant) }
    }
}

/// Ce que la personne doit relire avant que le son disparaisse, fichier `controle.json` puis `Reunion.controle`.
public struct Controle: Codable, Sendable, Equatable {
    public enum Raison: String, Codable, Sendable {
        /// Parole détectée, aucun mot écrit.
        case sansTexte
        /// Le modèle n'est pas sûr de ses mots.
        case peuSur
        /// Deux personnes parlent en même temps. Mesuré : un tiers des mots manque, sans que la confiance baisse.
        case voixMelees
    }

    public struct ARelire: Codable, Sendable, Equatable {
        public let piste: Piste
        public let passage: Intervalle
        public let raison: Raison

        public init(_ piste: Piste, _ passage: Intervalle, _ raison: Raison) {
            self.piste = piste
            self.passage = passage
            self.raison = raison
        }
    }

    /// Secondes de parole, les deux pistes ensemble.
    public let parole: Double
    /// Dans l'ordre du temps.
    public let aRelire: [ARelire]
    /// Pistes sans aucune parole. `autres` : normal autour d'une table, sans doute une panne à distance.
    public let pistesVides: [Piste]
    /// Voix à nommer dans la première transcription. `nil` : contrôle écrit par une version plus ancienne.
    public let voix: Int?

    public init(parole: Double, aRelire: [ARelire] = [], pistesVides: [Piste] = [], voix: Int? = nil) {
        self.parole = parole
        self.aRelire = aRelire
        self.pistesVides = pistesVides
        self.voix = voix
    }

    /// Une ancienne attribution au propriétaire du Mac ne demande pas de nom.
    public var aDesVoixANommer: Bool { voix.map { $0 > 0 } ?? !pistesVides.contains(.autres) }

    /// `visio` : `Reunion.visio`. Sans réunion à distance, rien n'est attendu du son du Mac.
    /// Des voix mêlées sont signalées sans retenir le son : il y en a dans presque toute vraie réunion.
    public func sonSupprimable(visio: Bool?) -> Bool {
        let recu = pistesVides.isEmpty || pistesVides == [.moi] || pistesVides == [.autres] && visio == false
        return recu && aRelire.allSatisfy { $0.raison == .voixMelees }
    }

    private func touchent(_ r: Replique) -> [ARelire] {
        aRelire.filter { $0.piste == r.piste && $0.passage.debut < r.fin && r.debut < $0.passage.fin }
    }

    /// Les mots de cette réplique sont peu sûrs, corrigée depuis ou non. `peuSur` vaut pour un passage de 30 s, qui en contient souvent
    /// plusieurs : seules celles dont les mots sont vraiment moins sûrs comptent, ou celle qui contient le passage à elle seule.
    public func estPeuSure(_ r: Replique) -> Bool {
        touchent(r).contains { a in
            a.raison == .peuSur && (r.confiance < Seuils.confianceMinimale || r.debut <= a.passage.debut && a.passage.fin <= r.fin)
        }
    }

    /// Ce qu'il faut signaler sur une réplique. Rien si la personne l'a retapée.
    public func raisons(_ r: Replique) -> Set<Raison> {
        guard r.corrigee != true else { return [] }
        let autres = Set(touchent(r).map(\.raison)).subtracting([.peuSur])
        return estPeuSure(r) ? autres.union([.peuSur]) : autres
    }
}
