import FluidAudio
import Foundation
import Noyau
import Testing
@testable import Paroles

@Suite struct PreparateurTests {
    let dossier = DossierReunion(racine: .temporaryDirectory.appending(path: "paroles-tests-\(UUID().uuidString)"), id: UUID())
    var wav: URL { dossier.url(.prepare(.moi)) }
    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }

    /// Voix imitée : des syllabes de 0,2 s séparées par un creux, avec un bruit de fond régulier.
    func voix(_ secondes: Double, _ force: Float, bruit: Float = 0) -> [Float] {
        (0..<Int(secondes * 16_000)).map { i in
            let temps = Float(i % 16_000), syllabe = i / 1600 % 4 < 3 ? force * sin(temps * 0.7) : 0
            return syllabe + bruit * sin(temps * 1.9)
        }
    }

    func prise(_ numero: Int, a debut: Double = 0, _ sons: [Float]) throws -> PriseSurDisque {
        let caf = dossier.url(.son(.moi, prise: numero))
        try Disque.ecrire(FormatSon.enTete + sons.withUnsafeBytes { Data($0) }, caf)
        return PriseSurDisque(fichier: caf, debut: debut)
    }

    func niveau(_ sons: [Float]) -> Float { (sons.reduce(0) { $0 + $1 * $1 } / Float(sons.count)).squareRoot() }

    @Test func chaquePriseEstASaPlace() throws {
        defer { nettoyer() }
        let gain = try PreparateurWav().preparer(
            [prise(1, [Float](repeating: 0.5, count: 16_000)), prise(2, a: 1.5, [Float](repeating: -0.25, count: 8_000))], vers: wav)
        let son = try SonWav(wav)
        #expect(gain == 0)
        #expect(son.duree == 2)
        #expect(son.passage(Intervalle(0, 1)).allSatisfy { abs($0 - 0.5) < 0.001 })
        #expect(son.passage(Intervalle(1, 1.5)).allSatisfy { $0 == 0 })
        #expect(son.passage(Intervalle(1.5, 2)).allSatisfy { abs($0 + 0.25) < 0.001 })
        #expect(try FileManager.default.contentsOfDirectory(atPath: wav.deletingLastPathComponent().path).allSatisfy { !$0.hasSuffix(".partiel") })
    }

    /// Plus long qu'un bloc de lecture, et coupé au milieu d'un échantillon.
    @Test func unePriseCoupeeGardeTousSesEchantillons() throws {
        defer { nettoyer() }
        let sons = (0..<700_001).map { Float($0 % 1000) / 2000 }
        let p = try prise(1, sons)
        let ecriture = try FileHandle(forWritingTo: p.fichier)
        try ecriture.seekToEnd()
        try ecriture.write(contentsOf: Data([1, 2]))
        try ecriture.close()
        _ = try PreparateurWav().preparer([p], vers: wav)
        let relu = try SonWav(wav).passage(Intervalle(0, 60))
        #expect(relu.count == sons.count)
        #expect(zip(relu, sons).allSatisfy { abs($0 - $1) < 0.001 })
    }

    @Test func uneVoixFaibleRemonte() throws {
        defer { nettoyer() }
        // 53 dB sous une voix normale : presque rien ne resterait en 16 bits.
        let gain = try PreparateurWav().preparer([prise(1, voix(20, 0.2 * pow(10, -53 / 20), bruit: 0.000_005))], vers: wav)
        #expect(gain > 45 && gain < 60)
        let n = niveau(try SonWav(wav).passage(Intervalle(0, 20)))
        #expect(n > 0.05 && n < 0.2)
    }

    @Test func uneVoixNormaleNeBougePas() throws {
        defer { nettoyer() }
        #expect(try PreparateurWav().preparer([prise(1, voix(20, 0.2, bruit: 0.001))], vers: wav) == 0)
    }

    /// Le réglage sur toute la piste prenait le bruit de fond pour de la parole, et la voix saturait.
    @Test func unePersonneQuiParlePeuNeSaturePas() throws {
        defer { nettoyer() }
        let silence = voix(290, 0, bruit: 0.0005)
        _ = try PreparateurWav().preparer([prise(1, silence + voix(10, 0.05, bruit: 0.0005))], vers: wav)
        let parle = try SonWav(wav).passage(Intervalle(290, 300))
        #expect(niveau(parle) > 0.08)
        #expect(parle.allSatisfy { abs($0) < 0.95 })
    }

    @Test func unEchoFaibleNeFaitPasSaturerLaVoix() throws {
        defer { nettoyer() }
        let echo = voix(288, 0.004, bruit: 0.0005), moi = voix(12, 0.3, bruit: 0.0005)
        #expect(try PreparateurWav().preparer([prise(1, echo + moi)], vers: wav) == 0)
    }

    @Test func desClicsNeSontPasDeLaParole() {
        var niveaux = [Float](repeating: 0.001, count: 600)
        for i in stride(from: 0, to: 600, by: 20) { niveaux[i] = 0.5 }
        #expect(PreparateurWav.parole(niveaux).isEmpty)
        #expect(PreparateurWav.gain([]) == 1)
    }

    @Test func sansParoleRienNeRemonte() throws {
        defer { nettoyer() }
        for sons in [[], [Float](repeating: 0, count: 32_000), voix(2, 0, bruit: 0.001)] {
            #expect(try PreparateurWav().preparer([prise(1, sons)], vers: wav) == 0)
            #expect(try SonWav(wav).echantillons == sons.count)
        }
    }

    @Test func unePisteAbsenteDonneUnSonVide() throws {
        defer { nettoyer() }
        #expect(try PreparateurWav().preparer([], vers: wav) == 0)
        #expect(try SonWav(wav).echantillons == 0)
    }

    @Test func unePriseDisparueLaisseLAncienSon() throws {
        defer { nettoyer() }
        _ = try PreparateurWav().preparer([prise(1, voix(1, 0.2))], vers: wav)
        let disparue = PriseSurDisque(fichier: dossier.url(.son(.moi, prise: 2)), debut: 2)
        #expect(throws: ErreurReunions.moteur(.sonIllisible)) { try PreparateurWav().preparer([prise(1, voix(1, 0.2)), disparue], vers: wav) }
        #expect(try SonWav(wav).echantillons == 16_000)
    }

    @Test func unSonImpossibleAEcrireNeLaisseRien() throws {
        defer { nettoyer() }
        // Un dossier occupe la place du son préparé.
        try Disque.creerDossier(wav)
        #expect(throws: ErreurReunions.ecritureImpossible) { try PreparateurWav().preparer([prise(1, voix(1, 0.2))], vers: wav) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: wav.deletingLastPathComponent().path).sorted() == ["1-moi.caf", "moi.wav"])
    }

    @Test func unEchantillonAbimeDevientDuSilence() throws {
        defer { nettoyer() }
        let sons = voix(20, 0.002, bruit: 0.00001) + [Float](repeating: .infinity, count: 64_000)
        #expect(try PreparateurWav().preparer([prise(1, sons)], vers: wav) > 20)
        #expect([Float.nan, .infinity, 2, -2, 0.5].en16Bits == [0, 0, 32767, -32767, 16383])
    }

    /// FluidAudio lit le son sur place et refuse tout autre format. Les deux lecteurs doivent rendre le même son.
    @Test func leSonPrepareSeLitSansConversion() throws {
        defer { nettoyer() }
        _ = try PreparateurWav().preparer([prise(1, voix(3, 0.2))], vers: wav)
        let source = try DiskBackedAudioSampleSource(wav: wav)
        var lus = [Float](repeating: 9, count: 1000)
        // La fin du fichier : le reste n'est pas touché.
        try source.copySamples(into: &lus, offset: 47_500, count: 1000)
        #expect(source.sampleCount == 48_000)
        #expect(try lus == SonWav(wav).passage(Intervalle(47_500.0 / 16_000, 3)) + [Float](repeating: 9, count: 500))
        #expect(throws: AudioSourceError.unsupportedFormat) { try DiskBackedAudioSampleSource(wav: prise(1, voix(1, 0.2)).fichier) }
    }
}
