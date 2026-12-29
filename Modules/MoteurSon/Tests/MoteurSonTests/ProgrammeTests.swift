import Foundation
import Noyau
import Preparation
import Testing

private final class Repere {}

/// Le vrai programme, lancé comme par l'application.
private func lancer(_ demande: DemandeMoteur, modeles: URL, _ manifeste: ManifesteModeles) async -> [MessageMoteur] {
    let programmes = Bundle(for: Repere.self).bundleURL.deletingLastPathComponent()
    var messages: [MessageMoteur] = []
    for await m in MoteurEnfant(programmes: programmes, modeles: modeles, manifeste: manifeste).lancer(demande) { messages.append(m) }
    return messages
}

@Suite(.timeLimit(.minutes(1))) struct ProgrammeTests {
    let dossier = DossierReunion(.temporaryDirectory.appending(path: "moteur-son-\(UUID().uuidString)", directoryHint: .isDirectory))
    let aucunModele = URL(filePath: "/dev/null/modeles")
    let reglages = ManifesteModeles(version: "essai", transcription: "parakeet-v3", voix: "voix", redactions: [], fichiers: [])

    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url) }

    @Test func sansModeleLeProgrammeLeDit() async throws {
        defer { nettoyer() }
        #expect(await lancer(.chauffer(.son), modeles: aucunModele, reglages) == [.echec(.modeleAbsent)])
        try Disque.ecrire(FormatSon.enTete, dossier.url(.son(.moi, prise: 1)))
        #expect(await lancer(.transcrire(dossier), modeles: aucunModele, reglages) == [.avancement(0.1), .echec(.modeleAbsent)])
    }

    @Test func uneReunionAbsenteNEstPasRecreee() async {
        #expect(await lancer(.transcrire(dossier), modeles: aucunModele, reglages) == [.echec(.interne)])
        #expect(!FileManager.default.fileExists(atPath: dossier.url.path))
    }

    @Test func uneReunionSupprimeeArreteLeProgramme() async throws {
        defer { nettoyer() }
        // Un tuyau à la place du son : le programme attend dessus, et l'ouvrir ici réussit seulement une fois qu'il lit.
        let tuyau = dossier.url(.son(.moi, prise: 1))
        try Disque.creerDossier(tuyau.deletingLastPathComponent())
        #expect(mkfifo(tuyau.path, 0o600) == 0)
        async let messages = lancer(.transcrire(dossier), modeles: aucunModele, reglages)
        var fd = open(tuyau.path, O_WRONLY | O_NONBLOCK)
        while fd < 0 {
            try await Task.sleep(for: .milliseconds(10))
            fd = open(tuyau.path, O_WRONLY | O_NONBLOCK)
        }
        defer { close(fd) }
        try FileManager.default.removeItem(at: dossier.url)
        #expect(await messages == [.echec(.interrompu)])
        #expect(!FileManager.default.fileExists(atPath: dossier.url.path))
    }
}

/// Dossier des modèles. Sans cette variable, ces essais sont passés : ils ouvrent les vrais modèles.
private let modeles = ProcessInfo.processInfo.environment["MODELES_REUNIONS"].map { URL(filePath: $0) }

@Suite(.serialized, .enabled(if: modeles != nil, "MODELES_REUNIONS absent"))
struct AvecModelesTests {
    static let projet = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    let manifeste: ManifesteModeles
    let dossier = DossierReunion(.temporaryDirectory.appending(path: "moteur-son-\(UUID().uuidString)", directoryHint: .isDirectory))

    init() throws { manifeste = try .lire(Self.projet.appending(path: "Ressources/manifeste.json")) }

    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url) }

    /// La réunion d'essai, `fois` de suite.
    func enregistrer(_ reunion: String, _ piste: Piste, fois: Int = 1, muette: Bool = false) throws {
        let son = try SonWav(Self.projet.appending(path: "Essais/sons/\(reunion)/\(piste.rawValue).wav"))
        let sons = muette ? [Float](repeating: 0, count: son.echantillons) : son.passage(Intervalle(0, son.duree))
        let octets = sons.withUnsafeBytes { Data($0) }
        try Disque.ecrire((0..<fois).reduce(into: FormatSon.enTete) { d, _ in d += octets }, dossier.url(.son(piste, prise: 1)))
    }

    enum Cas: CaseIterable { case complete, visioMuette, microAbsent }

    @Test(arguments: Cas.allCases) func uneReunionVaAuBout(_ cas: Cas) async throws {
        defer { nettoyer() }
        for piste in Piste.allCases where cas != .microAbsent || piste == .autres {
            try enregistrer("courte", piste, muette: cas == .visioMuette && piste == .autres)
        }
        for demande in [DemandeMoteur.transcrire(dossier), .separer(dossier, vocabulaire: [])] {
            let messages = await lancer(demande, modeles: try #require(modeles), manifeste)
            guard case .fini = messages.last else { Issue.record("\(messages.last.map { "\($0)" } ?? "rien")"); return }
        }
        let vides: [Piste] = switch cas {
        case .complete: []
        case .visioMuette: [.autres]
        case .microAbsent: [.moi]
        }
        #expect(try dossier.lire(Controle.self, .controle).pistesVides == vides)
        #expect(try Set(dossier.lire(Transcription.self, .transcription).repliques.map(\.piste)) == Set(Piste.allCases).subtracting(vides))
    }

    /// Cinq minutes de son plein de trous à relire, puis les mêmes deux fois de suite.
    @Test func laMemoireNeSuitPasLaDuree() async throws {
        defer { nettoyer() }
        var pics: [Int] = []
        for fois in [1, 2] {
            for piste in Piste.allCases { try enregistrer("cinq", piste, fois: fois) }
            guard case .fini(let mesure) = await lancer(.transcrire(dossier), modeles: try #require(modeles), manifeste).last else {
                Issue.record("le moteur n'a pas fini"); return
            }
            pics.append(mesure.picMo)
        }
        #expect(pics[1] < pics[0] + 40, "\(pics) Mo")
    }

    /// Une copie des modèles abîmée après la préparation du Mac. Les originaux ne sont jamais touchés.
    @Test(arguments: ["parakeet-v3/Encoder.mlmodelc/weights/weight.bin", "voix/Segmentation.mlmodelc/weights/weight.bin"])
    func unModeleAbimeEstDit(_ fichier: String) async throws {
        defer { nettoyer() }
        let copie = dossier.url.appending(path: "modeles")
        for piste in Piste.allCases { try enregistrer("courte", piste) }
        for d in [manifeste.transcription, manifeste.voix] {
            try Disque.creerDossier(copie)
            try FileManager.default.copyItem(at: #require(modeles).appending(path: d), to: copie.appending(path: d))
        }
        let abime = try FileHandle(forWritingTo: copie.appending(path: fichier))
        try abime.truncate(atOffset: abime.seekToEnd() / 2)
        try abime.close()
        let demande: DemandeMoteur = fichier.hasPrefix("voix") ? .separer(dossier, vocabulaire: []) : .transcrire(dossier)
        #expect(await lancer(demande, modeles: copie, manifeste).last == .echec(.modeleAbime))
    }
}
