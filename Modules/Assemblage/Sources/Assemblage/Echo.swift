import Accelerate
import Foundation
import Noyau

/// Sans casque, le micro reprend le son du Mac un peu plus tard. Reconnaît les phrases qui ne font que le répéter.
///
/// L'écho se cherche phrase par phrase : une réplique du micro contient souvent l'écho d'une question puis la réponse,
/// et ne ressemble alors à rien. Mesuré : 0 écho masqué sur 205 par réplique, 202 par phrase.
struct Echo {
    /// Un centième de seconde, l'unité des retards et des niveaux.
    private static let pas = FormatSon.cadence / 100
    private static let phraseLongue = 1.5
    /// Jusque-là, 0,3 s, les haut-parleurs du Mac. Au-delà, sans doute une enceinte sans fil ou un téléviseur.
    private static let retardDuMac = 30
    /// Un même retard ne varie pas plus d'une phrase à l'autre, rebonds de la pièce compris.
    private static let ecart = 5
    /// Mesuré : 0,46 à 1 sur 1447 échos, 0,18 au plus sur 77 phrases redites par quelqu'un. Loin du micro, dans une pièce qui résonne,
    /// un écho sur vingt descend à 0,21.
    private static let memeOnde = 0.2

    /// Un mot du son du Mac, tel qu'on l'entend.
    private typealias Parole = (mot: Mot, sons: [[UInt8]])
    private let paroles: [Parole]
    private let micro: SonWav
    private let mac: SonWav
    private let niveauxMicro: [Double]
    private let niveauxMac: [Double]

    init(_ paroles: [Mot], _ son: SonPrepare) throws {
        self.paroles = paroles.map { ($0, Vocabulaire.sons($0.texte)) }
        micro = try SonWav(son.moi)
        mac = try SonWav(son.autres)
        niveauxMicro = Self.niveaux(micro)
        niveauxMac = Self.niveaux(mac)
    }

    /// Dans chaque phrase, les mots qui ne font que répéter le son du Mac.
    ///
    /// Le son ne suffit pas : la personne peut parler par-dessus l'écho. La phrase doit aussi redire le son du Mac ou, si l'écho est
    /// mal transcrit, ne pas dépasser de 1 dB le niveau des échos sûrs les plus proches : une voix de plus l'aurait monté.
    /// Plus bas ne prouve rien : un petit haut-parleur rend chaque voix plus ou moins fort. Les plus proches seulement :
    /// le volume change en cours de réunion. Dans le doute, la phrase reste.
    func repetes(_ phrases: [[Mot]]) -> [Range<Int>] {
        let surs = retardsSurs(phrases)
        let entendues = phrases.map { p in
            let passage = Self.passage(p), trouve = ressemblance(passage, autourDe: surs)
            return (
                mots: p, debut: passage.debut, longue: passage.duree >= Self.phraseLongue, trouve: trouve,
                redite: trouve.map { redit(p, $0.retard, tiers: 2) } ?? false)
        }
        let sures = entendues.filter { $0.longue && $0.redite }
        /// Celui du milieu parmi les trois échos sûrs les plus proches.
        func niveauAttendu(_ debut: Double) -> Double? {
            let voisins = sures.sorted { abs($0.debut - debut) < abs($1.debut - debut) }.prefix(3).compactMap(\.trouve?.niveau).sorted()
            return voisins.isEmpty ? nil : voisins[voisins.count / 2]
        }
        return entendues.map { p in
            let attendu = niveauAttendu(p.debut)
            guard let trouve = p.trouve, p.redite || attendu.map({ trouve.niveau - $0 <= 1 }) ?? false else { return 0..<0 }
            return sansReponse(p.mots, trouve.retard, attendu ?? trouve.niveau, surs)
        }
    }

    /// Une phrase longue donne un retard. Avec les haut-parleurs du Mac, elle suffit : quelqu'un n'a peut-être parlé qu'une fois.
    /// Plus long, il doit revenir dans une autre phrase. Il peut y en avoir plusieurs : la sortie du son change parfois en route.
    private func retardsSurs(_ phrases: [[Mot]]) -> [Int] {
        let longues = phrases.filter { Self.passage($0).duree >= Self.phraseLongue }
        let courtes = phrases.filter { Self.passage($0).duree < Self.phraseLongue }
        let cherches = Int(Seuils.retardEcho.lowerBound * 100)...Int(Seuils.retardEcho.upperBound * 100)
        let trouves = longues.compactMap { reprise($0, cherches) }
        return Set(trouves).filter { r in
            r <= Self.retardDuMac || trouves.count { abs($0 - r) <= Self.ecart } > 1 || courtes.contains { reprise($0, autour: r) }
        }.sorted()
    }

