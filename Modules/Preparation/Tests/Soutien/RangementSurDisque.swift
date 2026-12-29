import Foundation
import Noyau
import Synchronization

/// Rangement réduit au nécessaire, sur de vrais fichiers : le faux moteur écrit sur le disque, pas en mémoire.
public final class RangementSurDisque: Rangement {
    private let racine: URL
    private let refus = Mutex(false)

    public init(_ racine: URL) throws {
        self.racine = racine
        try Disque.creerDossier(racine)
    }

    /// Vrai : supprimer un sous-dossier ou une réunion échoue, une fois la fiche marquée « à supprimer ».
    public func refuserDeSupprimer(_ actif: Bool) { refus.withLock { $0 = actif } }

    public func dossier(_ id: UUID) -> DossierReunion { DossierReunion(racine: racine, id: id) }
    public func presence(_ id: UUID) -> Presence { dossier(id).presence }

    public func inventaire() throws -> Inventaire {
        let ids = try FileManager.default.contentsOfDirectory(atPath: racine.path).compactMap(UUID.init(uuidString:))
        let fiches = ids.compactMap { try? dossier($0).lire(Reunion.self, .reunion) }
        return Inventaire(
            reunions: fiches.filter { $0.statut != .aSupprimer }.sorted { $0.debut > $1.debut },
            illisibles: ids.filter { id in !fiches.contains { $0.id == id } })
    }

    public func creer(_ r: Reunion) throws { try dossier(r.id).ecrire(r, .reunion) }

    public func reunion(_ id: UUID) throws -> Reunion {
        guard let r = try? dossier(id).lire(Reunion.self, .reunion) else {
            throw FileManager.default.fileExists(atPath: racine.path) ? ErreurReunions.reunionIllisible(id) : .dossierIntrouvable
        }
        return r
    }

    public func modifier(_ id: UUID, _ changement: (inout Reunion) -> Void) throws -> Reunion {
        var r = try reunion(id)
        changement(&r)
        try creer(r)
        return r
    }

    public func noterLeRefus(_ id: UUID, le date: Date) throws -> Reunion { try modifier(id) { $0.refuseLe = date } }

    private func lire<T: Decodable>(_ id: UUID, _ f: DossierReunion.Fichier) throws -> T? {
        dossier(id).existe(f) ? try dossier(id).lire(T.self, f) : nil
    }

    public func transcription(_ id: UUID) throws -> Transcription? { try lire(id, .transcription) }
    public func enregistrer(_ t: Transcription, pour id: UUID) throws { try dossier(id).ecrire(t, .transcription) }
    public func compteRendu(_ id: UUID, version: Int) throws -> CompteRendu? { try lire(id, .compteRendu(version: version)) }
    public func enregistrer(_ c: CompteRendu, pour id: UUID) throws { try dossier(id).ecrire(c, .compteRendu(version: c.version)) }
    public func mots(_ id: UUID) throws -> MotsTranscrits? { try lire(id, .mots) }
    public func separation(_ id: UUID) throws -> Separation? { try lire(id, .separation) }
    public func controle(_ id: UUID) throws -> Controle? { try lire(id, .controle) }
    public func notes(_ id: UUID) throws -> String { "" }
    public func enregistrer(notes: String, pour id: UUID) throws {}

    public func oublierLesParoles(horsDe transcription: Transcription, de id: UUID) throws {}
    public func couperLeSon(_ id: UUID, prise: Int, a secondes: Double) throws {}

    private func effacer(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if refus.withLock({ $0 }) { throw ErreurReunions.ecritureImpossible }
        try FileManager.default.removeItem(at: url)
    }

    public func supprimer(_ sous: DossierReunion.Sous, de id: UUID) throws { try effacer(dossier(id).url(sous)) }

    public func supprimerTranscription(_ id: UUID) throws {
        for sous in [DossierReunion.Sous.son, .voix, .morceaux] { try supprimer(sous, de: id) }
        try effacer(dossier(id).url(.transcription))
    }

    public func supprimerCompteRendu(_ id: UUID, version: Int) throws { try effacer(dossier(id).url(.compteRendu(version: version))) }

    public func supprimer(_ id: UUID) throws {
        _ = try modifier(id) { $0.statut = .aSupprimer }
        try effacer(dossier(id).url)
    }

    public func reprendre() throws {}

    public func purges(_ r: Reunion, maintenant: Date, _ conformite: Conformite?) -> [Purge] {
        Purge.pour(r, presence(r.id), maintenant: maintenant, conformite)
    }

    public func purger(maintenant: Date, _ conformite: Conformite?) throws {
        for r in try inventaire().reunions where purges(r, maintenant: maintenant, conformite).contains(.son) {
            try supprimer(.son, de: r.id)
            try supprimer(.voix, de: r.id)
        }
    }

    private var fichierDesReglages: URL { racine.appending(path: "reglages.json") }
    public func reglages() throws -> Reglages {
        guard let d = try? Data(contentsOf: fichierDesReglages) else { return Reglages() }
        return try LigneJSON.lire(Reglages.self, d)
    }
    public func enregistrer(_ r: Reglages) throws { try Disque.ecrire(LigneJSON.ecrire(r), fichierDesReglages) }
}
