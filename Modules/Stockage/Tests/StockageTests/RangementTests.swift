import Doublures
import Foundation
import Noyau
import Stockage
import Testing

private final class Repere {}

/// En série : un programme lancé par un test tient un court instant les fichiers ouverts par les autres, verrou compris.
@Suite(.serialized) final class RangementTests {
    let racine = URL.temporaryDirectory.appending(path: "stockage-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    let fichiers = FileManager.default

    deinit { try? FileManager.default.removeItem(at: racine) }

    func ouvrir() throws -> RangementFichiers { try RangementFichiers(racine: racine) }

    /// Tout ce qu'une réunion peut contenir : deux prises, copies préparées, extraits, textes, notes, rédaction en cours.
    @discardableResult
    func remplir(_ rangement: RangementFichiers, _ reunion: Reunion = Exemples.prete, avecTexte: Bool = true, extraits: Int = 2) throws -> DossierReunion {
        try rangement.creer(reunion)
        let d = rangement.dossier(reunion.id)
        for (prise, secondes) in [(1, 3), (2, 5)] {
            for piste in Piste.allCases {
                try Disque.ecrire(FormatSon.enTete + Data(count: secondes * FormatSon.octetsParSeconde), d.url(.son(piste, prise: prise)))
            }
        }
        for piste in Piste.allCases { try Disque.ecrire(Data(count: 100), d.url(.prepare(piste))) }
        try d.ecrire(Exemples.mots, .mots)
        try d.ecrire(Exemples.separation, .separation)
        try d.ecrire(Exemples.controle, .controle)
        try Disque.creerDossier(d.url(.extrait(.autres, Intervalle(0, 1))).deletingLastPathComponent())
        for n in 0..<extraits { try Data(count: 100).write(to: d.url(.extrait(.autres, Intervalle(Double(n), Double(n) + 1)))) }
        try rangement.enregistrer(notes: "Relancer Karim.", pour: reunion.id)
        guard avecTexte else { return d }
        try d.ecrire(Exemples.transcription, .transcription)
        try d.ecrire(Exemples.compteRendu, .compteRendu(version: 1))
        try d.ecrire(Exemples.compteRendu, .morceau(version: 1, numero: 1))
        return d
    }

    /// Fichiers restants, chemins relatifs, verrou à part.
    func restes(_ url: URL? = nil) throws -> Set<String> {
        let base = url ?? racine
        return Set(try fichiers.subpathsOfDirectory(atPath: base.path).filter { chemin in
            var dossier: ObjCBool = false
            return chemin != ".verrou" && fichiers.fileExists(atPath: base.appending(path: chemin).path, isDirectory: &dossier) && !dossier.boolValue
        })
    }

    /// Plus rien ne s'est écrit dans cette réunion depuis cette date.
    func dater(_ d: DossierReunion, _ date: Date) throws {
        for f in try restes(d.url) { try fichiers.setAttributes([.modificationDate: date], ofItemAtPath: d.url.appending(path: f).path) }
    }

    func abimer(_ d: DossierReunion) throws { try Data("{\"titre\":".utf8).write(to: d.url(.reunion)) }

    // MARK: Ouvrir, lire, écrire

    @Test func uneSecondeCopieEstRefusee() throws {
        var premiere: RangementFichiers? = try ouvrir()
        try premiere?.creer(Exemples.prete)
        #expect(throws: ErreurReunions.dejaOuverte) { try ouvrir() }
        premiere = nil
        #expect(try ouvrir().inventaire().reunions == [Exemples.prete])
    }

    @Test func toutSeRelitApresFermeture() throws {
        let id = Exemples.prete.id
        do {
            let rangement = try ouvrir()
            try rangement.creer(Exemples.prete)
            #expect(try rangement.transcription(id) == nil && rangement.notes(id) == "" && rangement.reglages() == Reglages())
            try rangement.enregistrer(Exemples.transcription, pour: id)
            try rangement.enregistrer(Exemples.compteRendu, pour: id)
            try rangement.enregistrer(notes: "Été\n« relancer »", pour: id)
            #expect(try rangement.modifier(id) { $0.titre = "Autre" }.titre == "Autre")
            var reglages = Reglages()
            reglages.vocabulaire = [Terme("Tilverne", variantes: ["tilver ne"])]
            try rangement.enregistrer(reglages)
        }
        let rangement = try ouvrir()
        #expect(try rangement.inventaire().reunions.map(\.titre) == ["Autre"])
        #expect(try rangement.transcription(id) == Exemples.transcription && rangement.compteRendu(id, version: 1) == Exemples.compteRendu)
        #expect(try rangement.compteRendu(id, version: 2) == nil && rangement.notes(id) == "Été\n« relancer »")
        #expect(try rangement.reglages().vocabulaire.first?.mot == "Tilverne")
    }

    @Test func uneReunionAbimeeNeBloquePasLesAutres() throws {
        let rangement = try ouvrir()
        let abimee = Exemples.enPreparation.id
        for r in [Exemples.interrompue, Exemples.enPreparation, Exemples.prete] { try rangement.creer(r) }
        try abimer(rangement.dossier(abimee))
        #expect(try rangement.inventaire() == Inventaire(reunions: [Exemples.prete, Exemples.interrompue], illisibles: [abimee]))
        #expect(throws: ErreurReunions.reunionIllisible(abimee)) { try rangement.modifier(abimee) { $0.titre = "" } }
        #expect(throws: ErreurReunions.reunionIllisible(abimee)) { try rangement.reunion(abimee) }
        #expect(try rangement.reunion(Exemples.prete.id) == Exemples.prete)
        try rangement.reprendre()
        try rangement.purger(maintenant: Exemples.jour, nil)
        #expect(try rangement.inventaire().illisibles == [abimee])
        // Un texte abîmé désigne sa réunion.
        try Data("{".utf8).write(to: rangement.dossier(Exemples.prete.id).url(.transcription))
        #expect(throws: ErreurReunions.reunionIllisible(Exemples.prete.id)) { try rangement.transcription(Exemples.prete.id) }
        // Et une réunion abîmée se supprime.
        try rangement.supprimer(abimee)
        #expect(try rangement.inventaire().illisibles.isEmpty && !fichiers.fileExists(atPath: rangement.dossier(abimee).url.path))
    }

    @Test func desReglagesAbimesNeFermentPasLesReunions() throws {
        let rangement = try ouvrir()
        try Data("{".utf8).write(to: racine.appending(path: "reglages.json"))
        #expect(try rangement.reglages() == Reglages())
    }

    /// Le vocabulaire de la personne est dedans : une lecture refusée ne doit pas le faire remplacer par une liste vide.
    @MainActor @Test func desReglagesFermesNeSontNiPerdusNiPrisPourUnDossierDisparu() throws {
        let rangement = try ouvrir(), url = racine.appending(path: "reglages.json")
        var r = Reglages()
        r.vocabulaire = [Terme("Tilverne")]
        try rangement.enregistrer(r)
        try rangement.creer(Exemples.prete)
        try fichiers.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let catalogue = Catalogue(rangement)
        catalogue.regler { $0.nom = "Antoine" }
        #expect(catalogue.problemes == [.ecritureImpossible] && catalogue.reunions.count == 1)
        try fichiers.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        catalogue.reessayer()
        #expect(catalogue.probleme == nil && catalogue.reglages.vocabulaire == r.vocabulaire)
    }

    // MARK: Avec le catalogue

    /// Un seul dossier qui résiste, puis le dossier des réunions qui manque vraiment : deux messages différents.
    @MainActor @Test func unFichierQuiResisteNEstPasUnDossierDisparu() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement), catalogue = Catalogue(rangement)
        try fichiers.setAttributes([.posixPermissions: 0o500], ofItemAtPath: d.url.path)
        catalogue.noter("À garder", pour: id)
        catalogue.modifier(id) { $0.titre = "Autre" }
        catalogue.toutEnregistrer()
        #expect(catalogue.problemes == [.ecritureImpossible])
        catalogue.supprimerTranscription(id)
        #expect(catalogue.problemes == [.ecritureImpossible, .suppressionImpossible])
        // Le reste du disque répond : ce qui attend toujours n'est pas oublié pour autant.
        try rangement.creer(Exemples.interrompue)
        catalogue.recharger()
        catalogue.modifier(Exemples.interrompue.id) { $0.titre = "Autre" }
        catalogue.supprimer(Exemples.interrompue.id)
        #expect(catalogue.reunions.map(\.id) == [id] && catalogue.problemes == [.ecritureImpossible, .suppressionImpossible])
        try fichiers.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d.url.path)
        catalogue.reessayer()
        #expect(catalogue.probleme == nil && catalogue.presences[id]?.transcription == false)
        #expect(try rangement.notes(id) == "À garder")

        let ailleurs = racine.appendingPathExtension("ailleurs")
        try fichiers.moveItem(at: racine, to: ailleurs)
        catalogue.noter("Encore", pour: id)
        catalogue.toutEnregistrer()
        catalogue.recharger()
        #expect(catalogue.problemes == [.dossierIntrouvable] && catalogue[id] != nil && catalogue.presences[id]?.versions == [1])
        try fichiers.moveItem(at: ailleurs, to: racine)
        catalogue.reessayer()
        #expect(try catalogue.probleme == nil && rangement.notes(id) == "Encore")
    }

    /// Une partie des fichiers résiste. La réunion reste à l'écran jusqu'à ce que tout soit parti.
    @MainActor @Test func uneSuppressionRefuseeSeRecommence() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement), extraits = d.url(.extrait(.autres, Intervalle(0, 1))).deletingLastPathComponent()
        let catalogue = Catalogue(rangement)
        try fichiers.setAttributes([.posixPermissions: 0o500], ofItemAtPath: extraits.path)
        catalogue.supprimer(id)
        catalogue.recharger()
        #expect(catalogue.probleme == .suppressionImpossible && catalogue[id]?.statut == .aSupprimer)
        #expect(catalogue.presences[id]?.voix == true && catalogue.presences[id]?.transcription == false)
        try fichiers.setAttributes([.posixPermissions: 0o700], ofItemAtPath: extraits.path)
        catalogue.purger(nil)
        #expect(try catalogue.probleme == nil && catalogue.reunions.isEmpty && restes().isEmpty)
    }

    @Test func unDossierDisparuNEstJamaisRecree() throws {
        let rangement = try ouvrir()
        try rangement.creer(Exemples.prete)
        try fichiers.removeItem(at: racine)
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.inventaire() }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.creer(Exemples.interrompue) }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.modifier(Exemples.prete.id) { $0.titre = "" } }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.reunion(Exemples.prete.id) }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.enregistrer(notes: "a", pour: Exemples.prete.id) }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.reglages() }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.enregistrer(Reglages()) }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.supprimer(Exemples.prete.id) }
        #expect(!fichiers.fileExists(atPath: racine.path))
    }

    @Test func rienNeRecreeUneReunionSupprimee() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        try remplir(rangement)
        try rangement.supprimer(id)
        try rangement.supprimer(id)
        #expect(throws: ErreurReunions.reunionIllisible(id)) { try rangement.enregistrer(notes: "a", pour: id) }
        #expect(throws: ErreurReunions.reunionIllisible(id)) { try rangement.enregistrer(Exemples.transcription, pour: id) }
        #expect(throws: ErreurReunions.reunionIllisible(id)) { try rangement.modifier(id) { $0.titre = "" } }
        #expect(try restes().isEmpty && rangement.inventaire() == Inventaire(reunions: [], illisibles: []))
    }

    @Test func lesModificationsSimultaneesSAjoutent() async throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        try rangement.creer(Exemples.prete)
        try await withThrowingTaskGroup(of: Void.self) { groupe in
            for _ in 0..<20 { groupe.addTask { _ = try rangement.modifier(id) { $0.revision += 1 } } }
            try await groupe.waitForAll()
        }
        #expect(try rangement.inventaire().reunions[0].revision == 21)
    }

    // MARK: Supprimer

    /// Un texte enregistré au même moment ne doit pas recréer le dossier.
    @Test func uneSuppressionGagneSurLesEcrituresSimultanees() async throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        for _ in 0..<30 {
            try rangement.creer(Exemples.prete)
            await withTaskGroup(of: Void.self) { groupe in
                for n in 0..<8 {
                    groupe.addTask {
                        if n == 3 { try? rangement.supprimer(id) } else { try? rangement.enregistrer(Exemples.transcription, pour: id) }
                    }
                }
            }
            #expect(!fichiers.fileExists(atPath: rangement.dossier(id).url.path))
        }
    }

    /// Le vrai programme est tué pendant qu'il supprime, à des moments différents. Il ne doit rester ni réunion ni morceau
    /// après la reprise. Le verrou doit être rendu par macOS.
    @Test func uneSuppressionTueeSeFinitAuLancementSuivant() async throws {
        var coupees = 0
        for tour in 0..<6 {
            let extraits = 3000
            let d = try remplir(ouvrir(), extraits: extraits).url
            let programme = Process()
            programme.executableURL = Bundle(for: Repere.self).bundleURL.deletingLastPathComponent().appending(path: "suppression-essai")
            programme.arguments = [racine.path, Exemples.prete.id.uuidString]
            try programme.run()
            // Attendre que la suppression ait commencé : les notes ou un sous-dossier ont disparu.
            let entier = try fichiers.contentsOfDirectory(atPath: d.path).count
            while programme.isRunning, let n = try? fichiers.contentsOfDirectory(atPath: d.path).filter({ !$0.hasSuffix("partiel") }).count, n >= entier {
                await Task.yield()
            }
            try await Task.sleep(for: .milliseconds(tour * 4))
            kill(programme.processIdentifier, SIGKILL)
            let rangement = try await ouvrirDesQuePossible()
            if fichiers.fileExists(atPath: d.path) {
                coupees += 1
                #expect(try rangement.inventaire().reunions.isEmpty)
            }
            try rangement.reprendre()
            #expect(try restes().isEmpty && !fichiers.fileExists(atPath: d.path))
            #expect(try rangement.inventaire() == Inventaire(reunions: [], illisibles: []))
        }
        #expect(coupees > 0, "aucun arrêt n'est tombé pendant la suppression")
    }

    func ouvrirDesQuePossible() async throws -> RangementFichiers {
        for _ in 0..<500 {
            if let r = try? ouvrir() { return r }
            try await Task.sleep(for: .milliseconds(10))
        }
        return try ouvrir()
    }

    /// Chaque moment où la suppression peut être coupée, un par un.
    @Test(arguments: ["marque seule", "contenu presque parti", "fiche partie", "extraits verrouillés"])
    func chaqueCoupureSeFinit(_ moment: String) throws {
        let id = Exemples.prete.id
        do {
            let rangement = try ouvrir(), d = try remplir(rangement)
            let extraits = d.url(.extrait(.autres, Intervalle(0, 1))).deletingLastPathComponent()
            switch moment {
            case "marque seule": _ = try rangement.modifier(id) { $0.statut = .aSupprimer }
            case "contenu presque parti":
                _ = try rangement.modifier(id) { $0.statut = .aSupprimer }
                for sous in [DossierReunion.Sous.son, .voix, .morceaux] { try fichiers.removeItem(at: d.url(sous)) }
            case "fiche partie":
                try fichiers.removeItem(at: d.url)
                try Disque.creerDossier(d.url)
            default:
                try fichiers.setAttributes([.posixPermissions: 0o500], ofItemAtPath: extraits.path)
                #expect(throws: ErreurReunions.ecritureImpossible) { try rangement.supprimer(id) }
                // Le reste est parti, la marque tient encore.
                #expect(try restes(d.url).allSatisfy { $0.hasPrefix("voix/") || $0 == "reunion.json" })
                #expect(try rangement.inventaire() == Inventaire(reunions: [], illisibles: []))
                try fichiers.setAttributes([.posixPermissions: 0o700], ofItemAtPath: extraits.path)
            }
        }
        let rangement = try ouvrir()
        try rangement.reprendre()
        #expect(try restes().isEmpty && !fichiers.fileExists(atPath: rangement.dossier(id).url.path))
    }

    /// Supprimer est ce qui rend de la place.
    @Test func surUnDisquePleinOnPeutEncoreSupprimer() async throws {
        let disque = try await DisqueDEssai(megaoctets: 4)
        let essai = Result { try supprimerSurUnDisquePlein(disque) }
        try await disque.demonter()
        try essai.get()
    }

    private func supprimerSurUnDisquePlein(_ disque: DisqueDEssai) throws {
        let rangement = try RangementFichiers(racine: disque.racine.appending(path: "reunions", directoryHint: .isDirectory))
        try remplir(rangement)
        disque.remplir()
        #expect(throws: ErreurReunions.disquePlein) { try rangement.modifier(Exemples.prete.id) { $0.titre = "Autre" } }
        try rangement.supprimer(Exemples.prete.id)
        #expect(try rangement.inventaire() == Inventaire(reunions: [], illisibles: []))
        #expect(!fichiers.fileExists(atPath: rangement.dossier(Exemples.prete.id).url.path))
        // Le dossier se crée, la fiche ne tient pas : cette réunion ne doit pas passer pour une réunion abîmée.
        var enorme = Exemples.interrompue
        enorme.titre = String(repeating: "a", count: 5_000_000)
        #expect(throws: ErreurReunions.disquePlein) { try rangement.creer(enorme) }
        #expect(try rangement.inventaire() == Inventaire(reunions: [], illisibles: []))
    }

    /// Une autre visio est entrée dans l'enregistrement sans que ses participants soient prévenus.
    @Test func laFinDUnePriseSeRetire() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement), avant = try Data(contentsOf: d.url(.son(.moi, prise: 2)))
        try rangement.couperLeSon(id, prise: 2, a: 1.5)
        for piste in Piste.allCases {
            #expect(d.duree(prise: 1) == 3 && FormatSon.duree(caf: d.url(.son(piste, prise: 2))) == 1.5)
        }
        #expect(try Data(contentsOf: d.url(.son(.moi, prise: 2))) == avant.prefix(FormatSon.enTete.count + FormatSon.octetsParSeconde * 3 / 2))
        // Une piste plus courte ne s'allonge pas.
        try rangement.couperLeSon(id, prise: 2, a: 4)
        #expect(d.duree(prise: 2) == 1.5)
        try fichiers.moveItem(at: racine, to: racine.appendingPathExtension("ailleurs"))
        defer { try? fichiers.removeItem(at: racine.appendingPathExtension("ailleurs")) }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.couperLeSon(id, prise: 2, a: 1) }
    }

    @Test func supprimerLaTranscriptionGardeLeCompteRenduEtLesNotes() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement)
        try rangement.supprimerTranscription(id)
        #expect(try restes(d.url) == ["reunion.json", "notes.txt", "comptes-rendus/1.json"])
        let r = try rangement.inventaire().reunions[0]
        // Rien ne sera refait, et l'écran peut dire quand le son est parti.
        #expect(EtapePreparation.suivante(r, rangement.presence(id)) == nil && r.sonSupprimeLe != nil)
    }

    /// Un autre découpage des voix, ou l'écoute d'un extrait, ferait revenir le passage.
    @Test func unPassageSupprimeQuitteLesMotsEtLesExtraits() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement)
        let extraits = Set(Exemples.separation.variantes.flatMap(\.extraits.values))
        for e in extraits { try Disque.ecrire(Data(count: 100), d.url(.extrait(.autres, e))) }
        var t = Exemples.transcription
        try rangement.oublierLesParoles(horsDe: t, de: id)
        #expect(extraits.allSatisfy { d.existe(.extrait(.autres, $0)) } && d.existe(.mots))
        t.repliques.removeAll { $0.numero == 4 }
        try rangement.oublierLesParoles(horsDe: t, de: id)
        let mots = try #require(try rangement.mots(id))
        #expect(mots.autres.mots.isEmpty && mots.autres.paroles == Exemples.mots.autres.paroles)
        // Seul celui de Karim fait entendre ce passage.
        #expect(extraits.filter { !d.existe(.extrait(.autres, $0)) } == [Intervalle(37.9, 45.9)])
        // Dossier absent : rien ne dit que ces mots n'existent plus.
        try fichiers.moveItem(at: racine, to: racine.appendingPathExtension("ailleurs"))
        defer { try? fichiers.removeItem(at: racine.appendingPathExtension("ailleurs")) }
        #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.oublierLesParoles(horsDe: t, de: id) }
    }

    @Test(arguments: [0.7, 1.3])
    func unMotEtireGardeSonExtraitApresDeuxLectures(finDuMotRetire: Double) throws {
        let rangement = try ouvrir(), id = Exemples.table.id
        try rangement.creer(Exemples.table)
        let d = rangement.dossier(id)
        let bruts = [Mot("Avant", 0, 1.3, confiance: 0.9), Mot("retiré", 0.3, finDuMotRetire), Mot("Après", 0.7, 1)]
        let mots = MotsTranscrits(moi: PisteTranscrite(mots: bruts, paroles: []), autres: .vide)
        try d.ecrire(mots, .mots)
        let a = Intervalle(0, 0.28), b = Intervalle(0.35, 0.68), c = Intervalle(0.7, 1)
        let v = Variante(
            tours: [Tour(voix: 1, 0, 0.3), Tour(voix: 2, 0.3, 0.7), Tour(voix: 3, 0.7, 1)],
            extraits: [1: a, 2: b, 3: c])
        try d.ecrire(Separation(variantes: [], micro: [v]), .separation)
        for e in [a, b, c] { try Disque.ecrire(Data(count: 100), d.url(.extrait(.moi, e))) }
        let t = Transcription(repliques: [
            Replique(numero: 1, piste: .moi, voix: 1, debut: 0, fin: 0.3, texte: "Avant"),
            Replique(numero: 2, piste: .moi, voix: 1, debut: 0.7, fin: 1, texte: "Après"),
        ])
        for _ in 0..<2 {
            try rangement.oublierLesParoles(horsDe: t, de: id)
            let relus = try #require(try rangement.mots(id))
            #expect(relus.moi.mots.map(\.texte) == ["Avant", "Après"])
            #expect(relus.moi.mots.first?.confiance == bruts[0].confiance)
            #expect(relus.encoreDans(t) == relus)
            #expect(d.existe(.extrait(.moi, a)) && !d.existe(.extrait(.moi, b)))
            #expect(d.existe(.extrait(.moi, c)))
        }
    }

    /// Julie et Paul dans la pièce, Karim à distance. Paul parle en même temps que Karim.
    @Test(arguments: [
        ("Julie", ["autres 10-14", "moi 9-13"]),
        ("Paul", ["autres 10-14", "moi 0-4"]),
        ("Karim", ["moi 0-4"]),
        // Sans casque, le micro l'entend plus tard, jusqu'à trois secondes avec une enceinte sans fil : au début de l'extrait de Paul.
        ("Non", ["autres 10-14", "moi 0-4"]),
    ] as [(String, Set<String>)])
    func unPassageSupprimeNEstPlusAudibleDansAucunExtrait(_ supprime: String, _ restent: Set<String>) throws {
        let rangement = try ouvrir(), id = Exemples.table.id
        let (julie, paul, karim, non) = (Mot("Julie", 0, 4), Mot("Paul", 9, 13), Mot("Karim", 10, 14), Mot("Non", 6, 6.2))
        func variante(_ mots: Mot...) -> Variante {
            Variante(
                tours: mots.enumerated().map { Tour(voix: $0 + 1, $1.debut, $1.fin) },
                extraits: Dictionary(uniqueKeysWithValues: mots.enumerated().map { ($0 + 1, Intervalle($1.debut, $1.fin)) }))
        }
        try rangement.creer(Exemples.table)
        let d = rangement.dossier(id)
        try d.ecrire(
            MotsTranscrits(moi: PisteTranscrite(mots: [julie, paul], paroles: []), autres: PisteTranscrite(mots: [non, karim], paroles: [])), .mots)
        try d.ecrire(Separation(variantes: [variante(karim)], micro: [variante(julie, paul)]), .separation)
        let extraits = [(Piste.moi, julie), (.moi, paul), (.autres, karim)].map { ($0, Intervalle($1.debut, $1.fin)) }
        for (piste, e) in extraits { try Disque.ecrire(Data(count: 100), d.url(.extrait(piste, e))) }

        let t = Transcription(repliques: [(Piste.moi, julie), (.autres, non), (.moi, paul), (.autres, karim)].filter { $1.texte != supprime }.map {
            Replique(numero: 0, piste: $0, voix: 1, debut: $1.debut, fin: $1.fin, texte: $1.texte)
        })
        try rangement.oublierLesParoles(horsDe: t, de: id)
        let mots = try #require(try rangement.mots(id))
        #expect(Set((mots.moi.mots + mots.autres.mots).map(\.texte)) == Set(["Julie", "Paul", "Karim", "Non"]).subtracting([supprime]))
        #expect(Set(extraits.filter { d.existe(.extrait($0, $1)) }.map { "\($0) \(Int($1.debut))-\(Int($1.fin))" }) == restent)
    }

    @Test func laTranscriptionResteTantQueLeSonNEstPasParti() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement)
        try fichiers.setAttributes([.posixPermissions: 0o500], ofItemAtPath: d.url(.son).path)
        defer { try? fichiers.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d.url(.son).path) }
        #expect(throws: ErreurReunions.ecritureImpossible) { try rangement.supprimerTranscription(id) }
        // Sinon elle serait aussitôt refaite depuis ce son.
        #expect(rangement.presence(id).transcription)
    }

    @Test func supprimerUneVersionLaisseLesAutres() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement)
        try d.ecrire(Exemples.compteRendu, .compteRendu(version: 2))
        try d.ecrire(Exemples.compteRendu, .morceau(version: 2, numero: 4))
        try rangement.supprimerCompteRendu(id, version: 2)
        try rangement.supprimerCompteRendu(id, version: 2)
        #expect(rangement.presence(id).versions == [1] && rangement.presence(id).transcription)
        #expect(!d.existe(.morceau(version: 2, numero: 4)) && d.existe(.morceau(version: 1, numero: 1)))
        try rangement.supprimer(.morceaux, de: id)
        try rangement.supprimer(.morceaux, de: id)
        #expect(!d.existe(.morceau(version: 1, numero: 1)))
    }

    // MARK: Reprendre

    @Test func unEnregistrementCoupeRetrouveSaDuree() throws {
        var r = Exemples.prete
        r.statut = .enregistrement
        r.prises = [
            PriseDeSon(numero: 1, debut: r.debut, prevenusLe: r.debut, duree: 2.5), PriseDeSon(numero: 2, debut: r.debut, prevenusLe: r.debut),
        ]
        do { try remplir(ouvrir(), r, avecTexte: false) }
        let rangement = try ouvrir()
        try rangement.creer(Exemples.enPreparation)
        try rangement.reprendre()
        let reunions = try rangement.inventaire().reunions
        #expect(reunions.map(\.statut) == [.acceptee, .interrompue])
        // La première prise avait été arrêtée proprement.
        #expect(reunions[1].prises.map(\.duree) == [2.5, 5])
    }

    @Test func lesFichiersInachevesPartent() throws {
        let rangement = try ouvrir()
        let d = try remplir(rangement), avant = try restes()
        for u in [
            d.url.appending(path: ".transcription.json.partiel"), d.url(.voix).appending(path: ".mots.json.partiel"),
            racine.appending(path: ".reglages.json.partiel"),
        ] { try Data("texte".utf8).write(to: u) }
        // Coupure pendant la toute première écriture d'une réunion.
        let mortNee = rangement.dossier(UUID()).url
        try Disque.creerDossier(mortNee)
        try Data("{".utf8).write(to: mortNee.appending(path: ".reunion.json.partiel"))
        try rangement.reprendre()
        #expect(try restes() == avant && !fichiers.fileExists(atPath: mortNee.path))
    }

    /// Le refus est noté avant l'arrêt du son. L'application a disparu juste après : la réunion ne doit pas être préparée.
    @Test func unRefusCoupeResteUnRefus() throws {
        var r = Exemples.prete
        (r.statut, r.refuseLe) = (.enregistrement, r.debut + 5)
        r.prises = [PriseDeSon(numero: 1, debut: r.debut, prevenusLe: r.debut)]
        do { try remplir(ouvrir(), r, avecTexte: false) }
        let rangement = try ouvrir()
        try rangement.reprendre()
        let refusee = try rangement.reunion(r.id)
        #expect(refusee.statut == .refusee && refusee.prises.map(\.duree) == [3])
        try rangement.purger(maintenant: r.debut + 5 * 86_400, nil)
        #expect(try restes().isEmpty)
    }

    /// Le dossier des réunions manquait au moment du refus, et l'application s'est fermée avant son retour.
    @Test func unRefusSansDossierAttendSonRetour() throws {
        let reunions = racine.appending(path: "reunions", directoryHint: .isDirectory), ailleurs = racine.appending(path: "ailleurs")
        func ouvrir() throws -> RangementFichiers { try RangementFichiers(racine: reunions) }
        var r = Exemples.prete
        r.statut = .enregistrement
        do {
            let rangement = try ouvrir()
            try remplir(rangement, r, avecTexte: false)
            try fichiers.moveItem(at: reunions, to: ailleurs)
            #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.noterLeRefus(r.id, le: r.debut + 5) }
        }
        // Une ouverture sans lui n'oublie rien.
        do { try ouvrir().reprendre() }
        try fichiers.removeItem(at: reunions)
        try fichiers.moveItem(at: ailleurs, to: reunions)
        let rangement = try ouvrir()
        try rangement.reprendre()
        let refusee = try rangement.reunion(r.id)
        #expect(refusee.statut == .refusee && refusee.refuseLe == r.debut + 5)
        #expect(try fichiers.contentsOfDirectory(atPath: racine.path) == ["reunions"])
    }

    /// Le même cas quand le lancement n'a rien pu écrire : la purge ne le prend pas pour une coupure.
    @Test func unRefusJamaisRangeEstSupprimeParLaPurge() throws {
        let rangement = try ouvrir()
        var r = Exemples.prete
        (r.statut, r.refuseLe) = (.enregistrement, r.debut + 5)
        try dater(remplir(rangement, r, avecTexte: false), Exemples.jour)
        try rangement.purger(maintenant: septJours, nil)
        #expect(try restes().isEmpty)
    }

    // MARK: Dossier déplacé

    /// Un faux dossier au même endroit ferait passer toutes les réunions pour supprimées, puis elles reviendraient.
    @Test func unAutreDossierAuMemeEndroitNEstPasLeNotre() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id, ailleurs = racine.appendingPathExtension("ailleurs")
        try remplir(rangement)
        let avant = try restes()
        try fichiers.moveItem(at: racine, to: ailleurs)
        for faux in [false, true] {
            if faux { try rangement.dossier(id).ecrire(Exemples.mots, .mots) }
            #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.inventaire() }
            #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.supprimer(id) }
            #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.reunion(id) }
            #expect(throws: ErreurReunions.dossierIntrouvable) { try rangement.creer(Exemples.enPreparation) }
        }
        try fichiers.removeItem(at: racine)
        try fichiers.moveItem(at: ailleurs, to: racine)
        #expect(try restes() == avant && rangement.inventaire().reunions == [Exemples.prete])
    }

    // MARK: Purger

    let septJours = Exemples.jour + 7 * 86_400

    @Test(arguments: [true, false]) func apresSeptJoursAucunSonNeReste(_ avecTexte: Bool) throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement, avecTexte: avecTexte), avant = try restes()
        try rangement.purger(maintenant: septJours - 1, nil)
        #expect(try restes() == avant)
        let depart = Date.now
        try rangement.purger(maintenant: septJours, nil)
        let textes: Set = ["transcription.json", "comptes-rendus/1.json", "morceaux/1/1.json"]
        #expect(try restes(d.url) == Set(["reunion.json", "notes.txt"]).union(avecTexte ? textes : []))
        let supprimeLe = try #require(try rangement.inventaire().reunions[0].sonSupprimeLe)
        // L'heure vraie, et non celle de la purge, qui prend de l'avance.
        #expect(supprimeLe >= depart - 1 && supprimeLe <= .now)
        // Des extraits revenus seuls repartent sans changer cette date.
        try d.ecrire(Exemples.mots, .mots)
        try rangement.purger(maintenant: septJours, nil)
        #expect(!d.existe(.mots))
        #expect(try rangement.inventaire().reunions[0].sonSupprimeLe == supprimeLe)
        #expect(rangement.presence(id).transcription == avecTexte)
    }

    /// Mac à la mauvaise date pendant la réunion : le son serait gardé jusqu'à cette date-là.
    @Test func uneHorlogeEnAvanceNeGardePasLeSon() throws {
        let rangement = try ouvrir(), plusTard = Date.now + 365 * 86_400
        let r = Reunion(titre: "Dans un an", debut: plusTard, statut: .acceptee, prises: [])
        let d = try remplir(rangement, r)
        try fichiers.setAttributes([.creationDate: plusTard], ofItemAtPath: d.url.path)
        try rangement.purger(maintenant: .now, nil)
        #expect(rangement.presence(r.id).son && rangement.purges(r, maintenant: .now, nil).isEmpty)
        #expect(rangement.purges(r, maintenant: .now + 7 * 86_400, nil) == [.son])
        // Le compte part de ce jour-là, écrit sur le disque : il ne recommence pas à chaque purge.
        #expect(try #require(fichiers.attributesOfItem(atPath: d.url.path)[.creationDate] as? Date) <= .now)
        try rangement.purger(maintenant: .now + 7 * 86_400, nil)
        #expect(!rangement.presence(r.id).son && rangement.presence(r.id).transcription)
    }

    /// Moteur tué en pleine écriture : ce reste contient du texte, et le lancement suivant peut être loin.
    @Test func laPurgeEffaceLesRestesSansToucherACeQuiSEcrit() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement)
        let vieux = d.url.appending(path: ".transcription.json.partiel"), recent = d.url(.voix).appending(path: ".mots.json.partiel")
        for u in [vieux, recent] { try Data("texte".utf8).write(to: u) }
        try fichiers.setAttributes([.modificationDate: Date.now - 2 * Seuils.purge], ofItemAtPath: vieux.path)
        try rangement.purger(maintenant: Exemples.jour, nil)
        #expect(!fichiers.fileExists(atPath: vieux.path) && fichiers.fileExists(atPath: recent.path))
        try Data("texte".utf8).write(to: vieux)
        try rangement.supprimerTranscription(id)
        #expect(try restes(d.url) == ["reunion.json", "notes.txt", "comptes-rendus/1.json"])
    }

    @Test func leSonDUneReunionAbimeePartAussi() throws {
        let rangement = try ouvrir()
        let d = try remplir(rangement)
        try abimer(d)
        try fichiers.setAttributes([.creationDate: Exemples.jour], ofItemAtPath: d.url.path)
        try rangement.purger(maintenant: septJours - 1, nil)
        #expect(rangement.presence(Exemples.prete.id).son)
        try rangement.purger(maintenant: septJours, nil)
        #expect(!rangement.presence(Exemples.prete.id).son && !rangement.presence(Exemples.prete.id).voix)
        #expect(rangement.presence(Exemples.prete.id).transcription)
        try rangement.purger(maintenant: Exemples.jour + 365 * 86_400, Exemples.conformite)
        #expect(try restes().isEmpty)
    }

    @Test func uneReunionQuiEchoueNArretePasLesAutres() throws {
        let rangement = try ouvrir()
        let toutes = [Exemples.prete, Exemples.enPreparation, Exemples.interrompue]
        for bloquee in toutes {
            for r in toutes { try remplir(rangement, r) }
            let son = rangement.dossier(bloquee.id).url(.son)
            try fichiers.setAttributes([.posixPermissions: 0o500], ofItemAtPath: son.path)
            #expect(throws: ErreurReunions.ecritureImpossible) { try rangement.purger(maintenant: septJours + 86_400, nil) }
            for r in toutes {
                #expect(rangement.presence(r.id).son == (r.id == bloquee.id))
                // Les extraits de la réunion bloquée partent quand même.
                #expect(!rangement.presence(r.id).voix)
            }
            try fichiers.setAttributes([.posixPermissions: 0o700], ofItemAtPath: son.path)
            for r in toutes { try rangement.supprimer(r.id) }
        }
    }

    @Test func leSonPartiEstDateMemeSiLesExtraitsResistent() throws {
        let rangement = try ouvrir(), id = Exemples.prete.id
        let d = try remplir(rangement), extraits = d.url(.extrait(.autres, Intervalle(0, 1))).deletingLastPathComponent()
        try fichiers.setAttributes([.posixPermissions: 0o500], ofItemAtPath: extraits.path)
        #expect(throws: ErreurReunions.ecritureImpossible) { try rangement.purger(maintenant: septJours, nil) }
        try fichiers.setAttributes([.posixPermissions: 0o700], ofItemAtPath: extraits.path)
        try rangement.purger(maintenant: septJours, nil)
        #expect(!rangement.presence(id).son && !rangement.presence(id).voix)
        #expect(try rangement.inventaire().reunions[0].sonSupprimeLe != nil)
    }

    /// L'horloge du Mac saute de huit jours, ou une réunion coupée reprend le septième : la date limite passe pendant que le son
    /// s'écrit. Une vraie coupure, elle, n'écrit plus rien, même si l'horloge avançait ce jour-là.
    @Test(arguments: [DossierReunion.Fichier.son(.moi, prise: 2), .son(.autres, prise: 2), .reunion], [-2.0, 30])
    func laPurgeNeTouchePasUnEnregistrementEnCours(_ ecrit: DossierReunion.Fichier, _ jours: Double) throws {
        let rangement = try ouvrir(), ancien = Date.now + jours * 86_400
        var r = Exemples.prete
        r.statut = .enregistrement
        let d = try remplir(rangement, r, avecTexte: false), avant = try restes()
        try dater(d, ancien)
        try fichiers.setAttributes([.modificationDate: Date.now], ofItemAtPath: d.url(ecrit).path)
        try rangement.purger(maintenant: septJours + 86_400, nil)
        #expect(try restes() == avant && rangement.inventaire().reunions == [r])
        try dater(d, ancien)
        try rangement.purger(maintenant: septJours + 86_400, nil)
        #expect(!rangement.presence(r.id).son && !rangement.presence(r.id).voix)
        #expect(try rangement.reunion(r.id).statut == .interrompue)
    }

    @Test func chaqueDelaiEstApplique() throws {
        let rangement = try ouvrir()
        func statut(_ s: Statut) -> Reunion {
            var r = Reunion(titre: s.rawValue, debut: Exemples.jour, statut: s, prises: Exemples.prete.prises)
            r.titre = s.rawValue
            return r
        }
        let refusee = statut(.refusee), coupee = statut(.interrompue), oubliee = statut(.enregistrement), bonne = statut(.acceptee)
        for r in [refusee, coupee, oubliee, bonne] { try dater(remplir(rangement, r), Exemples.jour) }
        func statuts() throws -> [String: Statut] {
            Dictionary(uniqueKeysWithValues: try rangement.inventaire().reunions.map { ($0.titre, $0.statut) })
        }
        try rangement.purger(maintenant: Exemples.jour + 2 * 86_400, nil)
        #expect(try statuts() == ["interrompue": .interrompue, "enregistrement": .enregistrement, "acceptee": .acceptee])
        try rangement.purger(maintenant: Exemples.jour + 6 * 86_400, nil)
        #expect(try statuts()["interrompue"] == .acceptee)
        // Coupure que le lancement n'a pas pu noter, par exemple sur un disque plein : son son part quand même.
        #expect(rangement.presence(oubliee.id).son)
        try rangement.purger(maintenant: septJours, nil)
        #expect(!rangement.presence(oubliee.id).son && !rangement.presence(oubliee.id).voix)
        try rangement.purger(maintenant: Exemples.jour + 90 * 86_400, Exemples.conformite)
        #expect(!rangement.presence(bonne.id).transcription && rangement.presence(bonne.id).versions == [1])
        try rangement.purger(maintenant: Exemples.jour + 365 * 86_400, Exemples.conformite)
        #expect(try restes().isEmpty)
    }
}
