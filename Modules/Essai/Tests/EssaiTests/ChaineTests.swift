import CryptoKit
import Doublures
@testable import essai
import Foundation
import Noyau
import Testing

private final class Repere {}

/// Toute la chaîne avec le moteur factice, qui écrit les résultats d'exemple. En série : ces essais comptent leurs programmes.
@Suite(.serialized, .timeLimit(.minutes(2))) @MainActor struct ChaineTests {
    let racine = URL.temporaryDirectory.appending(path: "essai-\(UUID().uuidString)", directoryHint: .isDirectory)
    static let projet = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }

    func nettoyer() { try? FileManager.default.removeItem(at: racine) }

    /// Une réunion d'essai dont la vérité est ce que le moteur factice répond. `table` : trois personnes au micro, aucune à distance.
    func options(redaction: Bool = true, table: Bool = false, _ suite: String...) throws -> Options {
        let sujet = racine.appending(path: "sujet"), programmes = racine.appending(path: "programmes"), modeles = racine.appending(path: "modeles")
        for piste in Piste.allCases {
            let sons = [Int16](repeating: 3000, count: 70 * FormatSon.cadence)
            try Disque.ecrire(SonWav.enTete(echantillons: sons.count) + sons.withUnsafeBytes { Data($0) }, sujet.appending(path: "\(piste.rawValue).wav"))
        }
        let phrases = (table ? Exemples.transcriptionDeTable : Exemples.transcription).visibles, cr = Exemples.compteRendu
        let gens = table ? [1: "Antoine", 2: "Karim", 3: "Sophie"] : Exemples.noms
        func rang(_ instants: [Double]) -> [Int] { phrases.firstIndex { $0.debut == instants[0] }.map { [$0 + 1] } ?? [] }
        let verite: [String: Any] = [
            "id": "exemple", "titre": Exemples.prete.titre, "entreprise": "Tilverne", "date": "2026-11-10",
            "participants": gens.sorted { $0.key < $1.key }.map {
                ["nom": $0.value, "piste": table || $0.key == 0 ? "moi" : "autres", "voix": "Thomas", "niveau_db": $0.value == "Sophie" ? -12 : 0]
                    as [String: Any]
            },
            "repliques": phrases.enumerated().map { rang, r in
                [
                    "n": rang + 1, "qui": gens[r.voix]!, "piste": r.piste.rawValue, "debut": r.debut, "fin": r.fin, "texte": r.texte,
                ] as [String: Any]
            },
            "decisions": cr.decisions.map { ["texte": $0.texte, "preuves": rang($0.preuves)] },
            "taches": cr.taches.map {
                ["action": $0.action, "responsable": NSNull(), "echeance": NSNull(), "echeance_date": NSNull(), "preuves": rang($0.preuves)]
            },
            "questions_ouvertes": [], "idees_rejetees": [], "pieges": [],
        ]
        try Disque.ecrire(JSONSerialization.data(withJSONObject: verite), sujet.appending(path: "verite.json"))

        let factice = Bundle(for: Repere.self).bundleURL.deletingLastPathComponent().appending(path: "moteur-factice")
        try Disque.creerDossier(programmes)
        for p in redaction ? Programme.allCases : [.son] {
            try FileManager.default.copyItem(at: factice, to: programmes.appending(path: p.rawValue))
        }
        let chemins = ["parakeet-v3/a", "voix/a", "redaction/modele.gguf"], sha = SHA256.hash(data: Data("a".utf8)).map { String(format: "%02x", $0) }.joined()
        for c in chemins { try Disque.ecrire(Data("a".utf8), modeles.appending(path: c)) }
        if table { try Disque.ecrire(Data("table".utf8), modeles.appending(path: "factice.txt")) }
        let manifeste = ManifesteModeles(
            version: "exemple", transcription: "parakeet-v3", voix: "voix",
            redactions: [.init(chemin: chemins[2], macMinimumGo: 1, contexte: 512, memoireMo: 1, questions: false)],
            fichiers: chemins.map { .init(chemin: $0, octets: 1, sha256: sha) })
        try Disque.ecrire(LigneJSON.ecrire(manifeste), racine.appending(path: "manifeste.json"))
        return try Options(
            [
                sujet.path, "--modeles", modeles.path, "--programmes", programmes.path, "--manifeste", racine.appending(path: "manifeste.json").path,
                "--sortie", racine.appending(path: "sortie").path, "--reference", racine.appending(path: "reference.json").path,
                "--noter", Self.projet.appending(path: "Essais/noter.py").path,
            ] + suite)
    }

    func reference() throws -> [String: Int]? {
        try JSONDecoder().decode([String: [String: Int]].self, from: Data(contentsOf: racine.appending(path: "reference.json")))["exemple"]
    }

    @Test func laChaineVaDuSonAuxPoints() async throws {
        defer { nettoyer() }
        let o = try options("--garder")
        #expect(try await chaine(o))
        #expect(try reference() == [
            "mots faux, visio": 0, "mots faux, micro": 0, "mots faux, loin du Mac": 0, "prises de parole mal attribuées": 0,
            "prises de parole mal attribuées, micro": 0, "points oubliés": 0, "points inventés": 0,
        ])
        for nom in ["transcription.json", "comptes-rendus/1.json"] {
            #expect(FileManager.default.fileExists(atPath: o.sortie.appending(path: nom).path))
        }
        // Une seconde réunion au même endroit fausserait les mesures.
        await #expect(throws: ErreurEssai.self) { try await chaine(o) }
    }

    @Test func sansMoteurTexteElleSArreteALaTranscription() async throws {
        defer { nettoyer() }
        #expect(try await chaine(options(redaction: false, "--garder")))
        #expect(try reference()?.keys.contains("points oubliés") == false)
    }

    @Test func autourDUneTableToutSeNoteAuMicro() async throws {
        defer { nettoyer() }
        let o = try options(redaction: false, table: true, "--garder")
        #expect(try await chaine(o))
        #expect(try reference() == [
            "mots faux, visio": 0, "mots faux, micro": 0, "mots faux, loin du Mac": 0, "prises de parole mal attribuées": 0,
            "prises de parole mal attribuées, micro": 0,
        ])
    }

    @Test func uneErreurDeVoixAuMicroSeCompteAuMicro() throws {
        defer { nettoyer() }
        let o = try options(redaction: false, table: true), dossier = DossierReunion(racine.appending(path: "reunion"))
        var transcription = Exemples.transcriptionDeTable
        transcription.repliques[4].voix = 1
        try dossier.ecrire(Exemples.separationDeTable, .separation)
        try dossier.ecrire(Exemples.controleDeTable, .controle)
        try dossier.ecrire(transcription, .transcription)
        let fautes = try mesurer(dossier, Verite.lire(o.sujet), o)
        #expect(fautes["prises de parole mal attribuées, micro"] == 1)
        #expect(fautes["prises de parole mal attribuées"] == 0)
    }

    @Test(arguments: [true, false]) func laReunionDitSiDesPersonnesSontADistance(_ table: Bool) throws {
        defer { nettoyer() }
        let o = try options(redaction: false, table: table), banc = try Banc(o.sortie, o)
        _ = try banc.ajouter(o.sujet, Verite.lire(o.sujet))
        #expect(banc.catalogue.reunions.first?.visio == !table)
    }

    @Test(arguments: [true, false]) func unCompteRenduManquantEstRefuseSiMoteurTexteEstLa(_ redaction: Bool) throws {
        defer { nettoyer() }
        let o = try options(redaction: redaction), verite = try Verite.lire(o.sujet), dossier = DossierReunion(racine.appending(path: "reunion"))
        try dossier.ecrire(Exemples.separation, .separation)
        try dossier.ecrire(Exemples.controle, .controle)
        try dossier.ecrire(Exemples.transcription, .transcription)
        if redaction {
            #expect(throws: ErreurEssai.self) { try mesurer(dossier, verite, o) }
        } else {
            #expect(try mesurer(dossier, verite, o)["mots faux, visio"] == 0)
        }
    }

    @Test func uneOptionInconnueEstRefusee() throws {
        defer { nettoyer() }
        #expect(throws: ErreurEssai.self) { try options("--vite", "oui") }
    }
}
