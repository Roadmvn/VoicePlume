import Accelerate
@testable import Assemblage
import Foundation
import Noyau
import Testing

/// Réunions du dossier Essais, avec le vrai son. « bureau » et « salle » ajoutent au micro la voix des autres telle qu'une pièce la renvoie.
/// Les mots du micro viennent de la transcription de ces mêmes sons, ceux des autres de leur texte.
/// Chaque phrase est rangée d'après le texte réellement dit.
@Suite(.serialized) struct EchoTests {
    enum Genre: String, Decodable { case vraie, echo, melee }

    struct Cas: Decodable {
        struct Phrase: Decodable { let genre: Genre; let mots: [MotCourt] }
        struct MotCourt: Decodable { let texte: String; let debut, fin: Double }
        let nom, son: String
        let retards: [Double]
        let niveaux: [Float]
        let phrases: [Phrase]
    }

    private let sons = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../Essais/sons").standardized

    /// Le texte de la visio, chaque réplique étalée sur sa durée.
    private func autres(_ dossier: URL) throws -> PisteTranscrite {
        struct Verite: Decodable { let repliques: [Phrase] }
        struct Phrase: Decodable { let piste: Piste; let debut, fin: Double; let texte: String }
        let v = try JSONDecoder().decode(Verite.self, from: Data(contentsOf: dossier.appending(path: "verite.json")))
        let mots = v.repliques.filter { $0.piste == .autres }.flatMap { p in
            let t = p.texte.split(separator: " "), pas = (p.fin - p.debut) / Double(t.count)
            return t.enumerated().map { Mot(String($1), p.debut + Double($0) * pas, p.debut + Double($0 + 1) * pas) }
        }
        return piste(mots)
    }

    private func micro(_ c: Cas, _ dossier: URL) throws -> [Float] {
        let moi = try SonWav(dossier.appending(path: "moi.wav")), visio = try SonWav(dossier.appending(path: "autres.wav"))
        var son = moi.passage(Intervalle(0, moi.duree))
        let renvoye = visio.passage(Intervalle(0, visio.duree))
        for (retard, niveau) in zip(c.retards, c.niveaux) {
            let d = Int(retard * Double(FormatSon.cadence)), n = min(renvoye.count, son.count - d)
            son.withUnsafeMutableBufferPointer { s in
                var k = niveau
                vDSP_vsma(renvoye, 1, &k, s.baseAddress! + d, 1, s.baseAddress! + d, 1, vDSP_Length(n))
            }
        }
        return son
    }

    @Test func lesEchosSontMasquesEtAucuneVraiePhrase() throws {
        try #require(FileManager.default.fileExists(atPath: sons.path), "Sons absents : les refaire avec Essais/generer.py")
        var comptes: [Genre: (masquees: Int, total: Int)] = [:]
        for c in try donnees([Cas].self, "echo") {
            let repliques = try dossierTemporaire { d in
                let dossier = sons.appending(path: c.son), wav = d.appending(path: "moi.wav")
                try ecrireWav(try micro(c, dossier), wav)
                let moi = c.phrases.flatMap(\.mots).map { Mot($0.texte, $0.debut, $0.fin) }
                return try AssembleurStandard().micro(
                    MotsTranscrits(moi: piste(moi), autres: try autres(dossier)),
                    SonPrepare(moi: wav, autres: dossier.appending(path: "autres.wav")))
            }
            // Rien n'est effacé : masquer ne change pas les mots.
            #expect(repliques.map(\.texte).joined(separator: " ") == c.phrases.flatMap(\.mots).map(\.texte).joined(separator: " "))
            for p in c.phrases {
                let milieu = (p.mots[0].debut + p.mots.last!.fin) / 2
                let masquee = repliques.contains { $0.echo && $0.debut <= milieu && milieu <= $0.fin }
                comptes[p.genre, default: (0, 0)].total += 1
                if masquee { comptes[p.genre]!.masquees += 1 }
            }
        }
        let echos = try #require(comptes[.echo]), vraies = try #require(comptes[.vraie])
        print("Échos masqués : \(echos.masquees) sur \(echos.total). Vraies phrases masquées : \(vraies.masquees) sur \(vraies.total).")
        #expect(echos.total > 200 && vraies.total > 150)
        #expect(Double(echos.masquees) / Double(echos.total) >= 95.0 / 97)
        #expect(vraies.masquees == 0)
        #expect(comptes[.melee]?.masquees == 0)
    }

    /// Au casque, le propriétaire place des mots courts sur la parole des autres. Aucun n'est un écho.
    @Test func unMotCourtDitPendantQueLesAutresParlentReste() throws {
        let dossier = sons.appending(path: "equipe")
        let phrases = try #require(try donnees([Cas].self, "echo").first { $0.nom == "equipe" }).phrases
        let courts = phrases.flatMap(\.mots).filter { 0.3...1 ~= $0.fin - $0.debut }
        let moi = try SonWav(dossier.appending(path: "moi.wav"))
        var son: [Float] = [], places: [Mot] = []
        for c in courts {
            let debut = Double(son.count) / Double(FormatSon.cadence)
            places.append(Mot("Oui.", debut, debut + c.fin - c.debut))
            son += moi.passage(Intervalle(c.debut, c.fin)) + [Float](repeating: 0, count: FormatSon.cadence / 2)
        }
        try dossierTemporaire { d in
            let wav = d.appending(path: "moi.wav")
            try ecrireWav(son, wav)
            let repliques = try AssembleurStandard().micro(
                MotsTranscrits(moi: piste(places), autres: try autres(dossier)),
                SonPrepare(moi: wav, autres: dossier.appending(path: "autres.wav")))
            #expect(places.count > 200)
            #expect(repliques.filter(\.echo).map(\.debut) == [])
        }
    }
}
