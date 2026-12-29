import Doublures
import Foundation
import Noyau
import Testing

private final class Repere {}

/// Lance le vrai programme `moteur-factice` et suit le protocole de bout en bout.
/// En série : un programme qui démarre tient un court instant les fichiers ouverts par les autres tests, verrou compris.
@Suite(.serialized) struct MoteurTests {
    struct Passage {
        let messages: [MessageMoteur], code: Int32, fin: Process.TerminationReason
        /// Signes de vie retirés : leur nombre dépend de la vitesse du Mac.
        var utiles: [MessageMoteur] { messages.filter { $0 != .vivant } }
    }

    let racine = URL.temporaryDirectory.appending(path: "moteur-tests-\(UUID().uuidString)")
    func nettoyer() { try? FileManager.default.removeItem(at: racine) }

    /// Se termine avec le programme. `waitUntilExit` ne convient pas : constaté, il ne rend jamais la main quand le programme
    /// finit pendant que la tâche change de fil.
    func demarrer(_ programme: Process) throws -> AsyncStream<Void> {
        let (fin, annonce) = AsyncStream<Void>.makeStream()
        programme.terminationHandler = { _ in annonce.finish() }
        try programme.run()
        return fin
    }

    /// `apres` : pour agir sur le programme pendant qu'il tourne.
    func lancer(
        _ demande: DemandeMoteur, _ manifeste: ManifesteModeles = Exemples.manifeste, consigne: String = "", fermerEntree: Bool = false,
        environnement: [String: String] = ServiceMoteur.environnement, apres: (Int32) async throws -> Void = { _ in }
    ) async throws -> Passage {
        try Disque.ecrire(Data(consigne.utf8), racine.appending(path: "factice.txt"))
        let programme = Process(), entree = Pipe(), sortie = Pipe()
        programme.executableURL = Bundle(for: Repere.self).bundleURL.deletingLastPathComponent().appending(path: "moteur-factice")
        programme.environment = environnement
        (programme.standardInput, programme.standardOutput) = (entree, sortie)
        let fin = try demarrer(programme)
        try LigneJSON.envoyer(AppelMoteur(modeles: racine, manifeste: manifeste, demande: demande), vers: entree.fileHandleForWriting)
        if fermerEntree { try entree.fileHandleForWriting.close() }
        try await apres(programme.processIdentifier)
        var messages: [MessageMoteur] = []
        for try await ligne in LigneJSON.lignes(sortie.fileHandleForReading) {
            messages.append(try LigneJSON.lire(MessageMoteur.self, ligne))
        }
        for await _ in fin {}
        return Passage(messages: messages, code: programme.terminationStatus, fin: programme.terminationReason)
    }

    @Test func uneReunionPasseParToutesLesEtapes() async throws {
        defer { nettoyer() }
        let dossier = DossierReunion(racine: racine, id: UUID())
        try dossier.ecrire(Exemples.enPreparation, .reunion)
        let demandes: [DemandeMoteur] = [
            .transcrire(dossier), .separer(dossier, vocabulaire: [Terme("Tilverne")]),
            .rediger(dossier, DemandeDeRedaction(version: 1, revision: 1, modele: .projet, noms: Exemples.noms)),
        ]
        for demande in demandes {
            let p = try await lancer(demande)
            // Le faux moteur plante s'il se ferme par `exit`, comme llama.cpp : un code 0 prouve que non.
            #expect(p.code == 0 && p.fin == .exit)
            guard case .fini(let mesure) = p.utiles.last else { Issue.record("pas de fin"); return }
            #expect(mesure.picMo > 0 && mesure.secondes > 0)
        }
        #expect(dossier.presence == Presence(son: false, voix: true, mots: true, transcription: true, versions: [1]))
        #expect(try dossier.lire(CompteRendu.self, .compteRendu(version: 1)).modele == "projet")
    }

    @Test func leFauxMoteurSaitRendreUneTable() async throws {
        defer { nettoyer() }
        let dossier = DossierReunion(racine: racine, id: UUID())
        try dossier.ecrire(Exemples.table, .reunion)
        for demande in [DemandeMoteur.transcrire(dossier), .separer(dossier, vocabulaire: [])] {
            #expect(try await lancer(demande, consigne: "table").code == 0)
        }
        #expect(try dossier.lire(MotsTranscrits.self, .mots) == Exemples.motsDeTable)
        #expect(try dossier.lire(Separation.self, .separation) == Exemples.separationDeTable)
        #expect(try dossier.lire(Controle.self, .controle) == Exemples.controleDeTable)
        #expect(try dossier.lire(Transcription.self, .transcription) == Exemples.transcriptionDeTable)
    }

