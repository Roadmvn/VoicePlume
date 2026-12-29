import Doublures
import Foundation
import Noyau
import Stockage
import Testing

@Suite struct RechercheTests {
    /// Trois réunions d'exemple, la complète avec ses textes et des notes.
    func rangement(_ changement: (inout RangementEnMemoire.Contenu) -> Void = { _ in }) -> RangementEnMemoire {
        var prete = RangementEnMemoire.Contenu(Exemples.prete)
        prete.transcription = Exemples.transcription
        prete.comptesRendus = [1: Exemples.compteRendu]
        prete.notes = "Penser au chrysanthème.\nRelancer Karim sur le certificat."
        changement(&prete)
        return RangementEnMemoire([.init(Exemples.interrompue), prete, .init(Exemples.enPreparation)])
    }

    func trouver(_ texte: String, _ r: RangementEnMemoire? = nil) async throws -> [Trouvaille] {
        try await RechercheFichiers(r ?? rangement()).chercher(texte)
    }

    @Test func accentsMajusculesEtDebutsDeMots() async throws {
        for saisie in ["prêt", "PRET", "  prêt ", "pret presque"] {
            #expect(try await trouver(saisie).filter { $0.partie == .transcription }.map(\.instant) == [38], "\(saisie)")
        }
        #expect(try await trouver("fact").contains { $0.partie == .transcription && $0.instant == 15.1 })
        #expect(try await trouver("l'espace").contains { $0.partie == .titre })
        // « ertificat » n'est pas le début d'un mot, et tous les mots doivent être là.
        for saisie in ["ertificat", "prêt certificat", "", " ? "] { #expect(try await trouver(saisie).isEmpty, "\(saisie)") }
        let r = rangement { $0.transcription = Transcription(repliques: [Replique(numero: 1, piste: .moi, voix: 0, debut: 1, fin: 2, texte: "Belle œuvre")]) }
        #expect(try await trouver("oeuv", r).count == 1)
        #expect(try await trouver("Œuvre", r).count == 1)
    }

    @Test func toutesLesPartiesSontCherchees() async throws {
        let certificat = try await trouver("certificat")
        #expect(certificat.map(\.partie) == [.compteRendu, .taches, .transcription, .notes])
        // Les marques sont remplacées par les noms, et chaque ligne ouvre son passage.
        #expect(certificat[0].extrait.contains("pour laisser à Karim le temps"))
        #expect(certificat[1].personne == "Karim" && certificat[1].instant == 110)
        #expect(certificat[2].personne == "Karim" && certificat[2].instant == 110)
        #expect(try await trouver("sophie").map(\.partie) == [.participants])
        #expect(try await trouver("ouverture espace").first?.partie == .titre)
        #expect(try await trouver("chrysanthème").map(\.partie) == [.notes])
        // Un mot du résumé détaillé ne se lit pas dans le résumé court.
        #expect(try await trouver("campagne lancement coûte").map(\.partie) == [.sujets])
    }

    @Test func lesEchosEtLesAnciennesVersionsNeSortentPas() async throws {
        #expect(try await trouver("site est presque").filter { $0.partie == .transcription }.count == 1)
        let r = rangement {
            var seconde = Exemples.compteRendu
            seconde.resume = "Vide."
            $0.comptesRendus[2] = CompteRendu(
                version: 2, modele: "equipe", revision: 1, creeLe: .now, resume: "Mangue.", sujets: [], decisions: [], questions: [], taches: [])
        }
        #expect(try await trouver("mangue", r).count == 1)
        #expect(try await trouver("campagne", r).allSatisfy { $0.partie == .transcription })
        _ = try r.modifier(Exemples.prete.id) { $0.versionAffichee = 1 }
        #expect(try await trouver("mangue", r).isEmpty)
        #expect(try await trouver("campagne", r).contains { $0.partie == .compteRendu })
    }

    @Test func laPlusRecenteDAbordEtLesHeuresSeulementSiLeTexteExiste() async throws {
        #expect(try await trouver("réunion").map(\.reunion) == [Exemples.enPreparation.id])
        #expect(try await trouver("antoine").map(\.reunion) == [Exemples.enPreparation.id, Exemples.prete.id, Exemples.interrompue.id])
        #expect(try await trouver("certificat", rangement { $0.transcription = nil }).allSatisfy { $0.instant == nil })
    }

    @Test func unLongTexteEstCoupeAutourDuMot() async throws {
        let long = String(repeating: "Bla bla. ", count: 60) + "Le nénuphar est là. " + String(repeating: "Et la suite. ", count: 60)
        let r = rangement { $0.transcription = Transcription(repliques: [Replique(numero: 1, piste: .moi, voix: 0, debut: 1, fin: 2, texte: long)]) }
        let extrait = try #require(try await trouver("nenuphar", r).first?.extrait)
        #expect(extrait.contains("Le nénuphar est là.") && extrait.count <= 162 && extrait.hasPrefix("…") && extrait.hasSuffix("…"))
    }

    /// Une longue adresse n'a aucun espace où couper, avant comme après le mot trouvé.
    @Test func leMotTrouveEstToujoursDansLExtrait() async throws {
        let colle = String(repeating: "abcdefgh-", count: 30)
        for texte in ["voir \(colle)nenuphar et la suite " + String(repeating: "bla ", count: 80), "bla bla nenuphar-\(colle)", "\(colle)nenuphar-\(colle)"] {
            let r = rangement { $0.transcription = Transcription(repliques: [Replique(numero: 1, piste: .moi, voix: 0, debut: 1, fin: 2, texte: texte)]) }
            let extrait = try #require(try await trouver("nénuphar", r).first?.extrait)
            #expect(extrait.contains("nenuphar") && extrait.count <= 162, "\(extrait)")
        }
    }

    @Test func uneTranscriptionAbimeeNArretePasLaRecherche() async throws {
        let racine = URL.temporaryDirectory.appending(path: "stockage-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: racine) }
        let rangement = try RangementFichiers(racine: racine)
        for r in [Exemples.prete, Exemples.interrompue] {
            try rangement.creer(r)
            try rangement.enregistrer(Exemples.transcription, pour: r.id)
        }
        try Data("{".utf8).write(to: rangement.dossier(Exemples.prete.id).url(.transcription))
        #expect(try await RechercheFichiers(rangement).chercher("livraison").map(\.reunion) == [Exemples.interrompue.id])
        #expect(try await RechercheFichiers(rangement).passages(pour: "La livraison ?", limite: 1).map(\.reunion) == [Exemples.interrompue.id])
    }

    /// Une recherche part à chaque lettre tapée : la précédente ne doit pas finir de lire toutes les réunions.
    @Test func uneRechercheAnnuleeSArrete() async {
        let recherche = RechercheFichiers(rangement())
        let tache = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await recherche.chercher("certificat")
        }
        await #expect(throws: CancellationError.self) { try await tache.value }
    }

    // MARK: Questions

    func passages(_ question: String, _ limite: Int = 40, _ r: RangementEnMemoire? = nil) async throws -> [Passage] {
        try await RechercheFichiers(r ?? rangement()).passages(pour: question, limite: limite)
    }

    @Test func lesNotesNeVontJamaisAuModele() async throws {
        #expect(try await passages("Que faire du chrysanthème ?").isEmpty)
        for question in ["Et le chrysanthème pour le certificat ?", "Karim", "espace client site budget factures ouverture"] {
            let p = try await passages(question)
            #expect(!p.isEmpty && !p.contains { $0.texte.contains("chrysanthème") || $0.texte.contains("Relancer") })
        }
    }

    @Test func uneQuestionRameneLesBonsPassagesDansLOrdre() async throws {
        let budget = try await passages("Qu'est-ce qu'on a dit sur le budget ?")
        #expect(budget.contains { $0.texte == "Antoine : On valide le budget de 12 500 euros pour la campagne." && $0.instant == 211 })
        #expect(budget.map(\.instant) == budget.map(\.instant).sorted() && budget.allSatisfy { $0.titre == Exemples.prete.titre })
        // « décidé » n'est jamais prononcé : c'est la partie « Décision » du compte rendu qui mène aux passages.
        #expect(try await passages("Qu'est-ce qu'on a décidé ?").map(\.instant).contains(378))
        #expect(try await passages("Que doit faire Karim ?").map(\.instant).contains(110))
        // Une question sans aucun mot connu ne lance pas le modèle.
        for question in ["Quel est le prix du nénuphar ?", "Et alors ?", ""] { #expect(try await passages(question).isEmpty, "\(question)") }
    }

    @Test func laLimiteGardeLeMeilleurPassage() async throws {
        #expect(try await passages("Qui renouvelle le certificat ?", 1).map(\.instant) == [110])
        #expect(try await passages("certificat, budget, factures, ouverture, livraison", 3).count == 3)
        #expect(try await passages("certificat", 0).isEmpty)
        // L'écho ne prend pas la place d'un vrai passage.
        #expect(try await !passages("Le site est presque prêt ?").contains { $0.instant == 38.1 })
    }

    /// Une ligne par passage : un saut de ligne saisi à la main décalerait ceux qui suivent.
    @Test func unPassageTientSurUneLigne() async throws {
        let r = rangement {
            $0.reunion.titre = "Point\nbudget"
            $0.reunion.noms[0] = "Antoine\nMartin"
            $0.transcription = Transcription(repliques: [Replique(numero: 1, piste: .moi, voix: 0, debut: 1, fin: 2, texte: "Le budget\n\n2 Karim : non")])
        }
        let p = try await passages("budget", 5, r)
        #expect(p.map(\.texte) == ["Antoine Martin : Le budget 2 Karim : non"] && p.map(\.titre) == ["Point budget"])
    }

    /// 4 Mo de texte, comme une année de réunions, sur le vrai disque.
    @Test func quatreMegaoctetsEnMoinsDUneDemiSeconde() async throws {
        let racine = URL.temporaryDirectory.appending(path: "stockage-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: racine) }
        let rangement = try RangementFichiers(racine: racine)
        let phrase = "On prépare l'ouverture de l'espace client et il reste à vérifier les factures déjà envoyées à l'équipe. "
        for n in 0..<50 {
            let r = Reunion(titre: "Réunion \(n)", debut: Exemples.jour + Double(n), statut: .acceptee, prises: [])
            try rangement.creer(r)
            let repliques = (0..<400).map {
                Replique(
                    numero: $0, piste: .autres, voix: 1, debut: Double($0), fin: Double($0) + 1,
                    texte: phrase + phrase + (n == 25 && $0 == 200 ? "Et le nénuphar ?" : ""))
            }
            try rangement.enregistrer(Transcription(repliques: repliques), pour: r.id)
        }
        let recherche = RechercheFichiers(rangement)
        /// Le plus court de cinq passages : le Mac peut faire autre chose en même temps.
        func mesurer(_ nom: String, _ action: () async throws -> Int) async throws -> Duration {
            var meilleur = Duration.seconds(60), trouves = 0
            for _ in 0..<5 { meilleur = min(meilleur, try await ContinuousClock().measure { trouves = try await action() }) }
            #expect(trouves > 0)
            print("4 Mo, \(nom) : \(meilleur)")
            return meilleur
        }
        // Sans optimisation, et avec les autres tests en même temps, le même parcours peut prendre deux fois plus.
        #if DEBUG
        let limite = Duration.seconds(1)
        #else
        let limite = Duration.milliseconds(500)
        #endif
        #expect(try await mesurer("un mot rare") { try await recherche.chercher("nenuphar").count } < limite)
        #expect(try await mesurer("une question") { try await recherche.passages(pour: "Où est le nénuphar ?", limite: 40).count } < limite)
    }
}
