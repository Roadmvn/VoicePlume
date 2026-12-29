import BancApplication
import Doublures
import Foundation
import Noyau
import Testing

@testable import Coquille
@testable import EcransSeance

private final class Repere {}

/// Un Mac d'essai : un dossier temporaire, le faux moteur sous ses deux noms, un enregistreur qui écrit de vrais fichiers.
/// Tout le reste est l'application telle qu'elle est livrée.
@MainActor final class Banc {
    let racine = URL.temporaryDirectory.appending(path: "application-\(UUID().uuidString)", directoryHint: .isDirectory)
    let enregistreur = EnregistreurDEssai()
    /// Faux : macOS n'a jamais demandé l'accès au son du Mac.
    var sonDuMacAutorise = true
    let ecoute = EcouteDEssai()
    var moyens: Moyens

    var modeles: URL { racine.appending(path: "modeles", directoryHint: .isDirectory) }
    var moteurs: URL { racine.appending(path: "moteurs", directoryHint: .isDirectory) }

    init() throws {
        moyens = Moyens(gestes: FauxGestes())
        moyens.manifeste = ModelesDEssai.manifeste
        try ModelesDEssai.poser(dans: modeles)
        try Disque.creerDossier(moteurs)
        let factice = Bundle(for: Repere.self).bundleURL.deletingLastPathComponent().appending(path: "moteur-factice")
        for p in Programme.allCases { try FileManager.default.copyItem(at: factice, to: moteurs.appending(path: p.rawValue)) }
        moyens.reunions = racine.appending(path: "reunions", directoryHint: .isDirectory)
        moyens.modeles = modeles
        moyens.moteurs = moteurs
        moyens.usage = .organisation(Exemples.conformite)
        moyens.enregistreur = enregistreur
        moyens.ecoute = ecoute
        moyens.autorisations = FaussesAutorisations()
    }

    /// Un Mac trop petit pour rédiger : la transcription reste, le compte rendu n'est jamais promis.
    func sansRedaction() {
        let m = ModelesDEssai.manifeste
        moyens.manifeste = ManifesteModeles(version: m.version, transcription: m.transcription, voix: m.voix, redactions: [], fichiers: m.fichiers)
    }

    deinit { try? FileManager.default.removeItem(at: racine) }

    /// Consigne lue par le faux moteur : muet, fige, tombe, un code d'échec, ou table pour des voix autour d'une table.
    /// `nil` : il rend une réunion à distance.
    func consigne(_ consigne: String?) throws {
        let fichier = modeles.appending(path: "factice.txt")
        try? FileManager.default.removeItem(at: fichier)
        if let consigne { try consigne.write(to: fichier, atomically: true, encoding: .utf8) }
    }

    /// Moteurs de ce banc encore vivants. D'autres suites en lancent au même moment.
    var moteursVivants: Int {
        var pids = [pid_t](repeating: 0, count: 256)
        let octets = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(getpid()), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(octets) / MemoryLayout<pid_t>.size).count { pid in
            var chemin = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
            let n = proc_pidpath(pid, &chemin, UInt32(chemin.count))
            return n > 0 && String(decoding: chemin.prefix(Int(n)), as: UTF8.self).contains(racine.lastPathComponent)
        }
    }

    /// L'application au lancement, purge et file comprises.
    func ouvrir(dans dossier: URL? = nil) throws -> Application {
        var m = moyens
        m.reunions = dossier ?? moyens.reunions
        let a = try Application(m)
        a.contexte.catalogue.regler {
            $0.nom = "Antoine"
            $0.accueil = 5
        }
        if sonDuMacAutorise { a.contexte.catalogue.noterLEssai(recu: true) }
        a.purger()
        return a
    }

    /// Le dossier des réunions tel qu'une coupure de courant le laisserait à cet instant.
    func photographier() throws -> URL {
        let photo = racine.appending(path: "photo-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: moyens.reunions, to: photo)
        return photo
    }

    /// Rend faux après vingt secondes : ce Mac peut être chargé.
    func attendre(_ condition: () -> Bool) async -> Bool {
        let limite = ContinuousClock.now + .seconds(20)
        while !condition() {
            guard ContinuousClock.now < limite else { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// Du rappel jusqu'au premier son écrit, comme la personne le ferait.
    func enregistrer(_ a: Application, suiteDe reunion: UUID? = nil) async throws -> UUID {
        let seance = a.seance
        seance.demander(suiteDe: reunion)
        await seance.confirmer()
        try #require(await attendre { seance.enCours != nil })
        return try #require(seance.enCours)
    }

    /// Un enregistrement arrêté, et préparé jusqu'au bout.
    func reunionPrete(_ a: Application) async throws -> UUID {
        let id = try await enregistrer(a)
        await a.seance.arreterEtRediger()
        // Le Mac qui teste peut manquer de mémoire : la rédaction ne doit pas l'attendre.
        a.contexte.atelier.insister(id)
        try #require(await attendre { a.contexte.catalogue.presences[id]?.versions == [1] && a.contexte.atelier.etats[id] == nil })
        return id
    }
}

extension Application {
    var seance: SeanceLocale { contexte.seance as! SeanceLocale }
    var catalogue: Catalogue { contexte.catalogue }
}

/// Avance la date d'une réunion sur le disque, comme si ces jours étaient passés application fermée.
func vieillir(_ dossier: DossierReunion, jours: Double) throws {
    var fiche = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: dossier.url(.reunion))) as? [String: Any])
    func reculer(_ valeur: Any?) -> Double? { (valeur as? Double).map { $0 - jours * 86_400 } }
    for date in ["debut", "refuseLe"] { fiche[date] = reculer(fiche[date]) }
    fiche["prises"] = (fiche["prises"] as? [[String: Any]])?.map { prise in
        var prise = prise
        for date in ["debut", "prevenusLe"] { prise[date] = reculer(prise[date]) }
        return prise
    }
    try JSONSerialization.data(withJSONObject: fiche).write(to: dossier.url(.reunion))
}
