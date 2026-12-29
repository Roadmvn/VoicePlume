import CryptoKit
import Doublures
import Foundation
import Noyau
import Testing

/// Un petit fichier tient la place du modèle : préparer le Mac contrôle son empreinte sans jamais l'ouvrir.
@Suite(.serialized, .timeLimit(.minutes(2))) struct ProgrammeTests {
    let modeles = URL.temporaryDirectory.appending(path: "moteur-texte-\(UUID().uuidString)", directoryHint: .isDirectory)
    let contenu = Data("pas un modèle".utf8)
    let dossier = DossierReunion(.temporaryDirectory.appending(path: "moteur-texte-\(UUID().uuidString)", directoryHint: .isDirectory))
    let demande = DemandeDeRedaction(version: 1, revision: 1, modele: .equipe, noms: [:])

    func appel(_ demande: DemandeMoteur, empreinte: Data? = nil) -> AppelMoteur {
        let sha = SHA256.hash(data: empreinte ?? contenu).map { String(format: "%02x", $0) }.joined()
        return AppelMoteur(
            modeles: modeles,
            manifeste: ManifesteModeles(
                version: "essai", transcription: "", voix: "",
                redactions: [.init(chemin: "modele.gguf", macMinimumGo: 1, contexte: 512, memoireMo: 1, questions: false)],
                fichiers: [.init(chemin: "modele.gguf", octets: Int64(contenu.count), sha256: sha)]),
            demande: demande)
    }

    func derniers(_ appel: AppelMoteur) async throws -> (messages: [MessageMoteur], code: Int32?) { try await derniers(Lancement(appel)) }

    func derniers(_ l: Lancement) async throws -> (messages: [MessageMoteur], code: Int32?) {
        var messages: [MessageMoteur] = []
        try await l.ecouter { m in
            messages.append(m)
            return true
        }
        return (messages, await l.code())
    }

    @Test func preparerLeMacNOuvrePasLeModele() async throws {
        defer { try? FileManager.default.removeItem(at: modeles) }
        try Disque.ecrire(contenu, modeles.appending(path: "modele.gguf"))
        let (messages, code) = try await derniers(appel(.chauffer(.texte)))
        #expect(messages.first == .avancement(0.5) && code == 0)
        guard case .fini(let mesure) = messages.last else { Issue.record("\(messages)"); return }
        print("préparer la puce graphique : \(mesure)")
    }

    @Test func unModeleRemplaceEstRefuse() async throws {
        defer { try? FileManager.default.removeItem(at: modeles) }
        try Disque.ecrire(contenu, modeles.appending(path: "modele.gguf"))
        let (messages, code) = try await derniers(appel(.chauffer(.texte), empreinte: Data("un autre".utf8)))
        #expect(messages == [.echec(.modeleAbime)] && code == 1)
    }

    @Test func sansModeleLeProgrammeLeDit() async throws {
        defer { try? FileManager.default.removeItem(at: dossier.url) }
        #expect(try await derniers(appel(.chauffer(.texte))).messages == [.echec(.modeleAbsent)])
        try dossier.ecrire(Exemples.transcription, .transcription)
        #expect(try await derniers(appel(.rediger(dossier, demande))).messages == [.echec(.modeleAbsent)])
        defer { try? FileManager.default.removeItem(at: modeles) }
        try Disque.ecrire(contenu, modeles.appending(path: "modele.gguf"))
        #expect(try await derniers(appel(.rediger(dossier, demande))).messages == [.echec(.modeleAbime)])
    }

    @Test func uneReunionSupprimeeArreteLeProgramme() async throws {
        defer { try? FileManager.default.removeItem(at: dossier.url) }
        #expect(try await derniers(appel(.rediger(dossier, demande))).messages == [.echec(.interne)])
        defer { try? FileManager.default.removeItem(at: modeles) }
        try dossier.ecrire(Exemples.transcription, .transcription)
        // Un tuyau à la place du modèle : personne n'y écrit, le programme ne va pas plus loin.
        try Disque.creerDossier(modeles)
        #expect(mkfifo(modeles.appending(path: "modele.gguf").path, 0o600) == 0)
        let l = try Lancement(appel(.rediger(dossier, demande)))
        while !l.tient(dossier.url) { try await Task.sleep(for: .milliseconds(10)) }
        try FileManager.default.removeItem(at: dossier.url)
        let (messages, code) = try await derniers(l)
        #expect(messages == [.echec(.interrompu)] && code == 1)
        #expect(!FileManager.default.fileExists(atPath: dossier.url.path))
    }

    @Test func sansApplicationLeProgrammeSArrete() async throws {
        let l = try Lancement()
        try l.abandonner()
        #expect(await l.code() == 3)
    }
}

/// Dossier des modèles. Sans cette variable, cet essai est passé : il ouvre le modèle de rédaction, 4,2 Go.
private let modeles = ProcessInfo.processInfo.environment["MODELES_REUNIONS"].map { URL(filePath: $0) }

@Suite(.serialized, .timeLimit(.minutes(5)), .enabled(if: modeles != nil, "MODELES_REUNIONS absent"))
struct AvecModeleTests {
    private struct Verite: Decodable {
        struct Phrase: Decodable { let qui: String, piste: Piste, debut: Double, fin: Double, texte: String }
        let repliques: [Phrase]
    }

    static let projet = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    let dossier = DossierReunion(.temporaryDirectory.appending(path: "moteur-texte-\(UUID().uuidString)", directoryHint: .isDirectory))

    /// llama.cpp plante si le programme se ferme pendant que la puce graphique tient son modèle.
    @Test func uneApplicationDisparueArreteLeCalculSansPlantage() async throws {
        defer { try? FileManager.default.removeItem(at: dossier.url) }
        let phrases = try JSONDecoder().decode(
            Verite.self, from: Data(contentsOf: Self.projet.appending(path: "Essais/sons/equipe/verite.json"))).repliques
        let noms = phrases.map(\.qui).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        try dossier.ecrire(
            Transcription(repliques: phrases.enumerated().map { rang, p in
                Replique(numero: rang + 1, piste: p.piste, voix: noms.firstIndex(of: p.qui)!, debut: p.debut, fin: p.fin, texte: p.texte)
            }), .transcription)
        let demande = DemandeDeRedaction(version: 1, revision: 1, modele: .equipe, noms: [0: noms[0]])
        let l = try Lancement(AppelMoteur(
            modeles: #require(modeles), manifeste: .lire(Self.projet.appending(path: "Ressources/manifeste.json")), demande: .rediger(dossier, demande)))

        var depart: (heure: ContinuousClock.Instant, puce: Double)?
        try await l.ecouter { m in
            guard case .avancement(let part) = m else { Issue.record("\(m)"); return false }
            guard let depart else {
                depart = (.now, try l.puceGraphique())
                return true
            }
            guard part >= 0.1 else { return true }
            let duree = depart.heure.duration(to: .now) / .seconds(1), puce = try l.puceGraphique() - depart.puce
            print(String(format: "puce graphique : %.1f s de calcul en %.1f s", puce, duree))
            #expect(puce > duree / 2)
            return false
        }
        try l.abandonner()
        #expect(await l.code() == 3)
        #expect(!dossier.existe(.compteRendu(version: 1)))
    }
}
