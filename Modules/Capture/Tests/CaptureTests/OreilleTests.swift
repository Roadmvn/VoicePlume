import Accelerate
import Foundation
import Noyau
import Simulation
import Testing

@testable import Capture

/// En série : ces calculs ne doivent pas ralentir les essais à la vitesse réelle.
@Suite(.serialized) struct OreilleTests {
    /// Fabriqués une fois : c'est le plus long de ces essais.
    private static let sons = Dictionary(uniqueKeysWithValues: (SonFabrique.bruits + [.voix, .table]).map { ($0, $0.a(0)) })
    private static func son(_ son: SonFabrique, _ decibels: Float) -> [Float] { vDSP.multiply(pow(10, decibels / 20), sons[son]!) }
    /// Une personne seule, loin du Mac : -41 dB quand elle parle, -42 en comptant ses pauses.
    private static let voix = son(.voix, -42)

    private static func melange(_ sons: [[Float]], _ n: Int) -> [Float] {
        sons.map { $0.passage(n) }.reduce([Float](repeating: 0, count: 4000), vDSP.add)
    }

    /// Le plus long silence, en secondes. `son` donne chaque passage.
    private func silence(pendant secondes: Double, _ son: (Int) -> [Float]) -> Double {
        var oreille = Oreille(), parole = 0.0, pire = 0.0
        for n in 1...Int(secondes * 4) {
            let heure = Double(n) / 4
            if oreille.entend(son(n), a: heure) { parole = heure }
            pire = max(pire, heure - parole)
        }
        return pire
    }

    /// Quand ces sons se mêlent aussi longtemps.
    private func silence(_ sons: [Float]..., pendant secondes: Double) -> Double {
        silence(pendant: secondes) { Self.melange(sons, $0) }
    }

    /// Faible, un bruit laisse entendre la voix. Fort, il la couvre : dans le doute, ce n'est plus du silence. À -48 dB, la même
    /// personne devant un micro deux fois moins sensible.
    @Test(arguments: SonFabrique.bruits, [-42, -48] as [Float])
    func uneVoixLointaineNEstJamaisPrisePourDuSilence(_ bruit: SonFabrique, _ voix: Float) {
        for decibels in [-60, -52, -48, -44, -36, -20] as [Float] {
            #expect(silence(Self.son(bruit, decibels), Self.son(.voix, voix), pendant: 600) < 60, "\(bruit) à \(decibels) dB")
        }
    }

    /// Quand tout le monde parle à la fois, il n'y a presque plus de pause où entendre le bruit de la pièce.
    @Test(arguments: [-55, -35] as [Float]) func uneTableQuiSeCoupeLaParoleSEntend(_ ventilation: Float) {
        #expect(silence(Self.son(.ventilation, ventilation), Self.son(.table, -30), pendant: 600) < 60)
    }

    @Test(arguments: SonFabrique.bruits, [-60, -48] as [Float]) func unBruitDeBureauResteDuSilence(_ bruit: SonFabrique, _ decibels: Float) {
        #expect(silence(Self.son(bruit, decibels), pendant: Seuils.silenceMaximal) == Seuils.silenceMaximal)
    }

    /// Une pièce vide, et le même bruit tous les quarts d'heure. Certains micros rendent un silence total quand rien ne sonne.
    @Test(arguments: BruitQuiRevient.allCases, [-65, -.infinity] as [Float])
    func unBruitQuiRevientResteDuSilence(_ bruit: BruitQuiRevient, _ calme: Float) {
        let son = bruit.son, piece = Self.son(.ventilation, calme)
        let pire = silence(pendant: 2 * Seuils.silenceMaximal) { n in
            let rang = n % 3600 - 2400
            return son.indices.contains(rang * 4000) ? vDSP.add(piece.passage(n), son.passage(rang)) : piece.passage(n)
        }
        #expect(pire == 2 * Seuils.silenceMaximal)
    }

    /// Un exercice, ou une relecture à plusieurs : une phrase de quatre secondes par minute, dite de loin. Celle qui s'entend le moins
    /// des quinze de ce son : une phrase plus nette de temps en temps suffirait à cacher une règle trop dure.
    @Test func unePhraseParMinuteNEstPasUnSilence() {
        let calme = Self.son(.ventilation, -65)
        let pire = silence(pendant: 5400) { n in
            let rang = n % 240
            return rang < 16 ? vDSP.add(calme.passage(n), Self.voix.passage(13 * 16 + rang)) : calme.passage(n)
        }
        #expect(pire < Seuils.silenceMaximal)
    }

    /// Après dix minutes de calme, une phrase ou deux suffisent.
    @Test func uneVoixQuiRevientSEntendVite() {
        var oreille = Oreille()
        let calme = Self.son(.ventilation, -65)
        #expect(!(0..<2400).contains { oreille.entend(calme.passage($0), a: Double($0) / 4) })
        let premiere = (2400..<2640).first { oreille.entend(Self.melange([calme, Self.voix], $0), a: Double($0) / 4) }
        #expect((2411..<2440).contains(premiere ?? 0))
    }

    /// Le même son par le vrai chemin, depuis un micro à 48 kHz : la voix compte, puis le bruit qui reste ne compte plus.
    @Test func laPisteCompteLeSilenceDepuisLaDerniereVoix() throws {
        let essai = Essai()
        defer { essai.nettoyer() }
        try Disque.creerDossier(essai.dossier.url(.son))
        let piste = try EcriturePiste(essai.caf(.moi), origine: 0)
        let branchement = try Branchement(piste.anneau, cadence: 48_000, dernierTampon: false)
        let bruit = Self.son(.ventilation, -50)
        /// Le plus long silence compté pendant ces secondes.
        func jouer(_ sons: [[Float]], _ secondes: Range<Int>) throws -> Double {
            var pire = 0.0
            for n in secondes.lowerBound * 4..<secondes.upperBound * 4 {
                let heure = Double(n) / 4
                Self.melange(sons, n).flatMap { [$0, $0, $0] }.withUnsafeBufferPointer { rappeler(branchement, $0, voies: 1, heure: heure) }
                try piste.vider(heure + 0.25)
                pire = max(pire, heure + 0.25 - piste.derniereParole)
            }
            return pire
        }
        #expect(try jouer([bruit, Self.voix], 0..<180) < 60)
        #expect(try jouer([bruit], 180..<300) > 110)
        #expect(branchement.couper())
    }
}

/// Ce qui s'entend dans une pièce vide sans que personne parle.
enum BruitQuiRevient: CaseIterable {
    case ventilation, notifications, portes

    var son: [Float] {
        switch self {
        // Cinq minutes de marche après dix d'arrêt.
        case .ventilation: Array(SonFabrique.ventilation.a(-48).boucle(depuis: 0, 300 * FormatSon.cadence))
        // Deux en deux minutes. Une note d'une seconde, tenue : la plus longue à s'éteindre.
        case .notifications:
            Self.fois(2, (0..<FormatSon.cadence).map { 0.1 * sin(2 * .pi * 700 * Float($0) / Float(FormatSon.cadence)) })
        // Trois en deux minutes. Le choc, puis la pièce qui résonne.
        case .portes: Self.fois(3, zip(SonFabrique.rose.a(-10), 0..<12_000).map { $0 * exp(-Float($1) / 2000) })
        }
    }

    /// Réparti sur deux minutes.
    private static func fois(_ nombre: Int, _ son: [Float]) -> [Float] {
        let silence = [Float](repeating: 0, count: 120 * FormatSon.cadence / nombre - son.count)
        return (0..<nombre).flatMap { _ in son + silence }
    }
}
