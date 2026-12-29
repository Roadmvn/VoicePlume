import Doublures
import Foundation
import Noyau
import Simulation
import Testing

@testable import Capture

/// En série : une image à la fois.
@Suite(.serialized) struct DisqueTests {
    let mac = MaterielSimule(horloge: Horloge(son: 1000, reelle: 1000))

    /// L'alerte vient environ dix minutes avant l'arrêt, ce qui précède est intact, et les copies préparées tiennent encore,
    /// première prise comprise.
    @Test func leDisqueSeRemplit() async throws {
        let disque = try await DisqueDEssai(megaoctets: 260, .apfs)
        let essai = Essai(dans: disque.racine)
        do {
            let premiere = try Enregistrement(essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true, mac)
            await premiere.surveiller()
            await mac.avancer(300, premiere)
            let avant = await premiere.arreter()
            let depart = mac.horloge().son

            let e = try Enregistrement(essai.dossier, prise: 2, micro: nil, visio: nil, sonDuMac: true, mac)
            await e.surveiller()
            var alerte = 0.0
            while !e.partage.arrete, mac.horloge().son < depart + 3600 {
                await mac.avancer(30, e)
                if alerte == 0, await e.ecrivain.disqueRefuse { alerte = mac.horloge().son }
            }
            let duree = await e.arreter()
            let dits = await e.evenements.tout.dropFirst(4)
            #expect(dits == [.disquePresquePlein(minutes: 9), .arretForce(.disquePlein)])
            #expect((8.0...10.0).contains((depart + duree - alerte) / 60))
            #expect(duree > 660)

            for (piste, attendue) in [(Piste.moi, 440.0), (.autres, 880)] {
                let son = try lire(essai.caf(piste, prise: 2))
                #expect(abs(Double(son.count) / 16_000 - duree) < 0.1)
                #expect(abs(hauteur(son.suffix(16_000)) - attendue) < 2)
            }
            for piste in Piste.allCases {
                try Disque.ecrire(Data(count: 44 + Int((avant + duree) * 16_000) * 2), essai.dossier.url(.prepare(piste)))
            }
        } catch { Issue.record(error) }
        try await disque.demonter()
    }

    /// Un autre programme a pris tout le reste du disque. Sans place gardée, ni la réserve ni la fiche ne passeraient : un refus
    /// serait perdu.
    @Test func unDisqueRempliParUnAutreRendSaPlaceALArret() async throws {
        let disque = try await DisqueDEssai(megaoctets: 260, .apfs), essai = Essai(dans: disque.racine)
        do {
            let e = try Enregistrement(essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true, mac)
            await e.surveiller()
            await mac.avancer(10, e)
            let fiche = essai.dossier.url(.reunion)
            // Ce disque rend parfois de la place après coup : remplir jusqu'à ce qu'il refuse.
            try await attendre {
                disque.remplir()
                return (try? Disque.ecrire(Data(count: 2000), fiche)) == nil
            }
            #expect(throws: ErreurReunions.disquePlein) { try Disque.ecrire(Data(count: 2000), fiche) }
            #expect(Piste.allCases.allSatisfy { placePrise(essai.caf($0)) > 50_000_000 })

            #expect(await e.arreter() >= 10)
            #expect(Piste.allCases.allSatisfy { placePrise(essai.caf($0)) < 2_000_000 })
            try Disque.ecrire(Data(count: 2000), fiche)
            #expect(essai.fichiers.sorted() == ["1-autres.caf", "1-moi.caf"])
        } catch { Issue.record(error) }
        try await disque.demonter()
    }

    @Test func unDisqueQuiDisparaitArreteLEnregistrement() async throws {
        let disque = try await DisqueDEssai(megaoctets: 200, .apfs)
        let e = try Enregistrement(Essai(dans: disque.racine).dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true, mac)
        await e.surveiller()
        await mac.avancer(3, e)
        try await disque.demonter()
        await mac.avancer(3, e)
        // Les micros sont rendus sans attendre que la personne arrête.
        #expect(mac.ouvertes(.moi) + mac.ouvertes(.autres) == 0)
        #expect(await e.arreter() == 0)
        #expect(await e.evenements.tout.last == .arretForce(.ecritureImpossible))
    }

    @Test func unDisqueDejaPleinRefuseSansRienLaisser() async throws {
        let disque = try await DisqueDEssai(megaoctets: 80, .apfs)
        let essai = Essai(dans: disque.racine)
        await #expect(throws: ErreurReunions.disquePlein) {
            _ = try await EnregistreurMac(MaterielSimule()).demarrer(dans: essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
        }
        #expect(essai.fichiers.isEmpty)
        try await disque.demonter()
    }

    /// Le dossier des réunions est parti ailleurs pendant l'enregistrement.
    @Test func unDossierDeplaceNeGardePasLaPlaceReservee() async throws {
        let essai = Essai(), e = try Enregistrement(essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true, mac)
        await e.surveiller()
        await mac.avancer(3, e)
        #expect(essai.fichiers.contains(".place"))
        let ailleurs = essai.dossier.url.deletingLastPathComponent().appending(path: "ailleurs")
        try FileManager.default.moveItem(at: essai.dossier.url, to: ailleurs)
        defer { essai.nettoyer() }
        _ = await e.arreter()
        #expect(try FileManager.default.contentsOfDirectory(atPath: ailleurs.appending(path: "son").path).sorted() == ["1-autres.caf", "1-moi.caf"])
    }
}
