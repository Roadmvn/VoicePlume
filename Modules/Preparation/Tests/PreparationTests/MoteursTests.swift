import Doublures
import Foundation
import Noyau
@testable import Preparation
import Soutien
import Synchronization
import Testing

private final class Drapeau: Sendable {
    private let etat = Mutex(false)
    var leve: Bool { etat.withLock { $0 } }
    func lever() { etat.withLock { $0 = true } }
}

extension Preparations {
    /// La même file avec de vrais programmes, tués pour de bon.
    @MainActor @Suite struct MoteursTests {
        /// Ce que la personne lit à la fin, sans les heures ni les identifiants tirés au hasard.
        struct Resultat: Equatable {
            let presence: Presence
            let mots: MotsTranscrits?
            let transcription: Transcription?
            let resume: String?
            let decisions: [String]?

            init(_ r: RangementSurDisque, _ id: UUID) throws {
                presence = r.presence(id)
                (mots, transcription) = (try r.mots(id), try r.transcription(id))
                let c = try r.compteRendu(id, version: 1)
                (resume, decisions) = (c?.resume, c?.decisions.map(\.texte))
            }
        }

        nonisolated static let etapes: [EtapePreparation] = [.transcrire, .separer, .rediger]

        /// Banc dont le Mac est déjà préparé : la consigne du test ne touche que les étapes.
        func bancPret() async throws -> Banc {
            let b = try Banc(vraisMoteurs: true)
            b.atelier.demarrer()
            try await attendre("Mac prêt") { b.atelier.mac == .pret }
            return b
        }

        func resultatSansCoupure() async throws -> Resultat {
            let b = try await bancPret()
            let id = try b.ajouter()
            b.atelier.examiner(id)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty }
            let r = try Resultat(b.disque, id)
            await b.fermer()
            return r
        }

        @Test func laSuiteCompletePasse() async throws {
            let r = try await resultatSansCoupure()
            #expect(r.presence == Presence(son: true, voix: true, mots: true, transcription: true, versions: [1]))
            #expect(r.transcription == Exemples.transcription && r.resume == Exemples.compteRendu.resume)
            #expect(enfants().isEmpty)
        }

        @Test(arguments: etapes) func unMoteurTueEstRelance(etape: EtapePreparation) async throws {
            let attendu = try await resultatSansCoupure()
            let b = try await bancPret()
            try b.consigne("muet")
            let id = try b.ajouter(faites: Self.etapes.filter { $0.rawValue < etape.rawValue })
            b.atelier.examiner(id)
            try await attendre("moteur au travail") { b.activite(id) == .enCours(part: 0.5, resteSecondes: nil) }
            #expect(b.atelier.etats[id]?.etape == etape)
            try b.consigne("")
            for pid in enfants() { kill(pid, SIGKILL) }
            try await attendre("réunion prête") { b.atelier.etats.isEmpty }
            #expect(try Resultat(b.disque, id) == attendu && b.catalogue[id]?.echec == nil)
            await b.fermer()
        }

        /// `kill -9` de l'application entière : son moteur s'arrête seul, et le lancement suivant reprend à la bonne étape.
        @Test(arguments: etapes) func uneApplicationTueeReprendAuLancementSuivant(etape: EtapePreparation) async throws {
            let attendu = try await resultatSansCoupure()
            let b = try await bancPret()
            await b.atelier.arreter()
            try b.consigne("muet")
            let id = try b.ajouter(faites: Self.etapes.filter { $0.rawValue < etape.rawValue })
            func application() throws -> Process {
                let p = Process()
                p.executableURL = Banc.produit("programme-d-essai")
                p.arguments = [b.reunions, b.modeles, b.moteurs].map(\.path)
                try p.run()
                return p
            }
            let premiere = try application()
            try await attendre("moteur de l'application") { !enfants(de: premiere.processIdentifier).isEmpty }
            let moteur = enfants(de: premiere.processIdentifier)[0]
            kill(premiere.processIdentifier, SIGKILL)
            try await attendre("moteur disparu avec l'application") { kill(moteur, 0) != 0 }

            try b.consigne("")
            let seconde = try application()
            try await attendre("fin du second passage") { !seconde.isRunning }
            #expect(seconde.terminationStatus == 0)
            #expect(try Resultat(b.disque, id) == attendu)
            await b.fermer()
        }

        /// Au retour de l'appel, le programme n'existe plus : la capture a le Mac pour elle.
        @Test func unEnregistrementTueLeMoteurAussitot() async throws {
            let b = try await bancPret()
            try b.consigne("muet")
            let id = try b.ajouter()
            b.atelier.examiner(id)
            try await attendre("moteur au travail") { b.activite(id) == .enCours(part: 0.5, resteSecondes: nil) }
            #expect(enfants().count == 1)
            let duree = ContinuousClock().measure { b.atelier.enregistrementEnCours(true) }
            #expect(enfants().isEmpty && duree < .seconds(1))
            await b.fermer()
        }

