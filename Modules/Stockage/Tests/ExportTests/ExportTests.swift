import AppKit
import Doublures
import Export
import Foundation
import Noyau
import Testing

@MainActor @Suite struct ExportTests {
    /// Presse-papiers à part : celui de la personne n'est jamais touché.
    let pressePapiers = NSPasteboard(name: .init("export-tests-\(UUID().uuidString)"))
    let exportateur: ExportateurMac
    let tous: [Contenu] = [.compteRendu(detaille: false), .compteRendu(detaille: true), .transcription, .complet(detaille: true), .taches]

    init() { exportateur = ExportateurMac(pressePapiers: pressePapiers) }

    func document(
        _ reunion: Reunion = Exemples.prete, transcription: Transcription? = Exemples.transcription,
        compteRendu: CompteRendu? = Exemples.compteRendu, proprietaire: String = "Antoine Martin"
    ) -> DocumentReunion {
        DocumentReunion(
            reunion: reunion, transcription: transcription, compteRendu: compteRendu, notes: "Penser au chrysanthème.\nEt à Karim.",
            proprietaire: proprietaire)
    }

    func copie(_ d: DocumentReunion, _ c: Contenu) throws -> String {
        defer { pressePapiers.releaseGlobally() }
        exportateur.copier(d, c)
        return try #require(pressePapiers.string(forType: .string))
    }

    @Test func relectureDuTexteCorrige() throws {
        var r = Exemples.prete, c = Exemples.compteRendu
        r.revision = c.revision + 1
        c.reluLe = Exemples.jour
        c.revisionRelue = r.revision
        let texte = try copie(document(r, compteRendu: c), .compteRendu(detaille: false))
        #expect(texte.contains("relu par") && !texte.contains(TextesConformite.compteRenduDepasse))
        r.revision += 1
        let nouveau = try copie(document(r, compteRendu: c), .taches)
        #expect(!nouveau.contains("relu par") && nouveau.contains(TextesConformite.compteRenduDepasse))
    }

    @Test func unAncienCompteRenduNeSePartagePasCommeRelu() throws {
        var r = Exemples.prete, c = Exemples.compteRendu
        c.reluLe = Exemples.jour
        r.revision = c.revision + 1
        let doc = document(r, compteRendu: c)
        for partie in tous + [.notes] {
            let alerte = partie != .transcription && partie != .notes
            let copiee = try copie(doc, partie)
            #expect(copiee.contains(TextesConformite.compteRenduDepasse) == alerte)
            #expect(!copiee.contains("relu par"))
            if partie != .notes {
                let sortie = try relire(exportateur.word(doc, partie)).texte
                #expect(sortie.contains(TextesConformite.compteRenduDepasse) == alerte)
                #expect(!sortie.contains("chrysanthème"))
            }
        }
        #expect(try !copie(document(), .taches).contains(TextesConformite.compteRenduDepasse))
    }