    /// Dossier déplacé ou réunion supprimée pendant le calcul : un faux dossier prendrait la place du vrai.
    @Test func unMoteurNeRefaitJamaisLeDossierDUneReunion() async throws {
        defer { nettoyer() }
        let dossier = DossierReunion(racine: racine.appending(path: "reunions"), id: UUID())
        for demande in [
            DemandeMoteur.transcrire(dossier), .separer(dossier, vocabulaire: []),
            .rediger(dossier, DemandeDeRedaction(version: 1, revision: 1, modele: .projet, noms: [:])),
        ] {
            let p = try await lancer(demande)
            #expect(p.utiles.last == .echec(.interne))
        }
        #expect(!FileManager.default.fileExists(atPath: racine.appending(path: "reunions").path))
    }

    @Test func uneReponseRevientAvecSaPreuve() async throws {
        defer { nettoyer() }
        let passage = Noyau.Passage(
            reunion: UUID(), titre: "Point\nbudget", date: Exemples.jour, instant: 211, texte: "Le devis\u{2028}est validé.")
        let p = try await lancer(.repondre(Question(texte: "Quel budget ?", passages: [passage])))
        #expect(p.messages.contains(.reponse(.trouvee(texte: passage.texte, preuves: [passage]))))
    }

    @Test func unEchecEstAnnonce() async throws {
        defer { nettoyer() }
        let p = try await lancer(.chauffer(.texte), consigne: CodeEchec.modeleAbsent.rawValue)
        #expect(p.utiles.last == .echec(.modeleAbsent))
        #expect(p.code == 1 && p.fin == .exit)
    }

    @Test func leMoteurSArreteSansPlanterSiLApplicationDisparait() async throws {
        defer { nettoyer() }
        let p = try await lancer(.chauffer(.son), consigne: "muet", fermerEntree: true)
        #expect(p.code == 3 && p.fin == .exit)
        #expect(!p.messages.contains { if case .fini = $0 { true } else { false } })
    }

    @Test func unMoteurTueNAnnonceRien() async throws {
        defer { nettoyer() }
        let p = try await lancer(.chauffer(.son), consigne: "tombe")
        #expect(p.fin == .uncaughtSignal)
        #expect(p.utiles == [.avancement(0.5)])
    }

    /// Un calcul qui ne rend pas la main reste reconnaissable : il vit sans avancer. Un programme figé, lui, se tait.
    @Test(arguments: [("muet", true), ("fige", false)]) func leSignedeVieDistingueLongEtFige(consigne: String, vit: Bool) async throws {
        defer { nettoyer() }
        let p = try await lancer(.chauffer(.son), consigne: consigne) { pid in
            try await Task.sleep(for: .milliseconds(700))
            kill(pid, SIGKILL)
        }
        #expect(p.messages.contains(.avancement(0.5)))
        #expect((p.messages.filter { $0 == .vivant }.count >= 3) == vit)
    }

    /// Mesuré avant correction : cette écriture tuait l'application entière.
    @Test func ecrireAUnMoteurMortRendUneErreur() async throws {
        let programme = Process(), entree = Pipe()
        programme.executableURL = URL(filePath: "/usr/bin/true")
        programme.standardInput = entree
        for await _ in try demarrer(programme) {}
        #expect(throws: (any Error).self) { try LigneJSON.envoyer(MessageMoteur.vivant, vers: entree.fileHandleForWriting) }
    }

    @Test func deuxCopiesNOuvrentPasLeMemeDossier() throws {
        defer { nettoyer() }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try VerrouDeDossier(racine) }
        try Disque.preparerRacine(racine)
        var premier: VerrouDeDossier? = try VerrouDeDossier(racine)
        #expect(throws: ErreurReunions.dejaOuverte) { try VerrouDeDossier(racine) }
        #expect(premier != nil)
        // Un programme en train de naître tient une copie du fichier ouvert : elle ne doit pas garder le verrou.
        let copie = dup(try #require(fichierOuvert(racine.appending(path: ".verrou"))))
        defer { close(copie) }
        premier = nil
        _ = try VerrouDeDossier(racine)
    }

    private func fichierOuvert(_ url: URL) -> Int32? {
        var voulu = stat(), ouvert = stat()
        guard stat(url.path, &voulu) == 0 else { return nil }
        return (0..<Int32(256)).first { fstat($0, &ouvert) == 0 && ouvert.st_ino == voulu.st_ino && ouvert.st_dev == voulu.st_dev }
    }

    @Test func unMoteurNeRecoitQueQuatreVariables() {
        #expect(Set(ServiceMoteur.environnement.keys).isSubset(of: ["HOME", "CFFIXED_USER_HOME", "TMPDIR", "APP_SANDBOX_CONTAINER_ID"]))
        #expect(ServiceMoteur.environnement["HOME"] != nil)
    }

