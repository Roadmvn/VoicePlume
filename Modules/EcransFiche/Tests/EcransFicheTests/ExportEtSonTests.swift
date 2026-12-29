import AVFAudio
import Doublures
import EcranInvisible
import Foundation
import Noyau
import Testing

@testable import EcransFiche

@MainActor @Suite("Export et écoute")
struct ExportEtSonTests {
    private let dossier = URL.temporaryDirectory.appending(path: "essai-export-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func lancer(_ essai: Essai, vers urls: [URL], enLigne: Bool = false, ailleurs: Bool = false) async -> (Bool, Int) {
        var demandes = 0
        let questions = Export.Questions(
            destination: { _ in
                demandes += 1
                return demandes <= urls.count ? urls[demandes - 1] : nil
            }, accepterLaSortie: { enLigne }, choisirAilleurs: { ailleurs })
        let choix = ChoixExport(essai.catalogue.presences[Essai.id]!)
        return (await Export(essai.lecture()).lancer(choix, questions), demandes)
    }

    @Test("Un brouillon exporté porte la mention, un compte rendu relu porte le nom. Jamais les notes")
    func mention() async throws {
        try Disque.creerDossier(dossier)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let essai = Essai()
        let url = dossier.appending(path: "a.docx")
        #expect(await lancer(essai, vers: [url]) == (true, 1))
        let brouillon = try String(contentsOf: url, encoding: .utf8)
        #expect(brouillon.hasPrefix("Brouillon non relu."))
        #expect(!brouillon.contains("Relancer Karim"))

        // Relu à l'instant et pas encore écrit : l'export doit déjà le savoir.
        essai.lecture().marquerRelu()
        #expect(await lancer(essai, vers: [url]) == (true, 1))
        #expect(try String(contentsOf: url, encoding: .utf8).contains("relu par Antoine le"))
    }

    @Test("Disque du Mac plein : le document exporté ailleurs porte le texte corrigé, depuis la fiche comme depuis la liste")
    func exportDisquePlein() async throws {
        try Disque.creerDossier(dossier)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let essai = Essai()
        let fiche = essai.lecture()
        essai.rangement.simulerDisquePlein(true)
        fiche.champ(\.resume).wrappedValue = "Corrigé."
        // Un export demandé par la liste ouvre sa propre lecture.
        for (nom, lecture) in [("fiche", fiche), ("liste", essai.lecture())] {
            let url = dossier.appending(path: "\(nom).docx")
            let questions = Export.Questions(destination: { _ in url }, accepterLaSortie: { false }, choisirAilleurs: { false })
            #expect(await Export(lecture).lancer(ChoixExport(lecture.presence), questions))
            #expect(try String(contentsOf: url, encoding: .utf8).contains("Corrigé."))
        }
    }

    @Test("Dossier copié en ligne refusé : rien n'y est écrit, un autre est demandé")
    func enLigne() async throws {
        let (nuage, mac) = (dossier.appending(path: "nuage"), dossier.appending(path: "mac"))
        try Disque.creerDossier(nuage)
        try Disque.creerDossier(mac)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let essai = Essai()
        essai.exportateur.enLigne = ["nuage"]
        let urls = [nuage.appending(path: "a.docx"), mac.appending(path: "a.docx")]
        #expect(await lancer(essai, vers: urls) == (true, 2))
        #expect(!FileManager.default.fileExists(atPath: urls[0].path))
        #expect(FileManager.default.fileExists(atPath: urls[1].path))
        #expect(await lancer(essai, vers: urls, enLigne: true) == (true, 1))
        #expect(FileManager.default.fileExists(atPath: urls[0].path))
    }

    @Test("Écriture impossible : un autre dossier est proposé, ou l'export s'arrête sans rien annoncer")
    func echec() async throws {
        try Disque.creerDossier(dossier)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let urls = [dossier.appending(path: "absent/a.docx"), dossier.appending(path: "a.docx")]
        #expect(await lancer(Essai(), vers: urls) == (false, 1))
        #expect(await lancer(Essai(), vers: urls, ailleurs: true) == (true, 2))
    }

    @Test func avantDePartagerLesTachesLesNomsSontAnnonces() {
        let l = Essai().lecture()
        let choix = ChoixExport(l.presence, partie: .taches)
        let ecran = EcranInvisible(OptionsExport(choix: choix))
        #expect(ecran.textes.contains { $0.contains("les participants connus") })
        #expect(ecran.textes.contains { $0.contains("Les notes privées sont exclues.") })
    }