        /// Rien de la session ne doit arriver au moteur, ni se lire dans ses arguments, que les autres programmes voient.
        @Test func unMoteurNeRecoitQueLeNecessaire() async throws {
            let b = try Banc(vraisMoteurs: true), moteur = b.moteurs.appending(path: Programme.son.rawValue)
            try Data("#!/bin/sh\necho \"arguments=$#\" > \"$0.recu\"; /usr/bin/env >> \"$0.recu\"\n".utf8).write(to: moteur)
            for await _ in MoteurEnfant(programmes: b.moteurs, modeles: b.modeles, manifeste: b.manifeste).lancer(.chauffer(.son)) {}
            let recu = try String(contentsOf: moteur.appendingPathExtension("recu"), encoding: .utf8).split(separator: "\n")
            #expect(recu.first == "arguments=0")
            // Les trois premières viennent du script d'essai lui-même.
            let connues = ["PWD", "SHLVL", "_", "HOME", "CFFIXED_USER_HOME", "TMPDIR", "APP_SANDBOX_CONTAINER_ID"]
            #expect(recu.dropFirst().allSatisfy { ligne in connues.contains { ligne.hasPrefix("\($0)=") } })
            await b.fermer()
        }

        /// Des messages déjà arrivés et pas encore lus : l'annulation seule ne serait vue qu'à la lecture suivante.
        @Test func arreterEntreDeuxMessagesAbandonneLeFlux() {
            for _ in 0..<200 {
                let abandonne = Drapeau()
                let flux = AsyncStream<MessageMoteur> { suite in
                    suite.onTermination = { _ in abandonne.lever() }
                    for _ in 0..<50 { suite.yield(.avancement(0.5)) }
                }
                MoteurSuivi(flux).arreter()
                #expect(abandonne.leve)
            }
        }

        @Test func quitterNeLaisseAucunMoteur() async throws {
            let b = try await bancPret()
            try b.consigne("fige")
            let id = try b.ajouter()
            b.atelier.examiner(id)
            try await attendre("moteur au travail") { b.activite(id) == .enCours(part: 0.5, resteSecondes: nil) }
            await b.atelier.arreter()
            #expect(enfants().isEmpty)
            await b.fermer()
        }

        /// muet : vit sans avancer. fige : plus aucun message. tombe : disparaît.
        @Test(arguments: ["muet", "fige", "tombe"]) func unMoteurPerduEstTuePuisLEtapeSArrete(consigne: String) async throws {
            let b = try await bancPret()
            try b.consigne(consigne)
            let id = try b.ajouter()
            // Délais raccourcis pour le seul moteur perdu : un Mac chargé met plus longtemps à lancer un moteur qui marche.
            let presse = MoteurEnfant(programmes: b.moteurs, modeles: b.modeles, manifeste: b.manifeste, muet: 0.6, bloque: 1.2)
            let (atelier, catalogue) = b.rouvrir(lanceur: presse)
            atelier.demarrer()
            try await attendre("étape arrêtée") { atelier.etats[id]?.activite == .arretee(.interrompu) }
            #expect(catalogue[id]?.echec == Echec(etape: .transcrire, code: .interrompu, essais: 2))
            try await attendre("aucun moteur") { enfants().isEmpty }
            await atelier.arreter()
            try b.consigne("")
            b.catalogue.recharger()
            b.atelier.reessayer(id)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty }
            await b.fermer()
        }

        @Test func unModeleRemplaceNEstJamaisUtilise() async throws {
            let b = try Banc(vraisMoteurs: true)
            // Même taille, autre contenu : seule l'empreinte le voit.
            try Data("abd".utf8).write(to: b.modeles.appending(path: "parakeet-v3/a.bin"))
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("étape arrêtée") { b.activite(id) == .arretee(.modeleAbime) }
            #expect(b.disque.presence(id).mots == false)
            await b.fermer()
        }

        /// Un moteur qui crée des fichiers sans arrêt : supprimé pendant ce temps, le dossier ne doit pas réapparaître.
        @Test func uneReunionSupprimeeEnPleineRedactionNeRevientPas() async throws {
            let b = try await bancPret()
            try b.poser(Banc.produit("programme-d-essai"), comme: .texte)
            for _ in 0..<15 {
                let id = try b.ajouter(faites: [.transcrire, .separer]), dossier = b.disque.dossier(id)
                b.atelier.examiner(id)
                try await attendre("le moteur écrit") { dossier.existe(.morceau(version: 1, numero: 3)) }
                b.catalogue.supprimer(id)
                #expect(!FileManager.default.fileExists(atPath: dossier.url.path) && b.catalogue.probleme == nil)
                try await laisserPasser()
                #expect(!FileManager.default.fileExists(atPath: dossier.url.path) && b.atelier.etats.isEmpty)
            }
            await b.fermer()
        }
    }
}
