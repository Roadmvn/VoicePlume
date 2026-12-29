import Doublures
import Foundation
import Noyau
@testable import Preparation
import Testing

extension Preparations {
    /// Les choix de la file, avec un moteur que le test conduit.
    @MainActor @Suite struct FileTests {
        // MARK: Ordre

        @Test func lesTextesPassentAvantLesComptesRendus() async throws {
            let b = try Banc()
            let recente = try b.ajouter(ilYA: 1), ancienne = try b.ajouter(ilYA: 5)
            b.atelier.demarrer()
            try await attendre("tout est prêt") { b.atelier.etats.isEmpty && b.atelier.mac == .pret }
            let (r, a) = (b.disque.dossier(recente), b.disque.dossier(ancienne))
            let d = DemandeDeRedaction(version: 1, revision: 1, modele: .equipe, noms: [0: "Antoine"])
            #expect(b.pilote.chauffes == [.son, .texte])
            #expect(b.pilote.etapes == [
                .transcrire(a), .separer(a, vocabulaire: []), .transcrire(r), .separer(r, vocabulaire: []), .rediger(a, d), .rediger(r, d),
            ])
            #expect(b.pilote.maximum == 1)
            #expect(b.catalogue.presences[ancienne]?.versions == [1])
            await b.fermer()
        }

        @Test func insisterFaitPasserUneReunionDevant() async throws {
            let b = try Banc()
            let ancienne = b.disque.dossier(try b.ajouter(ilYA: 5)), voulue = try b.ajouter(ilYA: 1)
            b.atelier.insister(voulue)
            b.atelier.demarrer()
            try await attendre("tout est prêt") { b.atelier.etats.isEmpty }
            #expect(b.pilote.etapes.firstIndex(of: .transcrire(ancienne)) == 3)
            await b.fermer()
        }

        @Test func rienNePartAvantLeDemarrageNiSansAccord() async throws {
            let b = try Banc()
            let id = try b.ajouter { $0.statut = .interrompue }
            b.atelier.examiner(id)
            b.atelier.insister(id)
            try await laisserPasser()
            #expect(b.pilote.chauffes.isEmpty && b.atelier.mac == .aPreparer)
            b.atelier.demarrer()
            try await attendre("Mac prêt") { b.atelier.mac == .pret }
            #expect(b.pilote.etapes.isEmpty && b.atelier.etats.isEmpty)
            b.catalogue.modifier(id) { $0.statut = .acceptee }
            b.atelier.examiner(id)
            try await attendre("réunion prête") { b.catalogue.presences[id]?.versions == [1] }
            await b.fermer()
        }

        @Test func uneCorrectionEnAttenteEstEcriteAvantLeMoteur() async throws {
            let b = try Banc()
            let id = try b.ajouter(faites: [.transcrire, .separer])
            var t = Exemples.transcription
            t.repliques[0].texte = "Corrigé"
            b.catalogue.corriger(t, pour: id)
            b.catalogue.regler { $0.vocabulaire = [Terme("Tilverne")] }
            b.atelier.demarrer()
            try await attendre("rédaction finie") { b.catalogue.presences[id]?.versions == [1] }
            #expect(try b.disque.transcription(id) == t)
            #expect(try b.disque.compteRendu(id, version: 1)?.revision == 2)
            let autre = try b.ajouter(faites: [.transcrire])
            b.atelier.examiner(autre)
            try await attendre("voix séparées") { b.pilote.etapes.contains(.separer(b.disque.dossier(autre), vocabulaire: [Terme("Tilverne")])) }
            await b.fermer()
        }

        // MARK: Enregistrement et visio

        @Test func unEnregistrementArreteLeMoteurPuisLEtapeEstRefaite() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .rester } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("transcription en cours") { b.activite(id) == .enCours(part: 0.5, resteSecondes: nil) }
            b.atelier.enregistrementEnCours(true)
            #expect(b.pilote.enCours == 0)
            #expect(b.activite(id) == .enAttente(.enregistrement) && b.atelier.attenteQuestion == .enregistrement)
            b.atelier.insister(id)
            b.atelier.demarrer()
            b.atelier.examiner(id)
            try await laisserPasser()
            #expect(b.pilote.etapes.count == 1)
            b.pilote.conduire { _ in .travailler }
            b.atelier.enregistrementEnCours(false)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty }
            // Un arrêt voulu n'est pas un échec.
            #expect(b.catalogue[id]?.echec == nil && b.pilote.etapes.count == 4)
            await b.fermer()
        }

        /// Le moteur avait fini d'écrire quand il a été arrêté : ce travail n'est pas refait.
        @Test func ceQuUnMoteurArreteAEcritCompte() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .rester } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("transcription en cours") { b.pilote.etapes.count == 1 }
            try b.disque.dossier(id).ecrire(Exemples.mots, .mots)
            b.atelier.enregistrementEnCours(true)
            b.atelier.enregistrementEnCours(false)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty }
            #expect(b.pilote.etapes.count == 3)
            await b.fermer()
        }

        @Test func unEnregistrementRetientAussiLaPreparationDuMac() async throws {
            let b = try Banc()
            b.atelier.enregistrementEnCours(true)
            b.atelier.demarrer()
            try await laisserPasser()
            #expect(b.pilote.chauffes.isEmpty && b.atelier.mac == .aPreparer)
            b.atelier.enregistrementEnCours(false)
            try await attendre("Mac prêt") { b.atelier.mac == .pret }
            await b.fermer()
        }

        @Test func uneVisioRetientLaRedactionSaufSiLaPersonneInsiste() async throws {
            let b = try Banc()
            b.ecoute.visio(true)
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("rédaction en attente") { b.atelier.etats[id] == EtatPreparation(etape: .rediger, activite: .enAttente(.visio)) }
            try await laisserPasser()
            #expect(b.pilote.etapes.count == 2)
            b.atelier.insister(id)
            try await attendre("rédaction finie") { b.catalogue.presences[id]?.versions == [1] }
            // L'insistance ne vaut que pour ce compte rendu.
            b.catalogue.modifier(id) { $0.versionVoulue = 2 }
            b.atelier.examiner(id)
            #expect(b.activite(id) == .enAttente(.visio))
            b.ecoute.visio(false)
            try await attendre("seconde version") { b.catalogue.presences[id]?.versions == [1, 2] }
            await b.fermer()
        }

        @Test(arguments: [false, true]) func uneVisioQuiCommenceArreteLaRedaction(insiste: Bool) async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .rester } else { .travailler } }
            let id = try b.ajouter(faites: [.transcrire, .separer])
            if insiste { b.ecoute.visio(true) }
            b.atelier.demarrer()
            if insiste { b.atelier.insister(id) }
            try await attendre("rédaction en cours") { b.pilote.etapes.count == 1 }
            b.ecoute.visio(true)
            if insiste {
                try await laisserPasser()
                #expect(b.pilote.enCours == 1)
            } else {
                try await attendre("rédaction arrêtée") { b.activite(id) == .enAttente(.visio) }
                #expect(b.pilote.enCours == 0)
            }
            await b.fermer()
        }

        // MARK: Mémoire

        @Test func laRedactionAttendLaPlacePuisRepartSeule() async throws {
            let b = try Banc()
            b.atelier.attenteMemoire = 0.01
            var demandee = 0, place = false
            b.atelier.aLaPlace = {
                demandee = $0
                return place
            }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("attente de mémoire") { b.atelier.etats[id] == EtatPreparation(etape: .rediger, activite: .enAttente(.memoire)) }
            try await laisserPasser()
            #expect(b.pilote.etapes.count == 2 && demandee == 4200 && b.atelier.attenteQuestion == .memoire)
            place = true
            try await attendre("rédaction finie") { b.catalogue.presences[id]?.versions == [1] }
            await b.fermer()
        }

        /// Cette mémoire sera rendue : la personne n'a aucune application à fermer.
        @Test func laPlacePriseParUnMoteurNEstPasUnManque() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .rester } else { .travailler } }
            b.atelier.aLaPlace = { _ in false }
            let ecrite = try b.ajouter(ilYA: 5, faites: [.transcrire, .separer])
            try b.ajouter(ilYA: 1)
            b.atelier.demarrer()
            try await attendre("transcription en cours") { b.pilote.etapes.count == 1 }
            #expect(b.activite(ecrite) == .enAttente(.tour))
            b.pilote.laisserFinir()
            try await attendre("attente de mémoire") { b.activite(ecrite) == .enAttente(.memoire) }
            await b.fermer()
        }

        @Test func insisterPasseOutreSaufAlerteCritique() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .rester } else { .travailler } }
            b.atelier.aLaPlace = { _ in false }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("attente de mémoire") { b.activite(id) == .enAttente(.memoire) }
            b.atelier.insister(id)
            try await attendre("rédaction en cours") { b.pilote.etapes.count == 3 }
            b.atelier.pression(.forte)
            #expect(b.pilote.enCours == 1)
            b.atelier.pression(.critique)
            #expect(b.pilote.enCours == 0 && b.activite(id) == .enAttente(.memoire) && b.catalogue[id]?.echec == nil)
            // L'alerte finie, il manque toujours de la place : la première insistance ne vaut plus.
            b.atelier.pression(.normale)
            #expect(b.activite(id) == .enAttente(.memoire))
            b.atelier.pression(.critique)
            b.atelier.insister(id)
            try await laisserPasser()
            #expect(b.pilote.etapes.count == 3)
            await b.fermer()
        }

        @Test func uneAlerteCritiqueLaisseFinirLaTranscription() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .rester } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("transcription en cours") { b.pilote.etapes.count == 1 }
            b.atelier.pression(.critique)
            #expect(b.pilote.enCours == 1)
            b.pilote.laisserFinir()
            try await attendre("texte lisible") { b.atelier.etats[id] == EtatPreparation(etape: .rediger, activite: .enAttente(.memoire)) }
            // L'alerte finie, rien d'autre à faire pour la personne.
            b.atelier.pression(.normale)
            try await attendre("rédaction finie") { b.catalogue.presences[id]?.versions == [1] }
            await b.fermer()
        }

        // MARK: Échecs

        @Test func deuxEchecsArretentLEtape() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .echouer(.sonIllisible) } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("étape arrêtée") { b.activite(id) == .arretee(.sonIllisible) }
            try await laisserPasser()
            #expect(b.pilote.etapes.count == 2)
            // Le son reste : aucun texte n'existe.
            #expect(b.catalogue.presences[id]?.son == true)

            let (atelier, _) = b.rouvrir()
            atelier.demarrer()
            try await laisserPasser()
            #expect(atelier.etats[id]?.activite == .arretee(.sonIllisible) && b.pilote.etapes.count == 2)
            await atelier.arreter()

            b.pilote.conduire { _ in .travailler }
            b.atelier.reessayer(id)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty }
            #expect(b.catalogue[id]?.echec == nil)
            await b.fermer()
        }

        /// Une version abandonnée après deux échecs : la suivante a droit à ses propres essais.
        @Test func unEchecNeCondamnePasLaDemandeSuivante() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .echouer(.reponseRefusee) } else { .travailler } }
            let id = try b.ajouter(faites: [.transcrire, .separer])
            b.atelier.demarrer()
            try await attendre("étape arrêtée") { b.activite(id) == .arretee(.reponseRefusee) }
            b.atelier.examiner(id)
            #expect(b.activite(id) == .arretee(.reponseRefusee))
            b.catalogue.modifier(id) { $0.versionVoulue = 0 }
            b.atelier.examiner(id)
            #expect(b.atelier.etats.isEmpty && b.catalogue[id]?.echec == nil)
            b.pilote.conduire { _ in .travailler }
            b.catalogue.modifier(id) { $0.versionVoulue = 1 }
            b.atelier.examiner(id)
            try await attendre("rédaction finie") { b.catalogue.presences[id]?.versions == [1] }
            await b.fermer()
        }

        @Test func unEchecNeBloquePasLesAutresReunions() async throws {
            let b = try Banc()
            let mauvaise = try b.ajouter(ilYA: 9), bonne = try b.ajouter(ilYA: 1)
            let dossier = b.disque.dossier(mauvaise)
            b.pilote.conduire { $0 == .transcrire(dossier) ? .echouer(.sonIllisible) : .travailler }
            b.atelier.demarrer()
            try await attendre("l'autre est prête") { b.catalogue.presences[bonne]?.versions == [1] }
            #expect(b.activite(mauvaise) == .arretee(.sonIllisible))
            await b.fermer()
        }

        /// Dossier des réunions déplacé pendant le calcul : l'étape attend son retour, sans tourner en rond ni passer pour ratée.
        @Test func leDossierDisparuNeCompteNiCommeUnEchecNiCommeUnEssai() async throws {
            let b = try Banc(), ailleurs = b.racine.appending(path: "ailleurs")
            b.pilote.conduire { if case .transcrire = $0 { .rester } else { .travailler } }
            b.atelier.demarrer()
            let id = try b.ajouter()
            b.atelier.examiner(id)
            for tour in 1...3 {
                try await attendre("transcription en cours") { b.pilote.etapes.count == tour }
                try FileManager.default.moveItem(at: b.reunions, to: ailleurs)
                b.pilote.faireEchouer()
                try await attendre("dossier introuvable") { b.catalogue.probleme == .dossierIntrouvable }
                try await laisserPasser()
                #expect(b.pilote.etapes.count == tour && b.activite(id) == .enAttente(.tour))
                try FileManager.default.moveItem(at: ailleurs, to: b.reunions)
                if tour == 3 { b.pilote.conduire { _ in .travailler } }
                b.catalogue.reessayer()
                b.atelier.demarrer()
            }
            try await attendre("réunion prête") { b.catalogue.presences[id]?.versions == [1] }
            #expect(b.catalogue[id]?.echec == nil && b.catalogue.problemes.isEmpty)
            await b.fermer()
        }

        @Test func unMoteurQuiNEcritRienNeTournePasSansFin() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .mentir } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("étape arrêtée") { b.atelier.etats[id] == EtatPreparation(etape: .rediger, activite: .arretee(.interne)) }
            #expect(b.pilote.etapes.count == 4)
            await b.fermer()
        }

        /// La fiche ne peut pas garder l'échec : la file doit s'en souvenir seule.
        @Test func unDisquePleinNeFaitPasTournerEnRond() async throws {
            var c = RangementEnMemoire.Contenu(Exemples.enPreparation)
            (c.transcription, c.controle) = (Exemples.transcription, Exemples.controle)
            let memoire = RangementEnMemoire([c]), id = Exemples.enPreparation.id
            let b = try Banc(rangement: memoire)
            defer { try? FileManager.default.removeItem(at: memoire.dossier(id).url.deletingLastPathComponent()) }
            b.pilote.conduire { if case .rediger = $0 { .echouer(.disquePlein) } else { .travailler } }
            b.atelier.demarrer()
            b.atelier.enregistrementEnCours(true)
            memoire.simulerDisquePlein(true)
            b.atelier.enregistrementEnCours(false)
            try await attendre("étape arrêtée") { b.atelier.etats[id]?.activite == .arretee(.disquePlein) }
            try await laisserPasser()
            #expect(b.catalogue.probleme == .disquePlein && b.pilote.etapes.count == 2 && b.catalogue[id]?.echec == nil)
            await b.fermer()
        }

        // MARK: Suppressions

        @Test func supprimerUneReunionArreteSonMoteurEtLaisseVivreLesAutres() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .rester } else { .travailler } }
            let lue = try b.ajouter(ilYA: 5), autre = try b.ajouter(ilYA: 1)
            b.atelier.demarrer()
            try await attendre("transcription en cours") { b.pilote.enCours == 1 && b.pilote.etapes.count == 1 }
            b.catalogue.supprimer(autre)
            #expect(b.pilote.enCours == 1)
            b.pilote.conduire { _ in .travailler }
            b.catalogue.supprimer(lue)
            #expect(b.pilote.enCours == 0)
            try await attendre("plus rien à faire") { b.atelier.etats.isEmpty }
            #expect(b.pilote.etapes.count == 1)
            #expect(try FileManager.default.contentsOfDirectory(atPath: b.reunions.path).allSatisfy { UUID(uuidString: $0) == nil })
            await b.fermer()
        }

        /// La fiche du disque dit « à supprimer », celle de l'écran non : aucun moteur ne doit y retourner.
        @Test func uneSuppressionQuiEchoueNeRelanceAucunMoteur() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .rester } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("transcription en cours") { b.pilote.etapes.count == 1 }
            b.disque.refuserDeSupprimer(true)
            b.catalogue.supprimer(id)
            try await laisserPasser()
            b.atelier.examiner(id)
            b.atelier.reessayer(id)
            try await laisserPasser()
            #expect(b.pilote.etapes.count == 1 && b.pilote.enCours == 0 && b.atelier.etats.isEmpty)
            #expect(b.catalogue[id]?.statut == .aSupprimer && b.catalogue.probleme == .suppressionImpossible)
            b.disque.refuserDeSupprimer(false)
            b.catalogue.reessayer()
            #expect(b.catalogue[id] == nil && b.catalogue.probleme == nil)
            await b.fermer()
        }

        @Test func supprimerLaVersionEnCoursNeLaFaitPasReecrire() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .rester } else { .travailler } }
            let id = try b.ajouter(faites: [.transcrire, .separer])
            b.atelier.demarrer()
            try await attendre("rédaction en cours") { b.pilote.etapes.count == 1 }
            b.catalogue.supprimerCompteRendu(id, version: 1)
            try await attendre("plus rien à faire") { b.atelier.etats.isEmpty }
            #expect(b.pilote.etapes.count == 1 && b.pilote.enCours == 0)
            // Les morceaux contiennent du texte.
            #expect(!FileManager.default.fileExists(atPath: b.disque.dossier(id).url(.morceaux).path))
            await b.fermer()
        }

        // MARK: Son

        @Test func leSonAttendUnAccordEtPartAussitot() async throws {
            let b = try Banc()
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("réunion prête") { b.atelier.etats.isEmpty }
            #expect(b.disque.presence(id).son)
            // Aucun moteur n'est nécessaire : même un enregistrement ne le retient pas.
            b.atelier.enregistrementEnCours(true)
            b.catalogue.jeterLeSon(id)
            b.atelier.examiner(id)
            #expect(!b.disque.presence(id).son && b.catalogue.presences[id]?.son == false)
            #expect(b.catalogue[id]?.sonSupprimeLe != nil)
            await b.fermer()
        }

        @Test func leSonPartSansCouperLaRedaction() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .rester } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("rédaction en cours") { b.pilote.etapes.count == 3 }
            b.catalogue.jeterLeSon(id)
            b.atelier.examiner(id)
            #expect(!b.disque.presence(id).son && b.pilote.enCours == 1)
            #expect(FileManager.default.fileExists(atPath: b.disque.dossier(id).url(.morceaux).path))
            await b.fermer()
        }

        @Test func unSonQuOnNePeutPasSupprimerNeRetientPasLaRedaction() async throws {
            let b = try Banc()
            let id = try b.ajouter(faites: [.transcrire, .separer]) { $0.sonInutileLe = .now }
            b.disque.refuserDeSupprimer(true)
            b.atelier.demarrer()
            #expect(b.atelier.etats[id]?.etape == .rediger)
            try await attendre("rédaction finie") { b.catalogue.presences[id]?.versions == [1] }
            // La personne croit le son parti : l'échec reste à l'écran, sans dire que ses réunions ont disparu.
            #expect(b.atelier.etats[id] == EtatPreparation(etape: .supprimerSon, activite: .arretee(.interne)) && b.catalogue.probleme == nil)
            b.disque.refuserDeSupprimer(false)
            b.atelier.reessayer(id)
            #expect(!b.disque.presence(id).son && b.catalogue[id]?.sonSupprimeLe != nil && b.atelier.etats.isEmpty)
            await b.fermer()
        }

        @Test func sansTexteLisibleLeSonReste() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .echouer(.interne) } else { .travailler } }
            let sansTexte = try b.ajouter(ilYA: 3), abime = try b.ajouter(ilYA: 2, faites: [.transcrire, .separer])
            try Data("{".utf8).write(to: b.disque.dossier(abime).url(.transcription))
            for id in [sansTexte, abime] { b.catalogue.jeterLeSon(id) }
            b.atelier.demarrer()
            try await attendre("transcription arrêtée") { b.activite(sansTexte) == .arretee(.interne) }
            #expect(b.disque.presence(sansTexte).son && b.disque.presence(abime).son)
            await b.fermer()
        }

        @Test(arguments: [(true, false, false), (true, true, true), (false, false, true)])
        func lAutomatismeDemandeUnControleBon(actif: Bool, doute: Bool, reste: Bool) async throws {
            let b = try Banc()
            b.atelier.suppressionAutomatique = actif
            b.pilote.rendre(doute ? Exemples.controleADouter : Exemples.controle)
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("réunion prête") { b.atelier.etats.isEmpty && b.catalogue.presences[id]?.versions == [1] }
            #expect(b.disque.presence(id).son == reste)
            await b.fermer()
        }

        @Test func laDateLimiteEmporteLeSonEtArreteLeMoteur() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .rester } else { .travailler } }
            let id = try b.ajouter(ilYA: 7 * 24)
            b.atelier.demarrer()
            try await attendre("transcription en cours") { b.pilote.etapes.count == 1 }
            b.catalogue.purger(nil)
            b.atelier.demarrer()
            #expect(b.pilote.enCours == 0 && !b.disque.presence(id).son)
            try await laisserPasser()
            #expect(b.pilote.etapes.count == 1 && b.atelier.etats.isEmpty)
            await b.fermer()
        }

        // MARK: Compte rendu

        @Test func sansModeleLaPreparationSArreteAuTexte() async throws {
            let b = try Banc(redactions: [])
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("texte prêt") { b.atelier.etats.isEmpty && b.catalogue.presences[id]?.transcription == true }
            #expect(b.catalogue[id]?.versionVoulue == 0 && b.pilote.chauffes == [.son] && b.pilote.etapes.count == 2)
            #expect(!b.atelier.redactionPossible && !b.atelier.questionsPossibles && b.atelier.mac == .pret)
            await b.fermer()
        }

        @Test func uneInstallationAbimeeNeRenonceAAucunCompteRendu() async throws {
            let b = try Banc()
            let id = try b.ajouter(faites: [.transcrire, .separer])
            let (sansManifeste, _) = b.rouvrir(manifeste: .vide)
            sansManifeste.demarrer()
            #expect(sansManifeste.mac == .arrete(.modeleAbsent))
            await sansManifeste.arreter()
            b.catalogue.recharger()
            b.atelier.demarrer()
            try await attendre("rédaction finie") { b.catalogue.presences[id]?.versions == [1] }
            await b.fermer()
        }

        @Test(arguments: [(59.0, 0), (60.0, 1)]) func uneReunionTropCourteNAPasDeCompteRendu(parole: Double, versions: Int) async throws {
            let b = try Banc()
            b.pilote.rendre(Controle(parole: parole))
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("réunion prête") { b.atelier.etats.isEmpty && b.catalogue.presences[id]?.transcription == true }
            #expect(b.catalogue[id]?.versionVoulue == versions && b.catalogue.presences[id]?.versions.count == versions)
            await b.fermer()
        }

        @Test func uneVersionDemandeePendantLaRedactionEstFaiteEnsuite() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .rester } else { .travailler } }
            let id = try b.ajouter(faites: [.transcrire, .separer])
            b.atelier.demarrer()
            try await attendre("rédaction en cours") { b.pilote.etapes.count == 1 }
            b.catalogue.modifier(id) { ($0.versionVoulue, $0.modele) = (2, ModeleCompteRendu.projet.id) }
            b.atelier.examiner(id)
            #expect(b.pilote.enCours == 1)
            b.pilote.laisserFinir()
            try await attendre("seconde rédaction") { b.pilote.etapes.count == 2 }
            #expect(b.catalogue.presences[id]?.versions == [1] && b.catalogue[id]?.echec == nil)
            b.pilote.laisserFinir()
            try await attendre("deux versions") { b.catalogue.presences[id]?.versions == [1, 2] }
            #expect(try b.disque.compteRendu(id, version: 2)?.modele == "projet")
            await b.fermer()
        }

        @Test func uneRedactionDevenueInutileSArrete() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .rester } else { .travailler } }
            let id = try b.ajouter(faites: [.transcrire, .separer])
            b.atelier.demarrer()
            try await attendre("rédaction en cours") { b.pilote.etapes.count == 1 }
            b.catalogue.modifier(id) { $0.versionVoulue = 0 }
            b.atelier.examiner(id)
            #expect(b.pilote.enCours == 0 && b.atelier.etats.isEmpty)
            await b.fermer()
        }

        @Test func unMorceauNeSertQuePourLeMemeTexte() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .rediger = $0 { .rester } else { .travailler } }
            let id = try b.ajouter(faites: [.transcrire, .separer]), d = b.disque.dossier(id)
            b.atelier.demarrer()
            try await attendre("rédaction en cours") { b.pilote.etapes.count == 1 }
            try d.ecrire([1], .morceau(version: 1, numero: 0))

            // Des noms donnés entre-temps ne font rien perdre : la reprise garde ceux que le morceau cite.
            b.atelier.enregistrementEnCours(true)
            b.catalogue.modifier(id) { $0.noms[1] = "Karim" }
            b.atelier.enregistrementEnCours(false)
            try await attendre("reprise") { b.pilote.etapes.count == 2 }
            #expect(b.pilote.etapes[1] == b.pilote.etapes[0] && d.existe(.morceau(version: 1, numero: 0)))

            // Une réplique corrigée change les numéros sur lesquels les preuves s'appuient.
            b.atelier.enregistrementEnCours(true)
            b.catalogue.corriger(Exemples.transcription, pour: id)
            b.atelier.enregistrementEnCours(false)
            try await attendre("nouveau départ") { b.pilote.etapes.count == 3 }
            let corrigee = DemandeDeRedaction(version: 1, revision: 2, modele: .equipe, noms: [0: "Antoine", 1: "Karim"])
            #expect(b.pilote.etapes[2] == .rediger(d, corrigee))
            #expect(!d.existe(.morceau(version: 1, numero: 0)))

            // Une mise à jour peut changer la consigne ou le découpage.
            try d.ecrire([1], .morceau(version: 1, numero: 0))
            b.atelier.enregistrementEnCours(true)
            let temoin = d.url(.morceaux).appending(path: "demande.json")
            let ancien = try String(contentsOf: temoin, encoding: .utf8).replacing("\"versions\":\"", with: "\"versions\":\"0")
            try Data(ancien.utf8).write(to: temoin)
            b.atelier.enregistrementEnCours(false)
            try await attendre("nouveau départ") { b.pilote.etapes.count == 4 }
            #expect(!d.existe(.morceau(version: 1, numero: 0)))

            b.pilote.laisserFinir()
            try await attendre("rédaction finie") { b.atelier.etats.isEmpty }
            #expect(!FileManager.default.fileExists(atPath: d.url(.morceaux).path))
            // Une reprise ne mesure pas la vitesse du Mac.
            #expect(b.catalogue.reglages.vitesses.isEmpty)
            await b.fermer()
        }

        /// L'application a disparu entre le compte rendu et le ménage.
        @Test func desMorceauxOubliesPartentAuLancement() async throws {
            let b = try Banc()
            let d = b.disque.dossier(try b.ajouter(faites: [.transcrire, .separer]) { $0.versionVoulue = 0 })
            try d.ecrire([1], .morceau(version: 1, numero: 0))
            b.atelier.demarrer()
            #expect(!FileManager.default.fileExists(atPath: d.url(.morceaux).path))
            await b.fermer()
        }

        // MARK: Temps restant

        @Test func leTempsRestantVientDuneMesure() async throws {
            let b = try Banc()
            var heure = SuspendingClock.now
            b.atelier.heure = {
                heure += .seconds(30)
                return heure
            }
            let courte = try b.ajouter(ilYA: 9, minutes: 2)
            b.atelier.demarrer()
            try await attendre("courte prête") { b.catalogue.presences[courte]?.versions == [1] && b.atelier.etats.isEmpty }
            #expect(b.catalogue.reglages.vitesses.isEmpty)
            let longue = try b.ajouter(minutes: 10)
            b.atelier.examiner(longue)
            try await attendre("longue prête") { b.atelier.etats.isEmpty }
            // 30 s de calcul pour 10 minutes.
            #expect(b.catalogue.reglages.vitesses == [1: 3, 2: 3, 4: 3])
            b.pilote.conduire { _ in .rester }
            let suivante = try b.ajouter(minutes: 20)
            b.atelier.examiner(suivante)
            try await attendre("temps affiché") { b.activite(suivante) == .enCours(part: 0.5, resteSecondes: 30) }
            await b.fermer()
        }

        // MARK: Le Mac

        @Test func leMacNEstPrepareQuUneFoisParVersion() async throws {
            let b = try Banc()
            b.atelier.demarrer()
            #expect(b.atelier.mac == .enPreparation)
            try await attendre("Mac prêt") { b.atelier.mac == .pret }
            let (second, catalogue) = b.rouvrir()
            second.demarrer()
            #expect(second.mac == .pret && b.pilote.chauffes == [.son, .texte])
            await second.arreter()
            catalogue.regler { $0.modelesPrepares = "autre version" }
            let (troisieme, _) = b.rouvrir()
            troisieme.demarrer()
            try await attendre("Mac prêt de nouveau") { troisieme.mac == .pret }
            #expect(b.pilote.chauffes == [.son, .texte, .son, .texte])
            await troisieme.arreter()
            await b.fermer()
        }

        /// Le son a une date limite : le texte doit exister même si la rédaction est en panne.
        @Test func uneRedactionEnPanneNArretePasLesTextes() async throws {
            let b = try Banc()
            b.pilote.conduire { $0 == .chauffer(.texte) ? .echouer(.interrompu) : .travailler }
            let id = try b.ajouter(id: Exemples.prete.id)
            b.atelier.demarrer()
            try await attendre("rédaction arrêtée") { b.atelier.etats[id] == EtatPreparation(etape: .rediger, activite: .arretee(.interrompu)) }
            #expect(b.pilote.chauffes == [.son, .texte, .texte] && b.atelier.mac == .arrete(.interrompu))
            await #expect(throws: ErreurReunions.moteur(.interrompu)) { try await QuestionEnCours(b.atelier).reponse() }
            b.pilote.conduire { _ in .travailler }
            b.atelier.reessayer(id)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty && b.atelier.mac == .pret }
            await b.fermer()
        }

        @Test func desModelesManquantsSeDisentEtSeReparent() async throws {
            let b = try Banc()
            let fichier = b.modeles.appending(path: "voix/a.bin")
            try Data("ab".utf8).write(to: fichier)
            let id = try b.ajouter()
            b.atelier.demarrer()
            #expect(b.catalogue.probleme == .modelesManquants && b.atelier.mac != .pret)
            // La rédaction, complète, se prépare quand même.
            try await attendre("un seul moteur préparé") { b.pilote.chauffes == [.texte] && b.atelier.mac == .arrete(.modeleAbsent) }
            try await laisserPasser()
            #expect(b.activite(id) == .arretee(.modeleAbsent) && b.pilote.etapes.isEmpty && b.catalogue[id]?.echec == nil)
            try Data("abc".utf8).write(to: fichier)
            b.atelier.demarrer()
            #expect(b.catalogue.probleme == nil)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty }

            // Un fichier disparu puis remis peut être un autre, de la même taille : son contenu est à contrôler de nouveau.
            let avant = b.pilote.chauffes.count
            try FileManager.default.removeItem(at: fichier)
            b.atelier.demarrer()
            #expect(b.catalogue.probleme == .modelesManquants && b.atelier.mac == .arrete(.modeleAbsent))
            try Data("abc".utf8).write(to: fichier)
            b.atelier.demarrer()
            try await attendre("Mac prêt de nouveau") { b.atelier.mac == .pret }
            #expect(b.pilote.chauffes.dropFirst(avant) == [.son])
            await b.fermer()
        }

        /// Un modèle remplacé en route : le Mac est à contrôler de nouveau, la réunion n'y est pour rien.
        @Test func unModeleAbimeEnRouteArreteTout() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .transcrire = $0 { .echouer(.modeleAbime) } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("étape arrêtée") { b.activite(id) == .arretee(.modeleAbime) }
            #expect(b.pilote.etapes.count == 1 && b.catalogue[id]?.echec == nil && b.atelier.mac == .arrete(.modeleAbime))
            #expect(b.catalogue.reglages.modelesPrepares == nil && b.catalogue.probleme == .modelesAbimes)
            // Remis en place, puis contrôlé de nouveau.
            b.pilote.conduire { _ in .travailler }
            b.atelier.demarrer()
            #expect(b.catalogue.probleme == nil)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty && b.atelier.mac == .pret }
            await b.fermer()
        }

        /// Un disque plein ne fait pas oublier que des modèles manquent, et l'inverse.
        @Test func desModelesManquantsSurviventAUnAutreProbleme() async throws {
            let b = try Banc()
            try FileManager.default.removeItem(at: b.modeles.appending(path: "voix/a.bin"))
            b.atelier.demarrer()
            b.catalogue.signaler(.disquePlein)
            b.catalogue.reessayer()
            #expect(b.catalogue.problemes == [.modelesManquants])
            await b.fermer()
        }

        @Test func uneReunionDitQuElleAttendLaPreparationDuMac() async throws {
            let b = try Banc()
            b.pilote.conduire { if case .chauffer = $0 { .rester } else { .travailler } }
            let id = try b.ajouter()
            b.atelier.demarrer()
            #expect(b.activite(id) == .enAttente(.preparationDuMac) && b.atelier.attenteQuestion == .preparationDuMac)
            // Un enregistrement compte plus.
            b.atelier.enregistrementEnCours(true)
            #expect(b.activite(id) == .enAttente(.enregistrement) && b.atelier.attenteQuestion == .enregistrement)
            b.pilote.conduire { _ in .travailler }
            b.atelier.enregistrementEnCours(false)
            try await attendre("réunion prête") { b.atelier.etats.isEmpty && b.atelier.attenteQuestion == nil }
            await b.fermer()
        }

        // MARK: Veille du Mac

        /// Éveillé pendant une réunion seulement : ni pendant la préparation des modèles, ni après une fin, un arrêt ou une fermeture.
        @Test func leMacResteEveilleTantQuUneReunionSePrepare() async throws {
            let b = try Banc()
            b.pilote.conduire { _ in .rester }
            let id = try b.ajouter()
            b.atelier.demarrer()
            try await attendre("modèles en préparation") { b.pilote.chauffes == [.son] }
            try await laisserPasser()
            #expect(!macTenuEveille())
            b.pilote.conduire { if case .chauffer = $0 { .travailler } else { .rester } }
            b.pilote.laisserFinir()
            try await attendre("Mac tenu éveillé") { b.pilote.etapes.count == 1 && macTenuEveille() }
            b.atelier.enregistrementEnCours(true)
            try await attendre("Mac rendu pendant l'enregistrement") { !macTenuEveille() }
            b.atelier.enregistrementEnCours(false)
            try await attendre("Mac tenu éveillé") { macTenuEveille() }
            b.pilote.conduire { _ in .travailler }
            b.pilote.laisserFinir()
            try await attendre("Mac rendu à la fin") { b.atelier.etats[id] == nil && !macTenuEveille() }
            await b.fermer()
        }

        // MARK: Questions

        /// Une réunion prête, dont un passage répond à la question.
        func bancDeQuestions() async throws -> (Banc, UUID) {
            let b = try Banc()
            let id = try b.ajouter(faites: [.transcrire, .separer], id: Exemples.prete.id) { $0.versionVoulue = 0 }
            b.atelier.demarrer()
            try await attendre("Mac prêt") { b.atelier.mac == .pret }
            return (b, id)
        }

        @Test func uneQuestionPassePendantUneVisio() async throws {
            let (b, _) = try await bancDeQuestions()
            b.ecoute.visio(true)
            #expect(b.atelier.attenteQuestion == nil)
            guard case .trouvee(let texte, let preuves) = try await QuestionEnCours(b.atelier).reponse() else {
                Issue.record("rien trouvé")
                return
            }
            #expect(texte.contains("12 500 euros") && preuves.count == 1)
            await b.fermer()
        }

        @Test func sansPassageAucunMoteurNEstLance() async throws {
            let b = try Banc()
            b.atelier.demarrer()
            // Pas besoin d'attendre la fin d'un enregistrement pour dire qu'il n'y a rien.
            b.atelier.enregistrementEnCours(true)
            #expect(try await QuestionEnCours(b.atelier).reponse() == .pasTrouve)
            #expect(b.pilote.etapes.isEmpty)
            await b.fermer()
        }

        @Test func uneQuestionCoupeeParUnEnregistrementRecoitSaReponseApres() async throws {
            let (b, id) = try await bancDeQuestions()
            b.pilote.conduire { _ in .rester }
            let question = QuestionEnCours(b.atelier)
            try await attendre("question en cours") { b.pilote.etapes.count == 1 }
            #expect(b.atelier.attenteQuestion == .tour)
            b.atelier.enregistrementEnCours(true)
            #expect(b.pilote.enCours == 0)
            // Le texte cité disparaît pendant l'attente : il ne doit plus servir de réponse.
            b.catalogue.supprimerTranscription(id)
            try await laisserPasser()
            #expect(b.pilote.etapes.count == 1 && b.atelier.attenteQuestion == .enregistrement)
            b.pilote.conduire { _ in .travailler }
            b.atelier.enregistrementEnCours(false)
            #expect(try await question.reponse() == .pasTrouve)
            await b.fermer()
        }

        @Test func supprimerUnTexteReprendLaQuestionEnCours() async throws {
            let (b, id) = try await bancDeQuestions()
            b.pilote.conduire { _ in .rester }
            let question = QuestionEnCours(b.atelier)
            try await attendre("question en cours") { b.pilote.etapes.count == 1 }
            b.pilote.conduire { _ in .travailler }
            b.catalogue.supprimer(id)
            #expect(try await question.reponse() == .pasTrouve)
            await b.fermer()
        }

        @Test func lesQuestionsPassentUneParUneAvantLesReunions() async throws {
            let (b, _) = try await bancDeQuestions()
            b.pilote.conduire { _ in .rester }
            let premiere = QuestionEnCours(b.atelier)
            try await attendre("question en cours") { b.pilote.etapes.count == 1 }
            let seconde = QuestionEnCours(b.atelier), id = try b.ajouter()
            b.atelier.examiner(id)
            try await laisserPasser()
            for (rang, question) in [premiere, seconde].enumerated() {
                #expect(b.pilote.etapes.count == rang + 1)
                b.pilote.laisserFinir()
                #expect(try await question.reponse() != .pasTrouve)
                try await attendre("la suite") { b.pilote.etapes.count == rang + 2 }
            }
            #expect(b.pilote.etapes.last == .transcrire(b.disque.dossier(id)) && b.pilote.maximum == 1)
            await b.fermer()
        }

        @Test func uneQuestionAbandonneeArreteSonMoteur() async throws {
            let (b, _) = try await bancDeQuestions()
            b.pilote.conduire { _ in .rester }
            let question = QuestionEnCours(b.atelier)
            try await attendre("question en cours") { b.pilote.etapes.count == 1 }
            question.abandonner()
            await #expect(throws: CancellationError.self) { try await question.reponse() }
            #expect(b.pilote.enCours == 0 && b.atelier.attenteQuestion == nil)
            await b.fermer()
        }

        @Test func quitterRendLaMainAuxQuestions() async throws {
            let (b, _) = try await bancDeQuestions()
            b.pilote.conduire { _ in .rester }
            let question = QuestionEnCours(b.atelier)
            try await attendre("question en cours") { b.pilote.etapes.count == 1 }
            await b.atelier.arreter()
            await #expect(throws: ErreurReunions.moteur(.interrompu)) { try await question.reponse() }
            #expect(b.pilote.enCours == 0)
            // Posée trop tard, elle est refusée au lieu d'attendre sans fin.
            await #expect(throws: ErreurReunions.moteur(.interrompu)) { try await QuestionEnCours(b.atelier).reponse() }
            await b.fermer()
        }

        @Test func unEchecDeQuestionSeDit() async throws {
            let (b, _) = try await bancDeQuestions()
            b.pilote.conduire { _ in .echouer(.tropLong) }
            await #expect(throws: ErreurReunions.moteur(.tropLong)) { try await QuestionEnCours(b.atelier).reponse() }
            // Un modèle abîmé refuse aussi celles qui attendent, sans relancer de moteur.
            b.pilote.conduire { _ in .echouer(.modeleAbime) }
            let questions = [QuestionEnCours(b.atelier), QuestionEnCours(b.atelier)]
            for q in questions { await #expect(throws: ErreurReunions.moteur(.modeleAbime)) { try await q.reponse() } }
            #expect(b.pilote.etapes.count == 2 && b.atelier.mac == .arrete(.modeleAbime))
            await b.fermer()
        }
    }
}
