import Foundation
import Noyau
import Simulation
import Testing

@testable import Capture

private final class Repere {}

/// Le service complet, à la vitesse réelle, sur un Mac imaginaire.
@Suite(.timeLimit(.minutes(1))) struct EnregistreurMacTests {
    let essai = Essai()
    let mac = MaterielSimule()

    @Test func unePriseDeBoutEnBoutPuisUneSeconde() async throws {
        defer { essai.nettoyer() }
        let e = EnregistreurMac(mac)
        #expect(e.micros().map(\.id) == ["interne", "casque"])
        #expect(await e.arreter() == 0)
        for prise in 1...2 {
            let flux = try await e.demarrer(dans: essai.dossier, prise: prise, micro: nil, visio: nil, sonDuMac: true)
            try await attendre { e.niveaux.moi > 0 }
            let premierSon = e.niveaux.duree
            try await attendre { e.niveaux.duree > premierSon + 1.5 }
            await e.choisir(Micro(id: "casque", nom: "casque"))
            try await attendre { mac.actuel.ouvertures.last == "moi casque" }
            await #expect(throws: ErreurReunions.self) {
                _ = try await e.demarrer(dans: essai.dossier, prise: 9, micro: nil, visio: nil, sonDuMac: true)
            }
            let duree = await e.arreter()
            #expect(duree > 1.5 && duree == essai.dossier.duree(prise: prise))
            #expect(e.niveaux == Niveaux())
            #expect(await flux.tout.prefix(2) == [.ecoute(.microSeul), .micro(Micro(id: "interne", nom: "interne"))])
            #expect(abs(hauteur(seconde(try lire(essai.caf(.moi, prise: prise)), premierSon)) - 440) < 5)
            // Les appareils sont rendus peu après, sans que l'arrêt les ait attendus.
            try await attendre { mac.ouvertes(.moi) + mac.ouvertes(.autres) == 0 }
        }
        #expect(essai.fichiers.count == 4)
    }

    /// CoreAudio ne répond plus, à l'ouverture du micro ou à sa fermeture : l'arrêt rend la main et le son est gardé.
    @Test(arguments: [MaterielSimule.Blocage.ouvrir(.moi), .rendre(.moi)]) func larretNAttendPasCoreAudio(
        _ blocage: MaterielSimule.Blocage
    ) async throws {
        defer { essai.nettoyer() }
        let e = EnregistreurMac(mac)
        mac.changer { $0.blocages = [blocage] }
        _ = try await e.demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        if blocage == .rendre(.moi) { await e.relancer(.moi) }
        // La voix des autres est enregistrée quand même.
        try await attendre { e.niveaux.autres > 0 }
        let premierSon = e.niveaux.duree
        try await attendre { e.niveaux.duree > max(2, premierSon + 1.5) }
        // Un arrêt qui attendrait CoreAudio ferait échouer cet essai au lieu de le bloquer.
        let secours = Task { [mac] in
            try await Task.sleep(for: .seconds(20))
            mac.changer { $0.blocages = [] }
        }
        defer { secours.cancel() }
        let duree = await e.arreter()
        #expect(mac.actuel.blocages == [blocage])
        #expect(duree > 2)
        let autres = try lire(essai.caf(.autres))
        #expect(abs(Double(autres.count) / 16_000 - duree) < 0.3)
        #expect(abs(hauteur(autres.suffix(12_000)) - 880) < 5)
        mac.changer { $0.blocages = [] }
        // L'appareil ouvert trop tard est rendu aussitôt, et rien n'est ajouté au fichier.
        try await attendre { mac.ouvertes(.moi) + mac.ouvertes(.autres) == 0 }
        #expect(essai.dossier.duree(prise: 1) == duree)
    }

    /// Un casque Bluetooth change de mode quand son micro s'ouvre : le son du Mac attend son tour.
    @Test func leSonDuMacSOuvreApresLeMicro() async throws {
        defer { essai.nettoyer() }
        let e = EnregistreurMac(mac)
        mac.changer { $0.blocages = [.ouvrir(.moi)] }
        async let flux = e.demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        try await attendre { essai.fichiers.count >= 2 }
        try await Task.sleep(for: .milliseconds(200))
        mac.changer { $0.blocages = [] }
        _ = try await flux
        #expect(mac.actuel.ouvertures == ["moi interne", "autres haut-parleurs"])
        _ = await e.arreter()
    }

    /// La personne parle dès le clic. Le son du Mac, bloqué ici par une demande de macOS, ne retarde pas l'écriture du micro.
    @Test func leMicroEcritSansAttendreLeSonDuMac() async throws {
        defer { essai.nettoyer() }
        let e = EnregistreurMac(mac)
        mac.changer { $0.blocages = [.ouvrir(.autres)] }
        async let flux = e.demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        try await attendre { e.niveaux.moi > 0 }
        #expect(mac.actuel.ouvertures == ["moi interne"])
        mac.changer { $0.blocages = [] }
        _ = try await flux
        #expect(await e.arreter() > 0)
    }

    /// Le micro ne répond pas et il n'y a pas de sortie : l'absence de haut-parleur n'est pas une raison d'échouer.
    @Test func seulLeMicroPeutFaireEchouerLeDemarrage() async throws {
        defer { essai.nettoyer() }
        let e = EnregistreurMac(mac)
        mac.changer { ($0.sortie, $0.blocages) = (nil, [.ouvrir(.moi)]) }
        _ = try await e.demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        mac.changer { $0.blocages = [] }
        try await attendre { e.niveaux.moi > 0 }
        #expect(await e.arreter() > 0)
    }

    /// La personne renonce pendant que macOS attend encore une réponse.
    @Test func arreterPendantLeDemarrage() async throws {
        defer { essai.nettoyer() }
        let e = EnregistreurMac(mac)
        mac.changer { $0.blocages = [.ouvrir(.moi), .ouvrir(.autres)] }
        async let flux = e.demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        try await attendre { essai.fichiers.count >= 2 }
        #expect(await e.arreter() == 0)
        #expect(try await flux.tout == [.ecoute(.microSeul)])
        mac.changer { $0.blocages = [] }
        // Rien ne reste bloqué : la prise suivante part.
        _ = try await e.demarrer(dans: essai.dossier, prise: 2, micro: nil, visio: nil, sonDuMac: true)
        try await attendre { e.niveaux.moi > 0 && e.niveaux.autres > 0 }
        #expect(await e.arreter() > 0)
        #expect(essai.dossier.duree(prise: 1) == 0)
    }

    /// Une erreur brute de macOS contiendrait le chemin complet, donc le nom de la session.
    @Test func unDossierInaccessibleDonneUnCodeSansChemin() async throws {
        let racine = URL.temporaryDirectory.appending(path: "capture-tests-\(UUID().uuidString)")
        try Data().write(to: racine)
        defer { try? FileManager.default.removeItem(at: racine) }
        await #expect(throws: ErreurReunions.ecritureImpossible) {
            _ = try await EnregistreurMac(mac).demarrer(
                dans: DossierReunion(racine: racine, id: UUID()), prise: 1, micro: nil, visio: nil, sonDuMac: true)
        }
    }

    @Test func unDemarrageRateNeLaisseRien() async throws {
        defer { essai.nettoyer() }
        let e = EnregistreurMac(mac)
        mac.changer { $0.refus = [.moi, .autres] }
        await #expect(throws: ErreurReunions.capture(appel: "ouvrir", code: 42)) {
            _ = try await e.demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        }
        #expect(essai.fichiers.isEmpty)
        // La même prise peut être recommencée, et une seule piste refusée n'empêche pas l'autre.
        mac.changer { $0.refus = [.moi] }
        _ = try await e.demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        try await attendre { e.niveaux.autres > 0 }
        #expect(await e.arreter() > 0)
    }

    @Test func leRefusEstPreciseAvantDEcrire() async throws {
        defer { essai.nettoyer() }
        func demarrer(_ changement: @Sendable (inout MaterielSimule.Etat) -> Void) async throws {
            let mac = MaterielSimule()
            mac.changer(changement)
            _ = try await EnregistreurMac(mac).demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        }
        await #expect(throws: ErreurReunions.microRefuse) { try await demarrer { $0.autorise = false } }
        await #expect(throws: ErreurReunions.aucunMicro) { try await demarrer { $0.micros = [] } }
        #expect(essai.fichiers.isEmpty)
    }

    @Test func unFichierNEstJamaisEcrase() async throws {
        defer { essai.nettoyer() }
        try Disque.ecrire(Data("ancien".utf8), essai.caf(.autres))
        await #expect(throws: ErreurReunions.ecritureImpossible) {
            _ = try await EnregistreurMac(mac).demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        }
        #expect(try Data(contentsOf: essai.caf(.autres)) == Data("ancien".utf8))
        #expect(essai.fichiers == ["1-autres.caf"])
    }

    @Test func toutEstRelisibleApresUnArretForce() async throws {
        defer { essai.nettoyer() }
        let programme = Process(), sortie = Pipe()
        programme.executableURL = Bundle(for: Repere.self).bundleURL.deletingLastPathComponent().appending(path: "enregistrement-simule")
        programme.arguments = [essai.dossier.url.path]
        programme.standardOutput = sortie
        let (fin, suite) = AsyncStream<Void>.makeStream()
        programme.terminationHandler = { _ in suite.finish() }
        try programme.run()
        var annoncee = 0.0
        for try await ligne in LigneJSON.lignes(sortie.fileHandleForReading) {
            annoncee = max(annoncee, Double(String(decoding: ligne, as: UTF8.self)) ?? 0)
            if annoncee > 4 { kill(programme.processIdentifier, SIGKILL) }
        }
        for await _ in fin {}
        #expect(programme.terminationReason == .uncaughtSignal && programme.terminationStatus == SIGKILL)
        #expect(annoncee > 4)
        // La durée annoncée est celle de la piste la plus longue. Sur un Mac chargé, l'autre peut la suivre de loin : voir `combler`.
        #expect(essai.dossier.duree(prise: 1) >= annoncee)
        for (piste, attendue) in [(Piste.moi, 440.0), (.autres, 880)] {
            let son = try lire(essai.caf(piste))
            #expect(Double(son.count) / 16_000 > annoncee - 2.5)
            #expect(abs(hauteur(son.suffix(16_000)) - attendue) < 5)
        }
        // macOS laisse la place réservée aux fichiers : elle est rendue au lancement suivant, sans toucher au son.
        let avant = try Piste.allCases.map { try Data(contentsOf: essai.caf($0)) }
        #expect(Piste.allCases.allSatisfy { placePrise(essai.caf($0)) > 50_000_000 })
        EnregistreurMac.rendreLaPlaceReservee(essai.dossier)
        #expect(Piste.allCases.allSatisfy { placePrise(essai.caf($0)) < 2_000_000 })
        #expect(try Piste.allCases.map { try Data(contentsOf: essai.caf($0)) } == avant)
    }
}