    func relire(_ donnees: Data) throws -> (texte: String, proprietes: NSDictionary) {
        var proprietes: NSDictionary?
        let texte = try NSAttributedString(
            data: donnees, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: &proprietes)
        return (texte.string, try #require(proprietes))
    }

    /// Un fichier de l'archive Word, sans passer par la lecture d'Apple, qui pourrait cacher une propriété.
    func piece(_ nom: String, _ donnees: Data) throws -> String {
        let fichier = URL.temporaryDirectory.appending(path: "export-tests-\(UUID().uuidString).docx")
        try donnees.write(to: fichier)
        defer { try? FileManager.default.removeItem(at: fichier) }
        let programme = Process(), sortie = Pipe()
        programme.executableURL = URL(filePath: "/usr/bin/unzip")
        programme.arguments = ["-p", fichier.path, nom]
        programme.standardOutput = sortie
        try programme.run()
        return String(decoding: try #require(try sortie.fileHandleForReading.readToEnd()), as: UTF8.self)
    }

    @Test func leWordSeRelitAvecSesAccentsSaMentionEtSesMotsCles() throws {
        let donnees = try exportateur.word(document(), .complet(detaille: false))
        let (texte, proprietes) = try relire(donnees)
        for morceau in [
            "Ouverture de l'espace client", "10 novembre 2026", "Participants : Antoine, Karim, Sophie, Karine.",
            "Brouillon non relu. Rédigé avec une IA", "Questions restées ouvertes", "pour laisser à Karim le temps",
            "00:38 Karim", "Le site est presque prêt. Il reste le formulaire de livraison.",
        ] { #expect(texte.contains(morceau), "\(morceau)") }
        #expect(proprietes[NSAttributedString.DocumentAttributeKey.keywords] as? [String] == TextesConformite.motsCles)
        #expect(proprietes[NSAttributedString.DocumentAttributeKey.title] as? String == "Ouverture de l'espace client")
        let fiche = try piece("docProps/core.xml", donnees)
        #expect(fiche.contains("ai-generated") && fiche.contains("contenu généré par IA"))
        for balise in ["creator", "lastModifiedBy"] { #expect(!fiche.contains(try Regex("\(balise)[^>]*>[^<]"))) }
        #expect(!fiche.contains(NSUserName()) && !fiche.contains(NSFullUserName()))
    }

    @Test func leFichierDesTachesNeContientQueLesTachesEtLEntete() throws {
        let fichier = URL.temporaryDirectory.appending(path: "taches-\(UUID().uuidString).docx")
        defer { try? FileManager.default.removeItem(at: fichier) }
        try exportateur.word(document(), .taches).write(to: fichier, options: .atomic)
        let word = try relire(Data(contentsOf: fichier)).texte
        for texte in [word, try copie(document(), .taches)] {
            for attendu in [
                "Ouverture de l'espace client", "10 novembre 2026", "Participants : Antoine, Karim, Sophie, Karine.",
                "Tâches", "Renouveler le certificat du site", "au plus tard vendredi", "à vérifier", "Brouillon non relu.",
            ] {
                #expect(texte.contains(attendu), "\(attendu)")
            }
            for exclu in ["chrysanthème", "12 500 euros", "L'équipe prépare", "Le site est presque prêt", "Questions restées ouvertes"] {
                #expect(!texte.contains(exclu), "\(exclu)")
            }
        }
    }

    @Test func lesNotesNeSortentQueSurDemande() throws {
        for contenu in tous {
            #expect(try !relire(exportateur.word(document(), contenu)).texte.contains("chrysanthème"))
            #expect(try !copie(document(), contenu).contains("chrysanthème"))
            // Même quand il n'y a rien d'autre à montrer.
            #expect(try !copie(document(transcription: nil, compteRendu: nil), contenu).contains("chrysanthème"))
        }
        let notes = try copie(document(), .notes)
        #expect(notes.contains("Penser au chrysanthème.\nEt à Karim."))
        // Écrites par la personne : la mention serait fausse.
        #expect(!notes.contains("IA"))
        #expect(try !piece("docProps/core.xml", exportateur.word(document(), .notes)).contains("ai-generated"))
    }

    @Test func toutDocumentPorteLaMentionEtAucunNePorteDeMarque() throws {
        var relu = Exemples.compteRendu
        relu.reluLe = Exemples.jour
        for contenu in tous {
            let avant = try copie(document(), contenu), texte = try copie(document(compteRendu: relu), contenu)
            let compteRendu = contenu != .transcription
            #expect(avant.contains("Brouillon non relu. Rédigé avec une IA") == compteRendu)
            #expect(texte.contains("Compte rendu rédigé avec une IA") == compteRendu && !texte.contains("Brouillon"))
            #expect(texte.contains("relu par Antoine Martin le 10 novembre 2026.") == compteRendu)
            // Relire le compte rendu ne dit rien de la transcription : elle porte la sienne.
            let transcription = [.transcription, .complet(detaille: true)].contains(contenu)
            for t in [avant, texte] { #expect(t.contains(TextesConformite.mentionDeTranscription) == transcription) }
            #expect(!texte.contains("⟦"))
        }
        #expect(try copie(document(compteRendu: relu, proprietaire: " "), .taches).contains("relu par l'organisateur le"))
    }

    @Test func lesEchosNeSortentPas() throws {
        let texte = try copie(document(), .transcription)
        #expect(texte.components(separatedBy: "Le site est presque prêt.").count == 2)
        #expect(texte.contains("05:02 Sophie\nLes clients d'avant 2020") && !texte.contains("Décisions"))
    }

    @Test func leProprietaireSansNomPrendCeluiDesReglages() throws {
        for noms in [[1: "Karim"], [0: " ", 1: "Karim"]] {
            var r = Exemples.prete
            r.noms = noms
            let texte = try copie(document(r), .transcription)
            #expect(texte.contains("00:00 Antoine Martin\n") && texte.contains("01:50 Karim\n") && texte.contains("00:50 Personne 3\n"))
            #expect(!texte.contains("Moi"))
        }
    }

    @Test func lesTachesDisentQuiQuandEtCeQuiEstAVerifier() throws {
        let texte = try copie(document(), .taches)
        #expect(texte.contains("• Renouveler le certificat du site : Karim, au plus tard vendredi 20 novembre (01:50)\n"))
        #expect(texte.contains(
            "• Mettre à jour les mentions légales du site : responsable non précisé, date non précisée (05:02, à vérifier)\n"))
        #expect(!texte.contains("Résumé"))
    }

    @Test func laVersionEtLeModeleChangentLeContenuEtLOrdre() throws {
        let court = try copie(document(), .compteRendu(detaille: false)), long = try copie(document(), .compteRendu(detaille: true))
        #expect(court.contains("L'équipe prépare l'ouverture") && !court.contains("État du site"))
        #expect(long.contains("État du site\nLe site est presque prêt. Karim teste encore"))
        func place(_ titre: String, _ texte: String) throws -> String.Index { try #require(texte.range(of: "\n\(titre)\n")).lowerBound }
        #expect(try place("Résumé", court) < place("Décisions", court))
        let c = CompteRendu(
            version: 1, modele: ModeleCompteRendu.projet.id, revision: 1, creeLe: Exemples.jour, resume: "", sujets: [], decisions: [],
            questions: [], taches: [])
        let vide = try copie(document(compteRendu: c), .compteRendu(detaille: true))
        #expect(try place("Décisions", vide) < place("Résumé", vide))
        for phrase in [
            "Aucune décision relevée.", "Aucune question restée ouverte.", "Aucune tâche relevée.", "Il n'y a pas assez de paroles pour un résumé.",
        ] { #expect(vide.contains(phrase)) }
    }

    @Test func leNomDeFichierEstAcceptePartout() throws {
        func nom(_ titre: String) -> String {
            var r = Exemples.prete
            r.titre = titre
            return exportateur.nomDeFichier(r)
        }
        #expect(nom("Ouverture de l'espace client") == "2026-11-10 Ouverture de l'espace client")
        #expect(nom("Réunion du 10 novembre, 14:05") == "2026-11-10 Réunion du 10 novembre, 14h05")
        #expect(nom("Budget 2027/2028 :\n\"validé\" ?") == "2026-11-10 Budget 2027-2028 - validé")
        #expect(nom(" ... ") == "2026-11-10 Réunion")
        #expect(nom("../../secret") == "2026-11-10 -..-secret")
        let long = URL.temporaryDirectory.appending(path: nom(String(repeating: "été 👩‍👩‍👧 ", count: 60)) + ".docx")
        try Data().write(to: long)
        try FileManager.default.removeItem(at: long)
    }

    @Test func laCopieGardeLaMiseEnForme() throws {
        defer { pressePapiers.releaseGlobally() }
        exportateur.copier(document(), .taches)
        #expect(pressePapiers.data(forType: .rtf) != nil)
        exportateur.copier(texte: "Bonjour à tous")
        #expect(pressePapiers.string(forType: .string) == "Bonjour à tous" && pressePapiers.data(forType: .rtf) == nil)
    }

    /// Sans cette réserve, la copie partirait aussi vers l'iPhone et les autres Mac de la personne.
    @Test func chaqueCopieEstReserveeACeMac() {
        let espion = Espion(), exportateur = ExportateurMac(pressePapiers: espion)
        exportateur.copier(texte: "Bonjour à tous")
        exportateur.copier(document(), .complet(detaille: true))
        #expect(espion.gestes == ["réservé à ce Mac", "écrit", "réservé à ce Mac", "écrit"])
    }

    @Test func unDossierCopieEnLigneEstReconnu() throws {
        let base = URL.temporaryDirectory.appending(path: "export-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        func creer(_ chemin: String) throws -> URL {
            let u = base.appending(path: chemin, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            return u
        }
        let enLigne = try creer("Library/CloudStorage/OneDrive-Exemple/Comptes rendus")
        #expect(exportateur.sortDuMac(enLigne))
        #expect(exportateur.sortDuMac(try creer("Library/Mobile Documents/com~apple~CloudDocs")))
        let raccourci = base.appending(path: "OneDrive - Exemple")
        try FileManager.default.createSymbolicLink(at: raccourci, withDestinationURL: enLigne.deletingLastPathComponent())
        #expect(exportateur.sortDuMac(raccourci.appending(path: "Comptes rendus", directoryHint: .isDirectory)))
        #expect(!exportateur.sortDuMac(try creer("Documents/CloudStorage")))
    }

    /// Une petite image disque tient lieu de clé.
    @Test func unDisqueExterneEstReconnu() async throws {
        let cle = try await DisqueDEssai(megaoctets: 4), reconnu = exportateur.sortDuMac(cle.racine)
        try await cle.demonter()
        #expect(reconnu && !exportateur.sortDuMac(cle.racine))
    }
}

/// Garde l'option reçue, que macOS ne rend pas.
@MainActor private final class Espion: PressePapiers {
    private(set) var gestes: [String] = []

    func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int {
        gestes.append(options == .currentHostOnly ? "réservé à ce Mac" : "ouvert aux autres appareils")
        return 0
    }

    func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool {
        gestes.append("écrit")
        return true
    }
}
