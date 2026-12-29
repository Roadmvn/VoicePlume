import Accelerate
import AVFoundation
import Foundation
import Noyau
import Simulation
import Synchronization
import Testing

@testable import Capture

@Suite(.timeLimit(.minutes(1))) struct AutorisationsTests {
    let mac = MaterielSimule()

    @Test func leMicroSEcouteEtSeRend() async throws {
        let a = AutorisationsMac(mac, jouer: {})
        for await niveau in a.ecouter(Micro(id: "casque", nom: "casque")) where niveau > 0.8 { break }
        #expect(mac.actuel.ouvertures == ["moi casque"])
        try await attendre { mac.ouvertes(.moi) == 0 }
    }

    /// Un accès refusé ne donne que des zéros, sans erreur. Le son d'essai, lui, est très faible mais fait bouger le niveau.
    @Test(arguments: [(SonDEssai.crete, true, 1), (0, false, 3)], [UInt32(16_000), 48_000]) func leSonDuMacEstRecuOuNon(
        _ cas: (Float, Bool, Int), _ cadence: UInt32
    ) async throws {
        let (crete, recu, essais) = cas
        mac.changer { ($0.cretes[.autres], $0.sortie) = (0, .simulee("haut-parleurs", cadence: cadence)) }
        let joues = Mutex(0), plusFort = Mutex(Float(0))
        let a = AutorisationsMac(mac) { [mac] in
            joues.withLock { $0 += 1 }
            mac.changer { $0.cretes[.autres] = crete }
            try? await Task.sleep(for: .milliseconds(400))
        }
        #expect(await a.essayerVisio { n in plusFort.withLock { $0 = max($0, n) } } == recu)
        #expect(joues.withLock { $0 } == essais)
        #expect((plusFort.withLock { $0 } > 0.9) == recu)
        try await attendre { mac.ouvertes(.autres) == 0 }
    }

    @Test func sansSortieLEssaiSArreteSansRienJouer() async throws {
        mac.changer { $0.sortie = nil }
        let joues = Mutex(0)
        #expect(await !AutorisationsMac(mac) { joues.withLock { $0 += 1 } }.essayerVisio { _ in })
        #expect(joues.withLock { $0 } == 0)
    }

    @Test func sansMicroLEtatLeDit() {
        mac.changer { $0.micros = [] }
        #expect(AutorisationsMac(mac, jouer: {}).micro() == .absent)
    }

    @Test func leSonDEssaiEstUnFichierValide() throws {
        let fichier = URL.temporaryDirectory.appending(path: "capture-tests-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: fichier) }
        try SonDEssai.wav.write(to: fichier)
        let son = try lire(fichier)
        #expect(son.count == 3 * 16_000)
        let crete = son.map(abs).max() ?? 0
        #expect(abs(crete - SonDEssai.crete) < 0.000_05 && crete < 0.001)
        #expect(abs(hauteur(son[16_000..<32_000]) - 200) < 2)
        // Pas de claquement au début ni à la fin.
        #expect(zip(son, son.dropFirst()).allSatisfy { abs($0 - $1) < 0.000_1 })
        #expect(son.prefix(100).allSatisfy { abs($0) < 0.000_05 } && son.suffix(100).allSatisfy { abs($0) < 0.000_05 })
    }

    /// Le vrai son d'essai, à la fréquence de la sortie du Mac, suit le chemin d'un enregistrement : rappel audio, file, conversion.
    @Test(arguments: [16_000, 24_000, 44_100, 48_000]) func leSonDEssaiResteAuDessusDuSeuil(_ cadence: Int) throws {
        let fichier = URL.temporaryDirectory.appending(path: "capture-tests-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: fichier) }
        try SonDEssai.wav.write(to: fichier)
        let joue = try jouer(try lire(fichier), a: cadence)
        #expect(abs(Double(joue.count) / Double(cadence) - 3) < 0.05)

        for (son, recu) in [(joue, true), ([Float](repeating: 0, count: joue.count), false)] {
            let anneau = try Anneau(), branchement = try Branchement(anneau, cadence: UInt32(cadence), dernierTampon: true)
            let conversion = Reechantillonneur()
            var direct: Float = 0, converti: Float = 0
            for debut in stride(from: 0, to: son.count, by: 512) {
                son[debut..<min(debut + 512, son.count)].withUnsafeBufferPointer {
                    rappeler(branchement, $0, voies: 1, heure: 1000 + Double(debut) / Double(cadence))
                }
                let bloc = try #require(anneau.prendre())
                direct = max(direct, vDSP.maximumMagnitude(bloc.echantillons))
                let ecrit = conversion.convertir(bloc.echantillons, cadence: bloc.cadence)
                if !ecrit.isEmpty { converti = max(converti, vDSP.maximumMagnitude(ecrit)) }
            }
            #expect(SonDEssai.estRecu(direct) == recu && SonDEssai.estRecu(converti) == recu)
            // Bien au-dessus du seuil, pas juste au-dessus ; et des zéros exacts, pas presque des zéros.
            #expect(recu ? min(direct, converti) > 0.8 * SonDEssai.crete : max(direct, converti) == 0)
        }
    }

    /// Comme macOS quand il joue un fichier : le son passe à la fréquence de la sortie.
    private func jouer(_ son: [Float], a cadence: Int) throws -> [Float] {
        let entree = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let sortie = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(cadence), channels: 1))
        let source = try #require(AVAudioPCMBuffer(pcmFormat: entree, frameCapacity: AVAudioFrameCount(son.count)))
        let resultat = try #require(AVAudioPCMBuffer(pcmFormat: sortie, frameCapacity: AVAudioFrameCount(4 * cadence)))
        source.frameLength = AVAudioFrameCount(son.count)
        son.withUnsafeBufferPointer { source.floatChannelData![0].update(from: $0.baseAddress!, count: son.count) }
        nonisolated(unsafe) var donne = false
        nonisolated(unsafe) let bloc = source
        try #require(AVAudioConverter(from: entree, to: sortie)).convert(to: resultat, error: nil) { _, etat in
            etat.pointee = donne ? .endOfStream : .haveData
            defer { donne = true }
            return donne ? nil : bloc
        }
        return Array(UnsafeBufferPointer(start: resultat.floatChannelData![0], count: Int(resultat.frameLength)))
    }
}