    @Test func chaqueDemandeASonProgramme() {
        let dossier = DossierReunion(racine)
        #expect(DemandeMoteur.transcrire(dossier).programme == .son)
        #expect(DemandeMoteur.repondre(Question(texte: "", passages: [])).programme == .texte)
        #expect(DemandeMoteur.chauffer(.texte).programme == .texte)
    }

    @Test func leManifesteSuitLeMac() {
        let grand = ManifesteModeles.Redaction(chemin: "g", macMinimumGo: 16, contexte: 16384, memoireMo: 4200, questions: true)
        let petit = ManifesteModeles.Redaction(chemin: "p", macMinimumGo: 8, contexte: 8192, memoireMo: 2000, questions: false)
        let m = ManifesteModeles(version: "1", transcription: "t", voix: "v", redactions: [grand, petit], fichiers: [])
        #expect(m.redaction(pour: Machine(memoireGo: 24, puceApple: true)) == grand)
        #expect(m.redaction(pour: Machine(memoireGo: 8, puceApple: true)) == petit)
        let sans = ManifesteModeles(version: "1", transcription: "t", voix: "v", redactions: [grand], fichiers: [])
        #expect(sans.redaction(pour: Machine(memoireGo: 8, puceApple: true)) == nil)
    }

    @Test func unModeleRemplaceEstRefuse() throws {
        defer { nettoyer() }
        let fichier = racine.appending(path: "manifeste.json")
        #expect(throws: ErreurReunions.moteur(.modeleAbsent)) { try ManifesteModeles.lire(fichier) }
        #expect(ManifesteModeles.livre() == .vide && !ManifesteModeles.vide.sontPresents([""], dans: racine))
        let manifeste = ManifesteModeles(
            version: "1", transcription: "parakeet-v3", voix: "voix", redactions: [],
            fichiers: [
                // Empreinte publiée de la chaîne « abc ».
                .init(chemin: "voix/a.json", octets: 3, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
                .init(chemin: "voix-autre/b.json", octets: 3, sha256: "00"),
            ])
        try Disque.ecrire(LigneJSON.ecrire(manifeste), fichier)
        #expect(try ManifesteModeles.lire(fichier) == manifeste)

        #expect(throws: ErreurReunions.moteur(.modeleAbsent)) { try manifeste.verifier(["voix"], dans: racine) }
        #expect(!manifeste.sontPresents(["voix"], dans: racine))
        try Disque.ecrire(Data("abc".utf8), racine.appending(path: "voix/a.json"))
        // « voix-autre » est absent, mais n'a pas été demandé.
        try manifeste.verifier(["voix"], dans: racine)
        #expect(manifeste.sontPresents(["voix"], dans: racine) && !manifeste.sontPresents(["voix", "voix-autre"], dans: racine))
        // Un dossier que le manifeste ne connaît pas n'est jamais « bon ».
        #expect(throws: ErreurReunions.moteur(.modeleAbsent)) { try manifeste.verifier(["ailleurs"], dans: racine) }
        #expect(!manifeste.sontPresents(["ailleurs"], dans: racine))
        // Même taille, autre contenu : seul le contrôle complet le voit.
        try Disque.ecrire(Data("abd".utf8), racine.appending(path: "voix/a.json"))
        #expect(manifeste.sontPresents(["voix"], dans: racine))
        #expect(throws: ErreurReunions.moteur(.modeleAbime)) { try manifeste.verifier(["voix"], dans: racine) }
    }

    /// Mesuré avant correction : un fichier de 461 Mo faisait monter le programme à 465 Mo.
    @Test func verifierUnGrosModeleNePrendPasDeMemoire() async throws {
        defer { nettoyer() }
        let gros = racine.appending(path: "parakeet-v3/gros.bin")
        try Disque.ecrire(Data(), gros)
        let f = try FileHandle(forWritingTo: gros)
        try f.truncate(atOffset: 400 << 20)
        try f.close()
        let m = ManifesteModeles(
            version: "1", transcription: "parakeet-v3", voix: "voix", redactions: [],
            fichiers: [.init(chemin: "parakeet-v3/gros.bin", octets: 400 << 20, sha256: Self.zeros400Mo)])
        let p = try await lancer(.chauffer(.son), m)
        guard case .fini(let mesure) = p.utiles.last else { Issue.record("\(p.utiles)"); return }
        #expect(mesure.picMo < 60)
    }

    /// `head -c 419430400 /dev/zero | shasum -a 256`
    static let zeros400Mo = "6ed5e85372e488807486f4446e2a3a501d319be812e969e3de426db798cc5704"
}
