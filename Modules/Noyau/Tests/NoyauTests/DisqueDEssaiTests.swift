import Doublures
import Foundation
import Testing

/// Une image restée montée se voit sur le Mac de la personne.
@Suite struct DisqueDEssaiTests {
    private struct EssaiRate: Error {}

    private func montee(_ racine: URL) throws -> Bool {
        let p = Process(), sortie = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/hdiutil")
        p.arguments = ["info"]
        p.standardOutput = sortie
        try p.run()
        let texte = try sortie.fileHandleForReading.readToEnd().map { String(decoding: $0, as: UTF8.self) } ?? ""
        return texte.contains(racine.deletingLastPathComponent().lastPathComponent)
    }

    private func reste(_ racine: URL) throws -> Bool {
        try montee(racine) || FileManager.default.fileExists(atPath: racine.deletingLastPathComponent().path)
    }

    @Test(arguments: [DisqueDEssai.Format.hfs, .apfs]) func leDisqueSeRemplitPuisSEnVa(_ format: DisqueDEssai.Format) async throws {
        let disque = try await DisqueDEssai(megaoctets: 4, format), racine = disque.racine
        let fichier = racine.appending(path: "fichier")
        try Data(count: 1000).write(to: fichier)
        #expect(try montee(racine))
        disque.remplir()
        #expect(throws: (any Error).self) { try Data(count: 100_000).write(to: racine.appending(path: "autre")) }
        // Encore ouvert au moment de partir.
        let lecture = try FileHandle(forReadingFrom: fichier)
        try await disque.demonter()
        #expect(try !reste(racine))
        try lecture.close()
    }

    @Test(.timeLimit(.minutes(1))) func unEssaiQuiEchoueNeLaisseRien() async throws {
        var racine: URL?
        func essai() async throws {
            let disque = try await DisqueDEssai(megaoctets: 4)
            racine = disque.racine
            #expect(try montee(disque.racine))
            throw EssaiRate()
        }
        await #expect(throws: EssaiRate.self) { try await essai() }
        let laissee = try #require(racine)
        while try reste(laissee) { try await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func unDisqueQuiNeSeMontePasLeDit() async {
        await #expect(throws: DisqueDEssai.Echec.montage) { _ = try await DisqueDEssai(megaoctets: 0) }
    }
}
