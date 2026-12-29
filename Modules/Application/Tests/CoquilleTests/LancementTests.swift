import AppKit
import Doublures
import Foundation
import Noyau
import Testing

@testable import Coquille

@MainActor @Suite(.timeLimit(.minutes(1))) struct LancementTests {
    @Test func unProfilInvalideInterditTouteOuvertureDeDonnees() throws {
        let banc = try Banc()
        banc.moyens.usage = nil
        #expect(throws: ProfilInvalide.self) { try banc.ouvrir() }
        #expect(!FileManager.default.fileExists(atPath: banc.moyens.reunions.path))
        banc.moyens.usage = .personnel
        let a = try banc.ouvrir()
        #expect(a.contexte.usage == .personnel && a.contexte.conformite == nil)
        #expect(a.catalogue.reunions.isEmpty && a.catalogue.problemes.isEmpty)
    }

    @Test func uneSecondeCopieEstRefusee() throws {
        let banc = try Banc(), a = try banc.ouvrir()
        let refus = #expect(throws: ErreurReunions.dejaOuverte) { try banc.ouvrir() }
        #expect(try Refus(#require(refus), octetsLibres: .max).titre == "VoicePlume est déjà ouvert")
        #expect(a.catalogue.problemes.isEmpty)
    }

    @Test func unDossierInaccessibleLeDit() throws {
        let banc = try Banc()
        // Un fichier à la place du dossier.
        try Data().write(to: banc.moyens.reunions)
        let erreur = #expect(throws: (any Error).self) { try banc.ouvrir() }
        #expect(try Refus(#require(erreur), octetsLibres: .max).titre == "Vos réunions ne s'ouvrent pas")
    }

    @Test func lesPagesDeRefusSontDifferentes() {
        let refus = [ErreurReunions.dejaOuverte, .dossierIntrouvable, .disquePlein].map { Refus($0, octetsLibres: .max) }
        #expect(Set(refus.map(\.titre)).count == 3)
        #expect(Refus(CocoaError(.fileWriteNoPermission), octetsLibres: .max) == refus[1])
        // macOS ne dit pas toujours que le disque est plein : mesuré, il répond parfois « erreur inconnue ».
        #expect(Refus(CocoaError(.fileWriteUnknown), octetsLibres: 4096) == refus[2])
        #expect(Refus(ErreurReunions.dejaOuverte, octetsLibres: 0) == refus[0])
    }

    /// Le vocabulaire est vide au premier lancement, et rien n'est encore réglé.
    @Test func lePremierLancementEstVierge() throws {
        let banc = try Banc(), a = try Application(banc.moyens)
        #expect(a.catalogue.reglages == Reglages() && a.catalogue.reunions.isEmpty)
    }

    @Test func uneSuppressionCoupeeSeTermine() throws {
        let banc = try Banc(), reste = DossierReunion(racine: banc.moyens.reunions, id: Exemples.prete.id)
        try reste.ecrire(Exemples.prete, .reunion)
        // Texte à moitié écrit quand le Mac s'est éteint.
        let partiel = reste.url.appending(path: ".notes.txt.partiel")
        try Data("à moitié".utf8).write(to: partiel)
        let r = Reunion(titre: "À supprimer", debut: .now, statut: .aSupprimer, prises: [])
        let dossier = DossierReunion(racine: banc.moyens.reunions, id: r.id)
        try dossier.ecrire(r, .reunion)
        try dossier.ecrire(Exemples.transcription, .transcription)
        #expect(try banc.ouvrir().catalogue.reunions.map(\.id) == [Exemples.prete.id])
        #expect(!FileManager.default.fileExists(atPath: dossier.url.path) && !FileManager.default.fileExists(atPath: partiel.path))
    }

    /// Après un arrêt forcé, macOS laisse aux fichiers son la place réservée d'avance.
    @Test func lEnregistrementCoupeRendSaPlace() throws {
        let banc = try Banc()
        let r = Reunion(titre: "Coupée", debut: .now, prises: [PriseDeSon(numero: 1, debut: .now, prevenusLe: .now)])
        let dossier = DossierReunion(racine: banc.moyens.reunions, id: r.id), caf = dossier.url(.son(.moi, prise: 1))
        try dossier.ecrire(r, .reunion)
        try Disque.ecrire(FormatSon.enTete + Data(count: 10 * FormatSon.octetsParSeconde), caf)
        let fd = open(caf.path, O_WRONLY)
        var reserve = fstore_t(
            fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: 20 << 20, fst_bytesalloc: 0)
        #expect(fcntl(fd, F_PREALLOCATE, &reserve) != -1)
        close(fd)
        #expect(occupes(caf) > 20 << 20)
        let a = try banc.ouvrir()
        #expect(occupes(caf) < 1 << 20)
        #expect(a.catalogue[r.id]?.statut == .interrompue && a.catalogue[r.id]?.duree == 10)
    }

    private func occupes(_ url: URL) -> Int64 {
        var s = stat()
        return stat(url.path, &s) == 0 ? s.st_blocks * 512 : 0
    }

    // MARK: Dossier temporaire

    @Test func seulLeTemporaireDuConteneurEstVide() throws {
        let racine = URL.temporaryDirectory.appending(path: "temporaire-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: racine) }
        // Les deux formes données par macOS, puis le dossier de tous les programmes du Mac.
        let conteneurs = ["Library/Containers/local.reunions/Data/tmp", "T/local.reunions"].map { racine.appending(path: $0) }
        let mac = racine.appending(path: "T")
        for d in conteneurs + [mac] { try Disque.ecrire(Data("texte".utf8), d.appending(path: "dossier/reste.txt")) }
        let restes = { (d: URL) in try FileManager.default.contentsOfDirectory(atPath: d.path).sorted() }

        // Hors du bac à sable, puis avec l'identifiant d'une autre application.
        for conteneur in conteneurs {
            Application.viderLeTemporaire(conteneur, conteneur: nil)
            Application.viderLeTemporaire(conteneur, conteneur: "autre.application")
        }
        Application.viderLeTemporaire(mac, conteneur: "local.reunions")
        for conteneur in conteneurs {
            #expect(try restes(conteneur) == ["dossier"])
            Application.viderLeTemporaire(conteneur, conteneur: "local.reunions")
            #expect(try restes(conteneur).isEmpty)
        }
        #expect(try restes(mac) == ["dossier", "local.reunions"])
    }

    // MARK: Purge

    /// Un refus de la veille, noté sur le disque : la prochaine purge le supprime.
    private func refusDeLaVeille(_ banc: Banc) throws -> DossierReunion {
        let hier = Date.now - 86_400
        let r = Reunion(titre: "Refusée", debut: hier, statut: .refusee, prises: [PriseDeSon(numero: 1, debut: hier, prevenusLe: hier)])
        let dossier = DossierReunion(racine: banc.moyens.reunions, id: r.id)
        try dossier.ecrire(r, .reunion)
        return dossier
    }

    @Test func laPurgeRevientToutesLesHeures() async throws {
        let banc = try Banc(), a = try banc.ouvrir()
        a.entreDeuxPurges = .milliseconds(50)
        a.purger()
        for _ in 0..<2 {
            let refuse = try refusDeLaVeille(banc)
            #expect(await banc.attendre { !FileManager.default.fileExists(atPath: refuse.url.path) })
        }
    }

    @Test func leReveilPurgeSeulementSiLHeureEstPassee() async throws {
        let banc = try Banc(), a = try banc.ouvrir(), refuse = try refusDeLaVeille(banc)
        a.purgerSiBesoin()
        #expect(refuse.existe(.reunion))
        a.entreDeuxPurges = .zero
        a.purgerSiBesoin()
        #expect(!refuse.existe(.reunion))
    }

    @Test func plusAucunePurgeApresLaSortie() async throws {
        let banc = try Banc(), a = try banc.ouvrir()
        a.entreDeuxPurges = .milliseconds(50)
        a.purger()
        await a.arreter()
        let refuse = try refusDeLaVeille(banc)
        try await Task.sleep(for: .milliseconds(200))
        #expect(refuse.existe(.reunion) && banc.moteursVivants == 0)
    }

    // MARK: Quitter

    @Test func lExtinctionDuMacNePoseAucuneQuestion() {
        func quitter(_ raison: OSType?) -> NSAppleEventDescriptor {
            let e = NSAppleEventDescriptor(
                eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEQuitApplication), targetDescriptor: nil,
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if let raison { e.setAttribute(.init(enumCode: raison), forKeyword: AEKeyword(kAEQuitReason)) }
            return e
        }
        for raison in [kAEReallyLogOut, kAERestart, kAEShutDown].map({ OSType($0) }) { #expect(quitter(raison).fermeLeMac) }
        // « Quitter » du Dock, ou d'un autre programme.
        #expect(!quitter(nil).fermeLeMac && !quitter(OSType(kAEQuitAll)).fermeLeMac)
    }

    @Test func lOuvertureAvecLaSessionSeReconnait() {
        let e = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        #expect(!e.ouvreAvecLaSession)
        e.setParam(.init(enumCode: OSType(keyAELaunchedAsLogInItem)), forKeyword: AEKeyword(keyAEPropData))
        #expect(e.ouvreAvecLaSession)
    }

    @Test func laToucheRetourChoisitDeRester() {
        for q in [
            QuestionDeSortie.enregistrement(redige: true, limite: .now), .modifications, .arretee(Exemples.prete),
            .preparation(enCours: true, redige: true, limite: nil),
        ] {
            let boutons = q.fenetre.buttons
            #expect(boutons.map(\.title) == [q.rester, q.quitter] && boutons.map(\.keyEquivalent) == ["\r", ""])
        }
    }
}
