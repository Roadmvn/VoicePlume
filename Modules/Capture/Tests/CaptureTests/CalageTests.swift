import Accelerate
import Foundation
import Noyau
import Simulation
import Synchronization
import Testing

@testable import Capture

/// Le son envoyé au vrai rappel audio ressort à sa place et à sa hauteur.
@Suite struct CalageTests {
    let essai = Essai()

    struct Mesure {
        let son: [Float], perdues: UInt64
        var duree: Double { Double(son.count) / Double(FormatSon.cadence) }
    }

    /// 440 Hz, à `reelle` trames par seconde d'horloge.
    private func jouer(
        _ piste: EcriturePiste, _ b: Branchement, _ duree: Double, reelle: Double, voies: Int, depuis: Double, leurre: Bool = false
    ) throws {
        let nominale = Int((reelle / 1000).rounded()) * 1000
        // Une seconde et un bloc : un bloc n'a jamais à revenir au début.
        let onde = (0..<nominale + 512).flatMap { i in
            let v = Float(0.5 * sin(2 * .pi * 440 * Double(i) / Double(nominale)))
            return (0..<voies).map { voies > 2 && $0 > 0 ? 0 : v }
        }
        var fait = 0
        try onde.withUnsafeBufferPointer { onde in
            while Double(fait) / reelle < duree {
                let heure = depuis + Double(fait) / reelle, place = fait % nominale * voies
                rappeler(b, UnsafeBufferPointer(rebasing: onde[place..<place + 512 * voies]), voies: voies, heure: heure, leurre: leurre)
                fait += 512
                if fait % 5120 == 0 { try piste.vider(heure) }
            }
        }
    }

    private func mesurer(_ corps: (EcriturePiste) throws -> Void) throws -> Mesure {
        defer { essai.nettoyer() }
        try Disque.creerDossier(essai.dossier.url(.son))
        let piste = try EcriturePiste(essai.caf(.autres), origine: 1000)
        try corps(piste)
        try piste.vider(.infinity)
        piste.fichier.finir()
        return Mesure(son: try lire(essai.caf(.autres)), perdues: piste.anneau.perdues)
    }

    private func verifier(_ m: Mesure, _ duree: Double) {
        #expect(abs(m.duree - duree) < 0.1)
        #expect(m.perdues == 0)
        #expect(abs(hauteur(seconde(m.son, duree / 4)) - 440) < 2)
        #expect(abs(hauteur(seconde(m.son, duree - 1.5)) - 440) < 2)
        #expect((0.45...0.55).contains(vDSP.maximumMagnitude(m.son)))
    }

    @Test func soixanteSecondes() throws {
        try verifier(mesurer { p in
            try jouer(p, Branchement(p.anneau, cadence: 48_000, dernierTampon: true), 60, reelle: 48_000, voies: 2, depuis: 1000)
        }, 60)
    }

    /// Le casque livre aussi son micro : le lire donnerait la voix du propriétaire à la place de celle des autres.
    @Test func casqueAvecMicro() throws {
        try verifier(mesurer { p in
            try jouer(
                p, Branchement(p.anneau, cadence: 48_000, dernierTampon: true), 10, reelle: 48_000, voies: 1, depuis: 1000, leurre: true)
        }, 10)
    }

    @Test func troisMicrosDuMacEnAppel() throws {
        try verifier(mesurer { p in
            try jouer(p, Branchement(p.anneau, cadence: 48_000, dernierTampon: false), 10, reelle: 48_000, voies: 3, depuis: 1000)
        }, 10)
    }

    /// Un autre casque après deux secondes de trou, puis un rappel en retard du premier.
    @Test func casqueChangeAvecUnTrou() throws {
        let m = try mesurer { p in
            let premier = try Branchement(p.anneau, cadence: 48_000, dernierTampon: true)
            try jouer(p, premier, 20, reelle: 48_000, voies: 2, depuis: 1000)
            #expect(premier.couper())
            try jouer(p, premier, 1, reelle: 48_000, voies: 2, depuis: 1020)
            try jouer(p, Branchement(p.anneau, cadence: 24_000, dernierTampon: true), 38, reelle: 24_000, voies: 1, depuis: 1022)
        }
        verifier(m, 60)
        #expect(seconde(m.son, 20.5).allSatisfy { $0 == 0 })
        #expect(abs(hauteur(seconde(m.son, 22.5)) - 440) < 2)
    }

    /// Après un changement de profil Bluetooth, l'appareil annonce 48 kHz et en livre 24.
    @Test func frequenceAnnonceeFausse() throws {
        try verifier(mesurer { p in
            try jouer(p, Branchement(p.anneau, cadence: 48_000, dernierTampon: true), 60, reelle: 24_000, voies: 1, depuis: 1000)
        }, 60)
    }

    /// Huit blocs perdus sur cent : le compte ressemble à 44,1 kHz, et changer de fréquence déformerait toutes les voix.
    @Test func desBlocsPerdusNeChangentPasLaFrequence() {
        var mesure = MesureCadence()
        for bloc in 0..<1000 where bloc % 100 >= 8 {
            #expect(mesure.observer(trames: 480, heure: Double(bloc) / 100, actuelle: 48_000) == nil)
        }
    }