    private func reprise(_ phrase: [Mot], autour retard: Int) -> Bool {
        reprise(phrase, Self.alentours(retard)).map { abs($0 - retard) <= Self.ecart } ?? false
    }

    /// Retard d'une phrase qui redit les mêmes mots avec le même son. Quelqu'un qui répète à voix haute ce qu'il entend a les mêmes mots
    /// et le même rythme : seule l'onde dit que ce n'est pas le même son.
    private func reprise(_ phrase: [Mot], _ retards: ClosedRange<Int>) -> Int? {
        let passage = Self.passage(phrase)
        guard let r = ressemblance(passage, retards), r.valeur >= Seuils.echo, redit(phrase, r.retard, tiers: 2),
            onde(passage, r.retard) >= Self.memeOnde
        else { return nil }
        return r.retard
    }

    /// Ce que dit le son du Mac pendant ce passage du micro, `retard` plus tôt, à `marge` secondes près.
    private static func enFace(_ i: Intervalle, _ retard: Int, marge: Double, parmi paroles: [Parole]) -> [Parole] {
        let r = Double(retard) / 100
        return paroles.filter { $0.mot.fin > i.debut - r - marge && $0.mot.debut < i.fin - r + marge }
    }

    /// Au moins un ou deux `tiers` de ces mots sont dits par le son du Mac au même moment, à une seconde près. Mesuré sur 81 phrases
    /// dites par-dessus la visio : 5 en redisent deux sur trois, 20 en redisent un sur deux.
    private func redit(_ mots: [Mot], _ retard: Int, tiers: Int) -> Bool {
        let entendus = Self.enFace(Self.passage(mots), retard, marge: 1, parmi: paroles)
        let redits = mots.flatMap { m in
            let voisins = Self.enFace(Self.passage([m]), retard, marge: 1, parmi: entendus).flatMap(\.sons)
            return Vocabulaire.sons(m.texte).map { s in voisins.contains { Vocabulaire.sonnentPareil($0, s) } }
        }
        return 3 * redits.count { $0 } >= tiers * redits.count
    }

    /// Quelqu'un répond avant la fin de l'écho, commence avant lui, ou parle pendant une vidéo, et la transcription n'en fait qu'une
    /// phrase. Trois mots de suite, au début ou à la fin, sont les siens s'ils sont trois fois plus forts que l'écho attendu, ou si le
    /// son du Mac n'a aucun mot en face. Sauf s'il en dit un tiers, à l'un des retards sûrs : l'heure d'un mot est parfois fausse.
    /// Mesuré sur 170 sons : 45 mots rendus à la personne, sans aucun mot d'écho avec eux.
    private func sansReponse(_ phrase: [Mot], _ retard: Int, _ attendu: Double, _ surs: [Int]) -> Range<Int> {
        func force(_ niveaux: [Double], _ i: Intervalle, _ retard: Int = 0) -> Double {
            vDSP.meanSquare(Self.extrait(niveaux, Int((i.debut * 100).rounded()) - retard, max(1, Int(i.duree * 100))))
        }
        let passage = Self.passage(phrase), entendus = Self.enFace(passage, retard, marge: 1, parmi: paroles)
        let gain = pow(10, attendu / 10), silence = force(niveauxMicro, passage) / 10
        let siens = phrase.map { m in
            let i = Self.passage([m])
            return force(niveauxMicro, i) > max(silence, 3 * gain * force(niveauxMac, i, retard))
                || Self.enFace(i, retard, marge: 0.3, parmi: entendus).isEmpty
        }
        // Pas toute la phrase : c'est alors l'écho d'une réponse que la piste du Mac n'a pas écrite, et que `completer` lui rend.
        let assez = 3..<max(3, phrase.count)
        let bords = [Array(phrase.prefix(siens.prefix { $0 }.count)), phrase.suffix(siens.reversed().prefix { $0 }.count)]
        let rendus = bords.map { b in assez.contains(b.count) && !surs.contains { redit(b, $0, tiers: 1) } ? b.count : 0 }
        return rendus[0]..<max(rendus[0], phrase.count - rendus[1])
    }

    // MARK: Ressemblance

