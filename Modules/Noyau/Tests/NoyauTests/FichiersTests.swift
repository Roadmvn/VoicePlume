import Doublures
import Foundation
import Noyau
import Testing

@Suite struct FichiersTests {
    let dossier: DossierReunion

    init() {
        dossier = DossierReunion(racine: .temporaryDirectory.appending(path: "noyau-tests-\(UUID().uuidString)"), id: UUID())
    }

    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }

    func droits(_ u: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int)
    }

    @Test func unFichierEcritSeRelitALIdentique() throws {
        defer { nettoyer() }
        try dossier.ecrire(Exemples.prete, .reunion)
        try dossier.ecrire(Exemples.transcription, .transcription)
        try dossier.ecrire(Exemples.separation, .separation)
        try dossier.ecrire(Exemples.compteRendu, .compteRendu(version: 1))
        #expect(try dossier.lire(Reunion.self, .reunion) == Exemples.prete)
        #expect(try dossier.lire(Transcription.self, .transcription) == Exemples.transcription)
        #expect(try dossier.lire(Separation.self, .separation) == Exemples.separation)
        #expect(try dossier.lire(CompteRendu.self, .compteRendu(version: 1)) == Exemples.compteRendu)
        #expect(try droits(dossier.url) == 0o700)
        // Aucun fichier de travail ne reste à côté.
        #expect(try FileManager.default.contentsOfDirectory(atPath: dossier.url.path).allSatisfy { !$0.hasSuffix("partiel") })
    }

    /// Les extraits d'une ancienne réunion se retrouvent sous leur nom d'origine.
    @Test func lesExtraitsDesDeuxPistesNeSeConfondentPas() {
        let i = Intervalle(38, 46)
        #expect(DossierReunion.Fichier.extrait(.autres, i).chemin == "voix/extraits/38000-46000.wav")
        #expect(DossierReunion.Fichier.extrait(.moi, i).chemin == "voix/extraits/moi-38000-46000.wav")
    }

    @Test func laPresenceSuitLesFichiers() throws {
        defer { nettoyer() }
        #expect(dossier.presence == Presence(son: false, voix: false, mots: false, transcription: false, versions: []))
        func ecrire(_ piste: Piste, _ prise: Int, _ secondes: Int) throws {
            try Disque.ecrire(FormatSon.enTete + Data(count: secondes * FormatSon.octetsParSeconde), dossier.url(.son(piste, prise: prise)))
        }
        for (prise, moi, autres) in [(2, 20, 5), (10, 3, 3), (1, 4, 10)] {
            try ecrire(.moi, prise, moi)
            try ecrire(.autres, prise, autres)
        }
        // Micro absent pendant toute la prise 11 : aucun fichier de ce côté.
        try ecrire(.autres, 11, 2)
        try Disque.ecrire(Data(), dossier.url(.prepare(.moi)))
        try dossier.ecrire(Exemples.mots, .mots)
        for version in [10, 2] { try dossier.ecrire(Exemples.compteRendu, .compteRendu(version: version)) }
        // Une rédaction commencée n'est pas une version.
        try dossier.ecrire(Exemples.compteRendu, .demandeDeRedaction)
        #expect(dossier.url(.demandeDeRedaction).path.hasSuffix("/morceaux/demande.json"))
        #expect(dossier.prises(.moi).map(\.fichier.lastPathComponent) == ["1-moi.caf", "2-moi.caf", "10-moi.caf"])
        // La plus longue des deux pistes fixe la place de la suivante : 10 + 1, puis 20 + 1, puis 3 + 1.
        #expect(dossier.prises(.moi).map(\.debut) == [0, 11, 32])
        #expect(dossier.prises(.autres).map(\.debut) == [0, 11, 32, 36])
        #expect(dossier.duree(prise: 2) == 20)
        #expect(dossier.presence == Presence(son: true, voix: true, mots: true, transcription: false, versions: [2, 10]))
    }

    @Test(arguments: Piste.allCases) func laPresenceDitSIlResteUnExtrait(piste: Piste) throws {
        defer { nettoyer() }
        let extrait = dossier.url(.extrait(piste, Intervalle(38, 46)))
        try dossier.ecrire(Exemples.mots, .mots)
        #expect(!dossier.presence.extraits)
        try Disque.ecrire(Data([0]), extrait)
        #expect(dossier.presence.extraits)
        // Le passage supprimé, son extrait part. Les mots des autres restent.
        try FileManager.default.removeItem(at: extrait)
        #expect(!dossier.presence.extraits && dossier.presence.voix)
    }

    @Test func laRacineEstPriveeEtHorsDesSauvegardes() throws {
        defer { nettoyer() }
        let racine = dossier.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try Disque.preparerRacine(racine)
        #expect(try droits(racine) == 0o700)
        #expect(try URL(filePath: racine.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func lEcritureRefuseeLaisseLAncienFichier() throws {
        defer { nettoyer() }
        try dossier.ecrire(Exemples.prete, .reunion)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dossier.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dossier.url.path) }
        #expect(throws: ErreurReunions.ecritureImpossible) { try dossier.ecrire(Exemples.interrompue, .reunion) }
        #expect(try dossier.lire(Reunion.self, .reunion) == Exemples.prete)
    }

    @Test func unDisquePleinEstReconnu() {
        #expect(Disque.estPlein(POSIXError(.ENOSPC)))
        #expect(Disque.estPlein(CocoaError(.fileWriteOutOfSpace)))
        #expect(!Disque.estPlein(POSIXError(.EACCES)))
    }
}