    @Test(arguments: [1.0002, 0.9998]) func horlogeQuiDeriveUneDemiHeure(_ derive: Double) throws {
        try verifier(mesurer { p in
            try jouer(p, Branchement(p.anneau, cadence: 48_000, dernierTampon: true), 1800, reelle: 48_000 * derive, voies: 1, depuis: 1000)
        }, 1800)
    }

    /// Du son arrive encore pendant qu'un passage écrit : il est plus récent que l'heure lue au début de ce passage.
    @Test func leSonArriveDurantUneEcritureLenteEstGarde() throws {
        let m = try mesurer { p in
            let b = try Branchement(p.anneau, cadence: 16_000, dernierTampon: false)
            let onde = (0..<80_000).map { Float(0.5 * sin(2 * .pi * 440 * Double($0) / 16_000)) }
            for debut in stride(from: 0, to: onde.count, by: 4000) {
                let heure = 1000 + Double(debut) / 16_000
                onde[debut..<debut + 4000].withUnsafeBufferPointer { rappeler(b, $0, voies: 1, heure: heure) }
                try p.vider(heure - 0.5)
            }
        }
        #expect(abs(m.duree - 5) < 0.1)
        #expect(abs(hauteur(seconde(m.son, 2)) - 440) < 2)
    }

    @Test func uneHeureFolleNeRemplitPasLeDisque() throws {
        let m = try mesurer { p in
            let b = try Branchement(p.anneau, cadence: 16_000, dernierTampon: false)
            try jouer(p, b, 1, reelle: 16_000, voies: 1, depuis: 1000)
            [Float](repeating: 0.1, count: 512).withUnsafeBufferPointer { rappeler(b, $0, voies: 1, heure: 1600) }
            try p.vider(1001.1)
        }
        #expect(m.duree < 1.2)
    }

    /// À lancer aussi avec `--sanitize=thread` : le rappel, l'écriture et la fermeture sur trois fils.
    @Test func troisFils() throws {
        defer { essai.nettoyer() }
        try Disque.creerDossier(essai.dossier.url(.son))
        nonisolated(unsafe) let piste = try EcriturePiste(essai.caf(.autres), origine: 1000)
        let premier = try Branchement(piste.anneau, cadence: 48_000, dernierTampon: true)
        let second = try Branchement(piste.anneau, cadence: 24_000, dernierTampon: true)
        // Sans ordre garanti, exprès : une vraie synchronisation cacherait un défaut de l'anneau.
        let ecrites = Atomic(0), coupe = Atomic(false), fini = Atomic(false)
        let lecture = DispatchGroup(), rappels = DispatchGroup()
        DispatchQueue.global().async(group: lecture) {
            while !fini.load(ordering: .relaxed) {
                try? piste.vider(.infinity)
                ecrites.store(piste.fichier.echantillons, ordering: .relaxed)
                usleep(500)
            }
        }
        @Sendable func jouer(_ b: Branchement, _ cadence: Int, depuis: Double, duree: Double) {
            let onde = (0..<2 * (cadence + 512)).map { Float(0.5 * sin(2 * .pi * 440 * Double($0 / 2) / Double(cadence))) }
            for bloc in 0..<Int(duree * Double(cadence)) / 512 {
                let heure = depuis + Double(bloc * 512) / Double(cadence), place = 2 * (bloc * 512 % cadence)
                onde[place..<place + 1024].withUnsafeBufferPointer { rappeler(b, $0, voies: 2, heure: heure) }
                // Cinq secondes d'avance au plus sur l'écriture, sinon l'anneau déborde sur un Mac chargé.
                while b === second || !coupe.load(ordering: .relaxed),
                    heure - 1000 - Double(ecrites.load(ordering: .relaxed)) / 16_000 > 5
                { usleep(200) }
            }
        }
        DispatchQueue.global().async(group: rappels) { jouer(premier, 48_000, depuis: 1000, duree: 60) }
        while piste.anneau.recues < 48_000 * 40 { usleep(200) }
        // Pendant que ses rappels continuent d'arriver.
        #expect(premier.couper())
        coupe.store(true, ordering: .relaxed)
        let recues = piste.anneau.recues
        usleep(20_000)
        #expect(piste.anneau.recues == recues)
        let reprise = 1000 + Double(recues) / 48_000 + 2
        DispatchQueue.global().async(group: rappels) { jouer(second, 24_000, depuis: reprise, duree: 40) }
        rappels.wait()
        fini.store(true, ordering: .relaxed)
        lecture.wait()
        try piste.vider(.infinity)
        piste.fichier.finir()
        let son = try lire(essai.caf(.autres))
        #expect(piste.anneau.perdues == 0)
        #expect(abs(Double(son.count) / 16_000 - (reprise + 40 - 1000)) < 0.1)
        #expect(seconde(son, reprise - 1000 - 1.5).allSatisfy { $0 == 0 })
        #expect(abs(hauteur(son.suffix(5 * 16_000)) - 440) < 2)
    }
}