    typealias Ressemblance = (valeur: Double, retard: Int, niveau: Double)

    /// Un « oui » dit pendant que les autres parlent leur ressemble souvent par hasard : 30 % à 0,4 s, presque plus rien à 1,5 s.
    /// Une phrase n'est donc un écho que si, de tous les retards alentour, le plus ressemblant est un retard sûr.
    private func ressemblance(_ i: Intervalle, autourDe surs: [Int]) -> Ressemblance? {
        var meilleure: Ressemblance?
        for s in surs {
            guard let r = ressemblance(i, Self.alentours(s)), r.valeur >= max(Seuils.echo, meilleure?.valeur ?? 0),
                abs(r.retard - s) <= Self.ecart
            else { continue }
            meilleure = r
        }
        return meilleure
    }

    private static func alentours(_ retard: Int) -> ClosedRange<Int> { (retard - 30)...(retard + 30) }

    /// Le retard, en centièmes de seconde, où les niveaux des deux pistes se ressemblent le plus. Niveau du micro sur celui du Mac, en dB.
    func ressemblance(_ i: Intervalle, _ retards: ClosedRange<Int>) -> Ressemblance? {
        let debut = Int((i.debut * 100).rounded()), n = Int(i.duree * 100)
        guard n > 20 else { return nil }
        let m = Self.extrait(niveauxMicro, debut, n), large = Self.extrait(niveauxMac, debut - retards.upperBound, n + retards.count - 1)
        let valeurs = Self.correlations(m, large), place = valeurs.indices.max { valeurs[$0] < valeurs[$1] }!
        let force = vDSP.sumOfSquares(m) + 1e-9, source = vDSP.sumOfSquares(large[place..<place + n]) + 1e-9
        return (valeurs[place], retards.upperBound - place, 10 * log10(force / source))
    }

    /// Du silence avant le début du fichier et après sa fin.
    private static func extrait(_ niveaux: [Double], _ debut: Int, _ n: Int) -> [Double] {
        (debut..<debut + n).map { niveaux.indices.contains($0) ? niveaux[$0] : 0 }
    }

    /// Ressemblance des deux sons eux-mêmes, à 20 ms près autour du retard. Un échantillon sur quatre suffit à une voix.
    private func onde(_ i: Intervalle, _ retard: Int) -> Double {
        /// Du silence avant le début du fichier.
        func reduite(_ son: SonWav, _ i: Intervalle) -> [Double] {
            let s = [Float](repeating: 0, count: Int(max(0, -i.debut) * Double(FormatSon.cadence))) + son.passage(i)
            return s.count < 4 ? [] : vDSP.floatToDouble(vDSP.downsample(s, decimationFactor: 4, filter: [Float](repeating: 1, count: 4)))
        }
        let debut = i.debut - Double(retard) / 100, m = reduite(micro, i)
        let large = reduite(mac, Intervalle(debut - 0.02, debut + i.duree + 0.02))
        return large.count < m.count ? 0 : Self.correlations(m, large).map(abs).max() ?? 0
    }

    /// Corrélation de `x` avec chaque place de `y`, de -1 à 1.
    private static func correlations(_ x: [Double], _ y: [Double]) -> [Double] {
        let n = x.count, centre = vDSP.add(-vDSP.mean(x), x), force = vDSP.sumOfSquares(centre)
        var sommes = [0.0], carres = [0.0]
        for v in y {
            sommes.append(sommes.last! + v)
            carres.append(carres.last! + v * v)
        }
        let produits: [Double] = vDSP.correlate(y, withKernel: centre)
        return produits.indices.map { k -> Double in
            let somme: Double = sommes[k + n] - sommes[k]
            let etendue: Double = carres[k + n] - carres[k] - somme * somme / Double(n)
            return force > 0 && etendue > 1e-12 ? produits[k] / (force * etendue).squareRoot() : 0
        }
    }

    /// Lu par morceaux : une piste d'une heure entière prendrait 230 Mo.
    private static func niveaux(_ son: SonWav) -> [Double] {
        stride(from: 0, to: son.duree, by: 10).flatMap { debut in
            let s = son.passage(Intervalle(debut, debut + 10))
            return stride(from: 0, to: s.count - pas + 1, by: pas).map { k -> Double in Double(vDSP.rootMeanSquare(s[k..<k + pas])) }
        }
    }

    private static func passage(_ phrase: [Mot]) -> Intervalle { Intervalle(phrase[0].debut, phrase.last!.fin) }
}
