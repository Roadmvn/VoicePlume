import AVFoundation
import Foundation
import Noyau
import Testing

@Suite struct SonTests {
    let dossier = DossierReunion(racine: .temporaryDirectory.appending(path: "son-tests-\(UUID().uuidString)"), id: UUID())
    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }

    @Test func leFichierEnCoursSeLitAvecLesOutilsDuMac() throws {
        defer { nettoyer() }
        let sons = (0..<24_000).map { sin(Float($0) * 0.1) / 2 }
        let caf = dossier.url(.son(.moi, prise: 1))
        // Coupé au milieu d'un échantillon, comme après un arrêt forcé.
        try Disque.ecrire(FormatSon.enTete + sons.withUnsafeBytes { Data($0) }.dropLast(2), caf)
        #expect(FormatSon.enTete.count == 68)
        #expect(abs(FormatSon.duree(caf: caf) - 1.5) < 0.001)
        #expect(FormatSon.duree(caf: dossier.url(.son(.autres, prise: 1))) == 0)

        let lu = try AVAudioFile(forReading: caf)
        #expect(lu.fileFormat.sampleRate == 16_000 && lu.fileFormat.channelCount == 1)
        // AVAudioFile peut rendre moins que demandé à chaque lecture.
        let tampon = try #require(AVAudioPCMBuffer(pcmFormat: lu.processingFormat, frameCapacity: 24_000))
        var relus: [Float] = []
        while lu.framePosition < lu.length {
            try lu.read(into: tampon)
            relus += UnsafeBufferPointer(start: tampon.floatChannelData![0], count: Int(tampon.frameLength))
        }
        #expect(relus == Array(sons.dropLast()))
    }

    @Test func unWavSeLitParPassages() throws {
        defer { nettoyer() }
        let sons = (0..<32_000).map { Int16($0 % 2000 - 1000) }
        let wav = dossier.url(.prepare(.autres))
        try Disque.ecrire(SonWav.enTete(echantillons: sons.count) + sons.withUnsafeBytes { Data($0) }, wav)
        let s = try SonWav(wav)
        #expect(s.echantillons == 32_000 && s.duree == 2)
        #expect(s.passage(Intervalle(1, 1.01)) == sons[16_000..<16_160].map { Float($0) / 32768 })
        #expect(s.passage(Intervalle(1.99, 5)).count == 160)
        #expect(s.passage(Intervalle(3, 4)).isEmpty)
        #expect(try AVAudioFile(forReading: wav).length == 32_000)
    }

    @Test func unExtraitEstUneCopieExacte() throws {
        defer { nettoyer() }
        let sons = (0..<32_000).map { Int16($0 % 2000 - 1000) }
        let wav = dossier.url(.prepare(.moi)), extrait = dossier.url(.extrait(.moi, Intervalle(1, 1.5)))
        try Disque.ecrire(SonWav.enTete(echantillons: sons.count) + sons.withUnsafeBytes { Data($0) }, wav)
        let s = try SonWav(wav)
        try s.extraire(Intervalle(1, 1.5), vers: extrait)
        #expect(try Data(contentsOf: extrait) == SonWav.enTete(echantillons: 8000) + sons[16_000..<24_000].withUnsafeBytes { Data($0) })
        #expect(try SonWav(extrait).duree == 0.5)
        // Un passage qui dépasse du fichier s'arrête avec lui.
        try s.extraire(Intervalle(1.75, 9), vers: extrait)
        #expect(try SonWav(extrait).duree == 0.25)
    }

    @Test func unAutreFormatEstRefuse() throws {
        defer { nettoyer() }
        var stereo = SonWav.enTete(echantillons: 100)
        stereo[22] = 2
        let wav = dossier.url(.prepare(.moi))
        for contenu in [stereo + Data(count: 200), Data("RIFF".utf8), Data(count: 400)] {
            try Disque.ecrire(contenu, wav)
            #expect(throws: ErreurReunions.moteur(.sonIllisible)) { try SonWav(wav) }
        }
    }

    @Test func laPlaceCompteAussiLaPreparation() {
        // Par heure : 460 Mo d'enregistrement, puis 230 Mo de copies préparées.
        #expect(FormatSon.minutes(octets: 691_200_000) == 60)
        // Mesuré avant correction : 230 Mo annonçaient 30 minutes, il en fallait 345.
        #expect(FormatSon.minutes(octets: 230_400_000) == 20)
        #expect(Machine.octetsLibres(.temporaryDirectory) > 0)
    }

    /// Disque plein : la réserve ne se prolonge plus. Dix minutes plus tard, il doit rester de quoi préparer le tout.
    @Test func laReserveLaisseDeQuoiTranscrire() {
        let dixMinutes = 600 * FormatSon.octetsParSeconde
        for minutes in [0, 7, 60, 180] {
            let ecrits = minutes * 60 * FormatSon.octetsParSeconde
            let reste = FormatSon.reserve(ecrits: ecrits) - dixMinutes
            // Copie en 16 bits d'une piste : moitié moins lourde que l'original.
            #expect(reste >= (ecrits + dixMinutes) / 2)
        }
    }

    @Test func unModeleNeSOuvreQueSIlResteDeLaPlace() {
        let huit = Machine(memoireGo: 8, puceApple: true), seize = Machine(memoireGo: 16, puceApple: true)
        // 4,2 Go verrouillés : 51 % d'un Mac de 8 Go, 26 % d'un Mac de 16 Go.
        #expect(!huit.aLaPlace(pour: 4200, partLibre: 0.60) && huit.aLaPlace(pour: 4200, partLibre: 0.70))
        #expect(!seize.aLaPlace(pour: 4200, partLibre: 0.35) && seize.aLaPlace(pour: 4200, partLibre: 0.45))
        #expect(Machine.partLibre > 0 && Machine.partLibre <= 1)
        #expect(Machine.actuelle.memoireGo >= 8)
    }
}
