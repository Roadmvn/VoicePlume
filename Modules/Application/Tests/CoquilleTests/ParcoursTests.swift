import AppKit
import Doublures
import EcranInvisible
import Foundation
import Noyau
import Preparation
import SwiftUI
import Synchronization
import Testing

@testable import Coquille
@testable import EcransFiche
@testable import EcransReunions
@testable import EcransSeance

/// Toute l'application, sans fenêtre : ses vrais services, de vrais programmes et de vrais fichiers.
/// En série : ces tests lancent des moteurs et les comptent.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct ParcoursTests {
    @Test func profilPersonnelDuRappelALaReouverture() async throws {
        let banc = try Banc()
        banc.moyens.usage = .personnel
        let a = try banc.ouvrir(), seance = a.seance
        seance.demander(suiteDe: nil)
        seance.nombreSaisi = "4"
        await seance.confirmer()
        #expect(seance.enCours == nil && a.catalogue.reunions.isEmpty && !banc.enregistreur.actif)
        seance.accordPersonnel = true
        await seance.confirmer()
        try #require(await banc.attendre { seance.enCours != nil })
        let id = try #require(seance.enCours)
        #expect(a.catalogue[id]?.participantsPrevus == 4 && a.catalogue[id]?.noms.isEmpty == true)
        a.catalogue.noter("Brouillon privé personnel", pour: id)
        await seance.arreterEtRediger()
        a.contexte.atelier.insister(id)
        try #require(await banc.attendre { a.catalogue.presences[id]?.versions == [1] && a.contexte.atelier.etats[id] == nil })
        #expect(a.catalogue.presences[id]?.son == true)
        seance.demander(suiteDe: nil)
        #expect(!seance.accordPersonnel && seance.nombreSaisi.isEmpty)
        await seance.confirmer()
        #expect(a.catalogue.reunions.count == 1 && seance.enCours == nil)
        seance.renoncer()

        a.catalogue.toutEnregistrer()
        let photo = try banc.photographier(), dossier = DossierReunion(racine: photo, id: id)
        try vieillir(dossier, jours: 366)
        let suivante = try banc.ouvrir(dans: photo)
        let presence = try #require(suivante.catalogue.presences[id])
        #expect(!presence.son && !presence.voix && presence.transcription && presence.versions == [1])
        #expect(suivante.catalogue.notes[id] == "Brouillon privé personnel")
        #expect(suivante.catalogue[id]?.participantsPrevus == 4 && suivante.contexte.conformite == nil)

        let l = try #require(Lecture(suivante.contexte, reunion: id))
        l.charger()
        let choix = try #require(ChoixExport.depuis(.taches, dans: l))
        let document = banc.racine.appending(path: "taches.docx")
        let questions = Export.Questions(destination: { _ in document }, accepterLaSortie: { false }, choisirAilleurs: { false })
        try #require(await Export(l).lancer(choix, questions))
        let word = try NSAttributedString(url: document, options: [:], documentAttributes: nil).string
        #expect(word.contains("Renouveler le certificat") && word.contains("à vérifier"))
        for exclu in ["Brouillon privé personnel", "12 500 euros", "Questions restées ouvertes", "Le site est presque prêt."] {
            #expect(!word.contains(exclu), "\(exclu)")
        }
    }

    @Test func deLaVisioAuDocumentWord() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), c = a.contexte, catalogue = c.catalogue

        // Proposer si la personne l'a demandé, prévenir, enregistrer.
        catalogue.regler { $0.proposerADistance = true }
        banc.ecoute.visio(true)
        #expect(await banc.attendre { a.seance.etat == .proposee(application: "com.microsoft.teams2") })
        let id = try await banc.enregistrer(a)
        #expect(catalogue[id]?.statut == .enregistrement && catalogue[id]?.noms.isEmpty == true)
        catalogue.noter("Relancer Karim, témoin privé.", pour: id)

        // Arrêter, préparer. La visio retient la rédaction, jamais la transcription.
        await a.seance.arreterEtRediger()
        #expect(catalogue[id]?.duree == 90 && a.seance.suite == .enPreparation(id))
        #expect(await banc.attendre { c.atelier.etats[id] == EtatPreparation(etape: .rediger, activite: .enAttente(.visio)) })
        #expect(catalogue.transcription(id) == Exemples.transcription)
        #expect(a.questionDeSortie == .preparation(enCours: false, redige: true, limite: nil))
        banc.ecoute.visio(false)
        c.atelier.insister(id)
        #expect(await banc.attendre { catalogue.presences[id]?.versions == [1] && c.atelier.etats[id] == nil })

        // Lire, corriger.
        let lecture = try #require(Lecture(c, reunion: id))
        lecture.charger()
        #expect(lecture.compteRendu?.decisions.count == 2)
        lecture.corriger { (r: inout CompteRendu) in r.decisions[0].texte = "Le budget est validé à 13 000 euros." }
        lecture.corriger { (t: inout Transcription) in t.repliques[0].corriger("Bonjour à toutes et à tous.") }
        catalogue.toutEnregistrer()
        #expect(lecture.depassee && catalogue[id]?.revision == 2)

        // Nommer les voix : les extraits partent, le compte rendu suit sans être refait.
        let nommage = try #require(Nommage(c, reunion: id))
        #expect(nommage.voix.map(\.id) == [1, 2, 3])
        for (voix, nom) in [1: "Karim", 2: "Sophie", 3: "Karine"] { nommage.noms[voix] = nom }
        #expect(nommage.enregistrer())
        #expect(catalogue.presences[id]?.voix == false && lecture.participants == ["Antoine", "Karim", "Sophie", "Karine"])

        // Marquer comme relu : le son part, et la liste ne dit plus « Brouillon ».
        #expect(catalogue.presences[id]?.son == true && catalogue[id]?.reluLe == nil)
        lecture.marquerRelu()
        #expect(await banc.attendre { catalogue.presences[id]?.son == false })
        #expect(catalogue[id]?.sonSupprimeLe != nil && catalogue[id]?.reluLe != nil)

        // Chercher, demander.
        let trouvailles = try await c.recherche.chercher("13 000")
        #expect(trouvailles.map(\.partie) == [.compteRendu] && trouvailles.first?.reunion == id)
        guard case .trouvee(let texte, _) = try await c.atelier.demander("Qui renouvelle le certificat ?") else {
            throw ErreurReunions.moteur(.interne)
        }
        #expect(!texte.contains("témoin"))

        // Exporter en Word.
        let document = banc.racine.appending(path: "\(c.exportateur.nomDeFichier(lecture.reunion)).docx")
        let questions = Export.Questions(destination: { _ in document }, accepterLaSortie: { false }, choisirAilleurs: { false })
        #expect(await Export(lecture).lancer(ChoixExport(lecture.presence, partie: .complet), questions))
        let word = try NSAttributedString(url: document, options: [:], documentAttributes: nil).string
        for attendu in ["13 000 euros", "Bonjour à toutes et à tous.", "Karim", "relu par Antoine le"] { #expect(word.contains(attendu)) }
        #expect(!word.contains("témoin privé") && !word.contains("⟦") && !word.localizedCaseInsensitiveContains("visio"))

        // Tout est encore là à la réouverture, et rien ne se refait.
        let suivante = try banc.ouvrir(dans: banc.photographier())
        #expect(suivante.catalogue.compteRendu(id)?.decisions == lecture.compteRendu?.decisions && suivante.catalogue.notes[id] == "Relancer Karim, témoin privé.")
        #expect(suivante.contexte.atelier.etats.isEmpty && suivante.catalogue.problemes.isEmpty)
    }

    /// Le vrai découpage des voix, sur des mots et des tours lus dans les fichiers du moteur.
    @Test func ilManqueQuelquun() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), id = try await banc.reunionPrete(a)
        // Les mots du faux moteur ne couvrent que deux lignes. Un aperçu doit retrouver
        // une parole réellement visible pour la personne supplémentaire.
        let dossier = a.contexte.rangement.dossier(id)
        let phrases = Exemples.transcription.visibles.filter { $0.piste == .autres }
        let autres = PisteTranscrite(
            mots: phrases.map { Mot($0.texte, $0.debut, $0.fin) }, paroles: phrases.map { Intervalle($0.debut, $0.fin) })
        try dossier.ecrire(MotsTranscrits(moi: Exemples.mots.moi, autres: autres), .mots)
        let nommage = try #require(Nommage(a.contexte, reunion: id))
        #expect(nommage.etape == .nombre && nommage.peutAjouter)
        let fichiers = [DossierReunion.Fichier.reunion, .transcription, .mots, .separation]
        func contenu() throws -> [Data] { try fichiers.map { try Data(contentsOf: dossier.url($0)) } }
        let avant = try contenu()
        await nommage.preparerApercu(.autres)
        #expect(nommage.apercu?.passages.count == 4)
        #expect(try contenu() == avant)
        nommage.annulerApercu()
        #expect(try contenu() == avant)
        let reouverte = try banc.ouvrir(dans: banc.photographier())
        #expect(reouverte.catalogue.transcription(id) == Exemples.transcription)
        await reouverte.arreter()
        nommage.noms[1] = "Karim"
        await nommage.preparerApercu(.autres)
        #expect(nommage.apercu != nil)
        nommage.appliquerApercu()
        #expect(nommage.enregistrer())
        #expect(a.catalogue.transcription(id)?.variante == 1 && a.catalogue[id]?.noms[1] == "Karim")
        #expect(a.catalogue.compteRendu(id)?.revision == 1 && a.catalogue[id]?.revision == 2)
    }

    @Test(arguments: [false, true]) func selectionSurDisqueSansExtraits(ancienne: Bool) async throws {
        let initiale = ancienne ? 0 : 1
        let personne = ancienne ? "Antoine" : "Personne 1"
        let banc = try Banc()
        try banc.consigne("table")
        let a = try banc.ouvrir(), c = a.contexte
        a.seance.demander(suiteDe: nil)
        a.seance.nombreSaisi = ancienne ? "" : "2"
        await a.seance.confirmer()
        try #require(await banc.attendre { a.seance.enCours != nil })
        let id = try #require(a.seance.enCours)
        await a.seance.arreterEtRediger()
        c.atelier.insister(id)
        try #require(await banc.attendre { c.catalogue.presences[id]?.versions == [1] && c.atelier.etats[id] == nil })
        #expect(c.catalogue[id]?.participantsPrevus == (ancienne ? nil : 2) && c.catalogue[id]?.noms.isEmpty == true)
        let ligne = Replique(numero: 1, piste: .moi, voix: initiale, debut: 0.1, fin: 7, texte: "Tu viens ? Oui, merci. Très bien.")
        c.catalogue.corriger(Transcription(repliques: [ligne]), pour: id)
        c.catalogue.toutEnregistrer()
        let n = try #require(Nommage(c, reunion: id))
        try #require(n.enregistrer())
        let lecture = try #require(Lecture(c, reunion: id))
        lecture.charger()
        lecture.supprimerLeSon()
        try #require(await banc.attendre { c.catalogue.presences[id]?.son == false })
        #expect(lecture.participants == [personne])
        #expect(!lecture.presence.son && !lecture.presence.voix)
        let extrait = try #require(ligne.texte.range(of: "Oui, merci"))
        lecture.attribuer(ligne, selection: extrait, a: lecture.voixNouvelle, annulation: nil)
        c.catalogue.toutEnregistrer()
        let mots = try #require(lecture.transcription?.visibles)
        #expect(mots.count == 3 && mots.map(\.texte).joined() == ligne.texte)
        let auteur = try #require(mots.first { $0.voix != initiale })
        #expect(mots.map(\.voix) == [initiale, auteur.voix, initiale] && auteur.texte == "Oui, merci. ")
        let noms = try #require(Nommage(c, reunion: id))
        noms.noms[auteur.voix] = "Lou"
        try #require(noms.enregistrer())
        let autre = try banc.ouvrir(dans: banc.photographier())
        let relue = try #require(Lecture(autre.contexte, reunion: id))
        relue.charger()
        #expect(relue.reunion.participantsPrevus == (ancienne ? nil : 2) && relue.participants == [personne, "Lou"])
        #expect(relue.transcription?.visibles == mots && relue.depassee)
        let document = try autre.contexte.exportateur.word(relue.document(), .transcription)
        let word = try NSAttributedString(data: document, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
            documentAttributes: nil).string
        #expect(word.contains("Lou") && word.contains("Oui, merci.") && word.contains(personne))
        #expect(word.contains("Antoine") == ancienne)
        let recherches = try await autre.contexte.recherche.chercher("Lou")
        #expect(recherches.contains { $0.reunion == id && $0.partie == .participants })
        await autre.arreter()
        await a.arreter()
    }

    // MARK: Autour d'une table

    /// Un clic, trois personnes autour du Mac, le son du Mac jamais demandé : du micro au document, noms compris.
    @Test func autourDUneTableDuClicAuCompteRendu() async throws {
        let banc = try Banc()
        banc.sonDuMacAutorise = false
        try banc.consigne("table")
        let a = try banc.ouvrir(), c = a.contexte, catalogue = c.catalogue

        let id = try await banc.enregistrer(a), dossier = c.rangement.dossier(id)
        #expect(catalogue[id]?.visio == false && !a.seance.aDistance && a.seance.alerte == nil)
        #expect(!banc.enregistreur.sonDuMacOuvert && !a.seance.macEnregistre && catalogue.reglages.essaiVisio == nil)
        await a.seance.arreterEtRediger()
        for piste in Piste.allCases { #expect(FormatSon.duree(caf: dossier.url(.son(piste, prise: 1))) == 90) }
        #expect(try Data(contentsOf: dossier.url(.son(.autres, prise: 1))).dropFirst(FormatSon.enTete.count).allSatisfy { $0 == 0 })
        c.atelier.insister(id)
        #expect(await banc.attendre { catalogue.presences[id]?.versions == [1] && c.atelier.etats[id] == nil })
        #expect(catalogue.transcription(id) == Exemples.transcriptionDeTable)
        #expect(c.voixANommer(try #require(catalogue[id])))
        // Le faux moteur n'a pas de son à découper.
        let extraits = Set(Exemples.separationDeTable.variantes(.moi).flatMap(\.extraits.values))
        for e in extraits { try Disque.ecrire(SonWav.enTete(echantillons: 0), dossier.url(.extrait(.moi, e))) }

        // Un passage supprimé ne s'entend plus dans aucun extrait.
        let lecture = try #require(Lecture(c, reunion: id))
        lecture.charger()
        let passage = try #require(lecture.transcription?.repliques.first { $0.debut == 9 })
        Confirmation.passage(passage, lecture).action()
        #expect(extraits.contains { $0.debut < passage.fin && passage.debut < $0.fin })
        for e in extraits { #expect(dossier.existe(.extrait(.moi, e)) == (e.fin <= passage.debut || passage.fin <= e.debut)) }

        // Personne n'est supposé être le propriétaire : il se reconnaît, puis retrouve la quatrième personne.
        let nommage = try #require(Nommage(c, reunion: id))
        #expect(nommage.etape == .nombre && nommage.pistesARedecouper == [.moi] && !nommage.proprietairePresent)
        #expect(nommage.voix.map(\.id) == [1, 2, 3] && nommage.voix.allSatisfy(nommage.peutEtreMoi))
        await nommage.preparerApercu(.moi)
        #expect(nommage.apercu != nil)
        nommage.appliquerApercu()
        #expect(nommage.voix.map(\.id) == [1, 2, 3, 4])
        nommage.cEstMoi(nommage.voix[0])
        for (voix, nom) in [2: "Sophie", 3: "Karim", 4: "Karine"] { nommage.noms[voix] = nom }
        #expect(nommage.enregistrer())
        #expect(!dossier.presence.voix)

        // Le nom donné après coup est dans le compte rendu déjà écrit.
        lecture.charger()
        #expect(lecture.participants == ["Antoine", "Sophie", "Karim", "Karine"])
        lecture.marquerRelu()
        #expect(await banc.attendre { catalogue.presences[id]?.son == false })
        let document = banc.racine.appending(path: "table.docx")
        let questions = Export.Questions(destination: { _ in document }, accepterLaSortie: { false }, choisirAilleurs: { false })
        #expect(await Export(lecture).lancer(ChoixExport(lecture.presence, partie: .complet), questions))
        let word = try NSAttributedString(url: document, options: [:], documentAttributes: nil).string
        for attendu in ["Antoine le temps de renouveler", "relu par Antoine le", "Karine", "la réunion passe à dix heures"] {
            #expect(word.contains(attendu), "\(attendu)")
        }
        for exclu in ["⟦", "Personne 1", "Le stand est réservé", "à distance", "visio"] { #expect(!word.contains(exclu), "\(exclu)") }

        let suivante = try banc.ouvrir(dans: banc.photographier())
        #expect(suivante.catalogue[id] == catalogue[id] && suivante.contexte.atelier.etats.isEmpty && !suivante.attendUneReponse)
    }

    /// Le bouton de l'alerte ouvre le son du Mac en route, sans toucher à ce qui précède. Autorisé une fois, il s'enregistre dès le début
    /// de la réunion suivante.
    @Test func leSonDuMacAutoriseEnRouteSertAussiALaReunionSuivante() async throws {
        let banc = try Banc()
        banc.sonDuMacAutorise = false
        let a = try banc.ouvrir(), id = try await banc.enregistrer(a), dossier = a.contexte.rangement.dossier(id)
        banc.ecoute.visio(true)
        #expect(await banc.attendre { a.seance.alerte == .visioSansSon })
        a.seance.relancerLaVisio()
        #expect(await banc.attendre { banc.enregistreur.sonDuMacOuvert && a.seance.signaux.macOuvert })
        await a.seance.battre()
        #expect(a.catalogue.sonDuMacRecu && a.seance.macEnregistre)
        try banc.enregistreur.ecrire(10)
        await a.seance.arreterEtRediger()
        let mac = try Data(contentsOf: dossier.url(.son(.autres, prise: 1))).dropFirst(FormatSon.enTete.count)
        let avant = mac.prefix(90 * FormatSon.octetsParSeconde)
        #expect(avant.allSatisfy { $0 == 0 } && mac.dropFirst(avant.count).contains { $0 != 0 })
        await a.arreter()

        let suivante = try banc.ouvrir(dans: banc.photographier())
        _ = try await banc.enregistrer(suivante)
        #expect(banc.enregistreur.sonDuMacOuvert)
        await suivante.arreter()
    }

    // MARK: Refus et coupures

    @Test func unRefusSupprimeTout() async throws {
        let banc = try Banc(), a = try banc.ouvrir()
        #expect(await banc.attendre { a.contexte.atelier.mac == .pret })
        let id = try await banc.enregistrer(a)
        a.contexte.seance.refuser()
        #expect(await banc.attendre { a.seance.etat == .refus(id) && a.catalogue[id]?.statut == .refusee })
        // Aucun moteur ne touche au son tant que la personne n'a pas répondu.
        #expect(a.contexte.atelier.etats.isEmpty && banc.moteursVivants == 0)
        a.seance.toutSupprimer(id)
        #expect(a.catalogue.reunions.isEmpty && a.seance.etat == .repos)
        #expect(!FileManager.default.fileExists(atPath: a.contexte.rangement.dossier(id).url.path))
    }

    @Test func unRefusSansReponseRevientPuisToutPart() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), id = try await banc.enregistrer(a)
        a.contexte.seance.refuser()
        #expect(await banc.attendre { a.catalogue[id]?.statut == .refusee })
        let photo = try banc.photographier()
        #expect(try banc.ouvrir(dans: photo).seance.etat == .refus(id))
        // La carte promet vingt-quatre heures entières.
        try vieillir(DossierReunion(racine: photo, id: id), jours: 23.5 / 24)
        #expect(try banc.ouvrir(dans: copie(photo, banc)).seance.etat == .refus(id))
        try vieillir(DossierReunion(racine: photo, id: id), jours: 0.5 / 24)
        let lendemain = try banc.ouvrir(dans: copie(photo, banc))
        #expect(lendemain.catalogue.reunions.isEmpty && lendemain.seance.etat == .repos)
    }

    /// Le dossier des réunions manque quand quelqu'un refuse, l'application se ferme, puis il revient des jours plus tard.
    @Test func unRefusSansDossierNEstPasOublieEnQuittant() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), id = try await banc.enregistrer(a)
        let ailleurs = banc.racine.appending(path: "ailleurs", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: banc.moyens.reunions, to: ailleurs)
        a.contexte.seance.refuser()
        #expect(await banc.attendre { a.seance.etat == .refus(id) })
        await a.arreter()
        // Encore tenu par cette application, que l'essai ne peut pas fermer tout à fait.
        try FileManager.default.removeItem(at: ailleurs.appending(path: ".verrou"))
        let suivante = try banc.ouvrir(dans: ailleurs)
        #expect(suivante.catalogue[id]?.statut == .refusee && suivante.seance.etat == .refus(id))
        #expect(suivante.contexte.atelier.etats.isEmpty)
    }

    /// Le dossier des réunions manque à l'arrêt, puis revient pendant que le rappel de la réunion suivante est ouvert.
    @Test func laReunionRetrouveeAvecSonDossierEstPreparee() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), id = try await banc.enregistrer(a), reunions = banc.moyens.reunions
        let ailleurs = banc.racine.appending(path: "ailleurs", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: reunions, to: ailleurs)
        await a.seance.arreterEtRediger()
        a.seance.demander(suiteDe: nil)
        try FileManager.default.moveItem(at: ailleurs, to: reunions)
        a.catalogue.reessayer()
        await a.seance.battre()
        #expect(a.catalogue[id]?.statut == .acceptee && a.catalogue[id]?.duree == 90 && a.catalogue[id]?.versionVoulue == 1)
        #expect(a.seance.etat == .rappel(suiteDe: nil))
        let son = try FileManager.default.contentsOfDirectory(atPath: a.contexte.rangement.dossier(id).url(.son).path)
        #expect(!son.contains(".place"))
        await a.arreter()
    }

    /// L’autorisation du micro intervient entre le choix de la réunion et la confirmation de la prise.
    @Test(arguments: [false, true]) func apresUnRefusDuMicroLaBonneFicheRecoitLeSon(reprendre: Bool) async throws {
        final class Autorisation: Autorisations {
            let choix = Mutex<EtatMicro>(.refuse)
            func micro() -> EtatMicro { choix.withLock { $0 } }
            func demanderMicro() async -> EtatMicro { micro() }
            func ecouter(_ micro: Micro?) -> AsyncStream<Float> { FaussesAutorisations().ecouter(micro) }
            func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool { false }
        }
        let banc = try Banc()
        banc.ecoute.visio(true)
        let premiere = try banc.ouvrir(), id = try await banc.enregistrer(premiere)
        let copie = try banc.photographier()
        await premiere.arreter()

        let autorisation = Autorisation()
        banc.moyens.autorisations = autorisation
        banc.moyens.usage = .personnel
        banc.ecoute.visio(true, "us.zoom.xos")
        let a = try banc.ouvrir(dans: copie), s = a.seance
        a.contexte.ouvrirCeQuiAttend()
        try #require(a.catalogue[id]?.statut == .interrompue && s.visioEnCours)
        let fenetre = EcranInvisible(FenetrePrincipale(a.contexte) { _ in EmptyView() }, taille: CGSize(width: 900, height: 600))
        try fenetre.cliquer(reprendre ? "Autoriser le micro pour reprendre…" : "Nouvelle réunion…")
        #expect(s.etat == .rappel(suiteDe: reprendre ? id : nil))
        #expect(Accueil.microAAutoriser(a.contexte) && !s.accordPersonnel && !banc.enregistreur.actif)
        autorisation.choix.withLock { $0 = .autorise }
        #expect(!Accueil.microAAutoriser(a.contexte) && s.enCours == nil)
        s.accordPersonnel = true
        await s.confirmer()
        try #require(await banc.attendre { s.enCours != nil })
        let choix = try #require(s.enCours)
        #expect((choix == id) == reprendre)
        #expect(a.catalogue.reunions.count == (reprendre ? 1 : 2))
        a.catalogue.toutEnregistrer()
        let dossier = DossierReunion(racine: copie, id: id)
        let initiale = try dossier.lire(Reunion.self, .reunion)
        #expect(initiale.prises.map(\.numero) == (reprendre ? [1, 2] : [1]))
        #expect(initiale.statut == (reprendre ? .enregistrement : .interrompue))
        let prise = reprendre ? 2 : 1
        let cible = DossierReunion(racine: copie, id: choix)
        #expect(try cible.lire(Reunion.self, .reunion).id == choix)
        #expect(FormatSon.duree(caf: cible.url(.son(.moi, prise: prise))) == 90)
        await a.arreter()
    }

    @Test func uneCoupureSeReprendDansLaMemeReunion() async throws {
        let banc = try Banc(), premiere = try banc.ouvrir(), id = try await banc.enregistrer(premiere)
        try banc.enregistreur.ecrire(30)
        let photo = try banc.photographier()
        await premiere.arreter()

        let a = try banc.ouvrir(dans: photo)
        #expect(a.catalogue[id]?.statut == .interrompue && a.catalogue[id]?.duree == 120)
        #expect(a.attendUneReponse && a.contexte.atelier.etats.isEmpty)
        #expect(try await banc.enregistrer(a, suiteDe: id) == id)
        await a.seance.arreterEtRediger()
        #expect(a.catalogue[id]?.duree == 210 && a.catalogue[id]?.prises.map(\.numero) == [1, 2])
        #expect(a.catalogue[id]?.incidents.map(\.genre) == [.coupure] && a.catalogue[id]?.incidents.first?.fin != nil)
        a.contexte.atelier.insister(id)
        #expect(await banc.attendre { a.catalogue.presences[id]?.versions == [1] })
        #expect(a.catalogue.reunions.count == 1 && !a.attendUneReponse)
    }

    /// La question de suppression s'ouvre sur une réunion coupée, puis la carte reprend l'enregistrement.
    @Test func uneQuestionResteeOuverteNeSupprimePasLEnregistrementRepris() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), id = try await banc.enregistrer(a)
        banc.enregistreur.signaler(.arretForce(.ecritureImpossible))
        #expect(await banc.attendre { a.catalogue[id]?.statut == .interrompue && a.seance.enCours == nil })
        let question = Confirmation.supprimer(id, a.contexte)
        #expect(question.bouton != nil)
        #expect(try await banc.enregistrer(a, suiteDe: id) == id)
        question.action()
        #expect(a.catalogue[id]?.statut == .enregistrement)
        #expect(FileManager.default.fileExists(atPath: a.contexte.rangement.dossier(id).url.path))
        await a.seance.arreterEtRediger()
        #expect(a.catalogue[id]?.prises.count == 2)
    }

    /// Le dossier des réunions est parti ailleurs pendant qu'un moteur travaillait : le recréer couperait l'histoire en deux.
    @Test func unMoteurNeRecreePasLeDossierDisparu() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), id = try await banc.reunionPrete(a), m = banc.moyens
        let ailleurs = banc.racine.appending(path: "ailleurs", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: m.reunions, to: ailleurs)
        let lanceur = MoteurEnfant(programmes: m.moteurs, modeles: m.modeles, manifeste: m.manifeste)
        for await _ in lanceur.lancer(.transcrire(DossierReunion(racine: m.reunions, id: id))) {}
        #expect(!FileManager.default.fileExists(atPath: m.reunions.path))
        a.catalogue.reessayer()
        #expect(a.catalogue.probleme == .dossierIntrouvable)

        try FileManager.default.moveItem(at: ailleurs, to: m.reunions)
        a.catalogue.reessayer()
        #expect(a.catalogue.problemes.isEmpty && a.catalogue.compteRendu(id) != nil)
    }

    // MARK: Plusieurs réunions

    @Test func unNouvelEnregistrementArreteLaPreparation() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), etats = { a.contexte.atelier.etats }
        #expect(await banc.attendre { a.contexte.atelier.mac == .pret })
        try banc.consigne("muet")
        let premiere = try await banc.enregistrer(a)
        await a.seance.arreterEtRediger()
        #expect(await banc.attendre { banc.moteursVivants == 1 && etats()[premiere]?.activite == .enCours(part: 0.5, resteSecondes: nil) })

        let seconde = try await banc.enregistrer(a)
        #expect(banc.moteursVivants == 0 && etats()[premiere]?.activite == .enAttente(.enregistrement))
        try banc.consigne(nil)
        await a.seance.arreterEtRediger()
        for id in [premiere, seconde] { a.contexte.atelier.insister(id) }
        #expect(await banc.attendre { [premiere, seconde].allSatisfy { a.catalogue.presences[$0]?.versions == [1] } })
    }

    @Test func uneReunionSupprimeePendantSaPreparationNeRevientPas() async throws {
        let banc = try Banc(), a = try banc.ouvrir()
        #expect(await banc.attendre { a.contexte.atelier.mac == .pret })
        try banc.consigne("muet")
        let id = try await banc.enregistrer(a)
        await a.seance.arreterEtRediger()
        #expect(await banc.attendre { banc.moteursVivants == 1 })
        a.catalogue.supprimer(id)
        #expect(banc.moteursVivants == 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!FileManager.default.fileExists(atPath: a.contexte.rangement.dossier(id).url.path))
        #expect(a.catalogue.reunions.isEmpty && a.catalogue.illisibles.isEmpty && a.contexte.atelier.etats.isEmpty)
    }

    // MARK: Quitter

    @Test func quitterPendantUnEnregistrement() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), id = try await banc.enregistrer(a)
        let limite = try #require(a.catalogue[id]).debut.addingTimeInterval(7 * 86_400), question = try #require(a.questionDeSortie)
        #expect(question == .enregistrement(redige: true, limite: limite) && question.phrase.contains("Le compte rendu se préparera"))
        #expect(question.phrase.contains("avant le \(Horaire.jourEtMois(limite)) : ce jour-là, le son est supprimé"))
        a.catalogue.noter("Note tapée juste avant.", pour: id)
        await a.arreter()
        #expect(a.catalogue[id]?.statut == .acceptee && a.catalogue[id]?.duree == 90 && banc.moteursVivants == 0)

        let suivante = try banc.ouvrir(dans: banc.photographier())
        #expect(suivante.catalogue.notes[id] == "Note tapée juste avant." && !suivante.attendUneReponse)
        suivante.contexte.atelier.insister(id)
        #expect(await banc.attendre { suivante.catalogue.presences[id]?.versions == [1] })
    }

    @Test func quitterPendantUnePreparation() async throws {
        let banc = try Banc(), a = try banc.ouvrir()
        #expect(await banc.attendre { a.contexte.atelier.mac == .pret })
        #expect(a.questionDeSortie == nil)
        try banc.consigne("muet")
        let id = try await banc.enregistrer(a)
        await a.seance.arreterEtRediger()
        #expect(await banc.attendre { banc.moteursVivants == 1 })
        let limite = try #require(a.catalogue[id]).sonAuPlusTard
        #expect(a.questionDeSortie == .preparation(enCours: true, redige: true, limite: limite))
        await a.arreter()
        #expect(banc.moteursVivants == 0)

        try banc.consigne(nil)
        let suivante = try banc.ouvrir(dans: banc.photographier())
        suivante.contexte.atelier.insister(id)
        #expect(await banc.attendre { suivante.catalogue.presences[id]?.versions == [1] })
    }

    @Test func quitterSansRedactionNePrometQueLaTranscription() async throws {
        let banc = try Banc()
        banc.sansRedaction()
        let a = try banc.ouvrir()
        #expect(await banc.attendre { a.contexte.atelier.mac == .pret })
        try banc.consigne("muet")
        _ = try await banc.enregistrer(a)
        #expect(a.questionDeSortie?.phrase.contains("La transcription se préparera") == true)
        await a.seance.arreterEtRediger()
        #expect(await banc.attendre { banc.moteursVivants == 1 })
        #expect(a.questionDeSortie?.titre == "Une transcription se prépare")
        await a.arreter()
    }

    /// Le son part à sa date, même sans transcription : la personne l'apprend tant qu'elle peut encore agir.
    @Test func quitterApresUnEchecPrevientSiLeTexteManque() async throws {
        let banc = try Banc(), a = try banc.ouvrir()
        #expect(await banc.attendre { a.contexte.atelier.mac == .pret })
        try banc.consigne(CodeEchec.interne.rawValue)
        let id = try await banc.enregistrer(a), limite = try #require(a.catalogue[id]).sonAuPlusTard
        await a.seance.arreterEtRediger()
        #expect(await banc.attendre { a.contexte.atelier.etats[id]?.activite == .arretee(.interne) })
        // Rouvrir ne suffit pas : la question dit le geste qui relance la préparation.
        let question = try #require(a.questionDeSortie)
        #expect(question == .arretee(try #require(a.catalogue[id])) && question.titre.contains(a.catalogue[id]?.titre ?? "?"))
        #expect(question.phrase.contains("puis sur Réessayer") && question.phrase.contains("supprimé le \(Horaire.jourEtMois(limite))"))
        #expect(!question.phrase.contains("Rouvrez"))

        // Le texte est là : seule la rédaction manque, et rien ne se perd.
        try a.contexte.rangement.dossier(id).ecrire(Exemples.transcription, .transcription)
        a.contexte.atelier.examiner(id)
        a.contexte.atelier.insister(id)
        #expect(await banc.attendre { a.contexte.atelier.etats[id]?.activite == .arretee(.interne) })
        #expect(a.contexte.atelier.etats[id]?.etape == .rediger && a.questionDeSortie == nil)
    }

    // MARK: Le temps qui passe

    @Test func auBoutDeSeptJoursLeSonEstParti() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), id = try await banc.reunionPrete(a)
        #expect(a.catalogue.presences[id]?.son == true && a.catalogue.presences[id]?.voix == true)
        let photo = try banc.photographier(), dossier = DossierReunion(racine: photo, id: id)
        try vieillir(dossier, jours: 7)
        let plusTard = try banc.ouvrir(dans: photo)
        let restes = try #require(FileManager.default.enumerator(atPath: dossier.url.path)?.allObjects as? [String])
        #expect(!restes.contains { $0.hasSuffix(".caf") || $0.hasSuffix(".wav") || $0.hasPrefix("voix") })
        #expect(plusTard.catalogue.presences[id]?.versions == [1] && plusTard.catalogue.transcription(id) != nil)
        #expect(plusTard.catalogue[id]?.sonSupprimeLe != nil)

        // Durées de l'exemple : 90 jours pour la transcription, 365 pour la réunion.
        try vieillir(dossier, jours: 83)
        let trimestre = try banc.ouvrir(dans: try copie(photo, banc))
        #expect(trimestre.catalogue.transcription(id) == nil && trimestre.catalogue.compteRendu(id) != nil)
        try vieillir(dossier, jours: 275)
        #expect(try banc.ouvrir(dans: try copie(photo, banc)).catalogue.reunions.isEmpty)
    }

    /// `photo` est encore tenue par l'application précédente : la suivante ouvre une copie.
    private func copie(_ photo: URL, _ banc: Banc) throws -> URL {
        let copie = banc.racine.appending(path: "copie-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: photo, to: copie)
        return copie
    }

    @Test func uneCoupureSansReponseEstPreparee() async throws {
        let banc = try Banc(), premiere = try banc.ouvrir(), id = try await banc.enregistrer(premiere)
        let photo = try banc.photographier()
        await premiere.arreter()
        // Une première ouverture note la coupure, une seconde, cinq jours plus tard, la prépare.
        try vieillir(DossierReunion(racine: photo, id: id), jours: 5)
        let a = try banc.ouvrir(dans: photo)
        a.contexte.atelier.insister(id)
        #expect(await banc.attendre { a.catalogue.presences[id]?.versions == [1] })
        #expect(a.catalogue[id]?.statut == .acceptee)
    }
}