    @Test("Depuis Tâches, seul le tableau des tâches est présélectionné, même après un nouveau choix de résumé")
    func porteeDeLaFiche() throws {
        let l = Essai().lecture()
        let choix = try #require(ChoixExport.depuis(.taches, dans: l))
        #expect(choix.contenu == .taches && !choix.avecResume)
        choix.detaille = true
        #expect(choix.contenu == .taches)
        choix.partie = .complet
        #expect(choix.contenu == .complet(detaille: true) && choix.avecResume)
        #expect(ChoixExport.depuis(.transcription, dans: l)?.contenu == .transcription)
        #expect(ChoixExport.depuis(.notes, dans: l) == nil)
        let sansResume = Essai { $0.comptesRendus.removeAll() }.lecture()
        #expect(ChoixExport.depuis(.taches, dans: sansResume) == nil)
        #expect(ChoixExport.depuis(.resume, dans: sansResume) == nil)
    }

    @Test("Seul ce qui existe est proposé")
    func parties() {
        func choix(_ transcription: Bool, _ versions: [Int]) -> [ChoixExport.Partie] {
            ChoixExport(Presence(son: false, voix: false, mots: false, transcription: transcription, versions: versions)).parties
        }
        #expect(choix(true, [1]) == [.compteRendu, .transcription, .complet, .taches])
        #expect(choix(true, []) == [.transcription])
        #expect(choix(false, [1]) == [.compteRendu, .taches])
        #expect(choix(false, []).isEmpty)
    }

    @Test("Un seul extrait à la fois, et le même bouton l'arrête")
    func unSeulExtrait() {
        var ouverts: [FauxSon] = []
        let lecteur = LecteurDeSon { _ in
            ouverts.append(FauxSon())
            return ouverts[ouverts.count - 1]
        }
        let a = LecteurDeSon.Extrait(url: URL(filePath: "/a.wav"))
        let b = LecteurDeSon.Extrait(url: URL(filePath: "/b.wav"), passage: Intervalle(38, 49))
        lecteur.basculer(a)
        lecteur.basculer(b)
        #expect(lecteur.enCours == b)
        #expect(ouverts.map(\.joue) == [false, true])
        #expect(ouverts[1].currentTime == 38)
        lecteur.basculer(b)
        #expect(lecteur.enCours == nil)
        #expect(ouverts.map(\.joue) == [false, false])
    }

    @Test("Un extrait s'arrête seul à la fin du passage")
    func fin() async {
        let son = FauxSon()
        let lecteur = LecteurDeSon { _ in son }
        lecteur.basculer(.init(url: URL(filePath: "/a.wav"), passage: Intervalle(10, 10.05)))
        #expect(son.joue)
        while lecteur.enCours != nil { await Task.yield() }
        #expect(!son.joue)
    }

    @Test("Un vrai WAV s'ouvre, un fichier abîmé est signalé. Aucun son n'est joué")
    func vraiFichier() throws {
        try Disque.creerDossier(dossier)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let url = dossier.appending(path: "extrait.wav")
        try wavMuet(secondes: 2).write(to: url)
        #expect(try abs(AVAudioPlayer(contentsOf: url).duration - 2) < 0.01)

        let abime = LecteurDeSon.Extrait(url: dossier.appending(path: "abime.wav"))
        try Data("rien".utf8).write(to: abime.url)
        let lecteur = LecteurDeSon()
        lecteur.basculer(abime)
        #expect(lecteur.illisible == abime)
        #expect(lecteur.enCours == nil)
    }

    /// Même format que les extraits : mono, 16 kHz, 16 bits.
    private func wavMuet(secondes: Int) -> Data {
        var wav = Data()
        func ajouter<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        let taille = UInt32(secondes * 32_000)
        wav.append(Data("RIFF".utf8))
        ajouter(36 + taille)
        wav.append(Data("WAVEfmt ".utf8))
        ajouter(UInt32(16))
        ajouter(UInt16(1))
        ajouter(UInt16(1))
        ajouter(UInt32(16_000))
        ajouter(UInt32(32_000))
        ajouter(UInt16(2))
        ajouter(UInt16(16))
        wav.append(Data("data".utf8))
        ajouter(taille)
        return wav + Data(count: Int(taille))
    }
}
