import Foundation
import Noyau

/// Un dossier par réunion, dans un dossier que cette copie de l'application est seule à ouvrir.
public final class RangementFichiers: Rangement {
    private let racine: URL
    private let verrou: VerrouDeDossier
    /// Numéro du dossier ouvert au lancement, le même après un déplacement.
    private let numero: ino_t?
    /// Une écriture à la fois : sinon un texte enregistré pendant une suppression recréerait le dossier.
    private let ecritures = NSLock()

    /// Refuse avec `dejaOuverte` si une autre copie de l'application est ouverte.
    public init(racine: URL = Emplacements.reunions) throws {
        self.racine = racine
        try Disque.preparerRacine(racine)
        verrou = try VerrouDeDossier(racine)
        numero = Self.numero(racine)
    }

    private static func numero(_ url: URL) -> ino_t? {
        var s = stat()
        return stat(url.path, &s) == 0 ? s.st_ino : nil
    }

    public func dossier(_ id: UUID) -> DossierReunion { DossierReunion(racine: racine, id: id) }
    public func presence(_ id: UUID) -> Presence { dossier(id).presence }

    // MARK: Fiches

    public func inventaire() throws -> Inventaire {
        var reunions: [Reunion] = [], illisibles: [UUID] = []
        for id in try identifiants() {
            if let r = fiche(id) { reunions.append(r) } else { illisibles.append(id) }
        }
        return Inventaire(
            reunions: reunions.filter { $0.statut != .aSupprimer }.sorted { $0.debut > $1.debut }, illisibles: illisibles)
    }

    public func creer(_ reunion: Reunion) throws {
        try verifierRacine()
        let d = dossier(reunion.id)
        do {
            try d.ecrire(reunion, .reunion)
        } catch {
            // Refuse un dossier qui contient déjà quelque chose. Vide, il passerait pour une réunion abîmée.
            rmdir(d.url.path)
            throw error
        }
    }

    public func reunion(_ id: UUID) throws -> Reunion {
        guard let r = fiche(id) else { throw absente(id) }
        return r
    }

    public func modifier(_ id: UUID, _ changement: (inout Reunion) -> Void) throws -> Reunion {
        try ecritures.withLock {
            var r = try reunion(id)
            changement(&r)
            try dossier(id).ecrire(r, .reunion)
            return r
        }
    }

    public func noterLeRefus(_ id: UUID, le date: Date) throws -> Reunion {
        do { return try modifier(id) { $0.refuseLe = $0.refuseLe ?? date } } catch {
            try? Disque.ecrire(LigneJSON.ecrire(refusAPart.merging([id: date]) { ancien, _ in ancien }), urlDesRefus)
            throw error
        }
    }

    /// À côté du dossier des réunions, et non dedans : c'est lui qui manquait. Sans ce fichier, une réunion refusée passerait à son
    /// retour pour une coupure, que la purge ferait préparer. Il ne contient que des identifiants et des dates.
    private var urlDesRefus: URL { racine.deletingLastPathComponent().appending(path: "refus-a-ranger.json") }
    private var refusAPart: [UUID: Date] { (try? LigneJSON.lire([UUID: Date].self, Data(contentsOf: urlDesRefus))) ?? [:] }

    private func rangerLesRefus() {
        let avant = refusAPart
        // Une réunion absente reviendra peut-être avec son dossier : son refus attend.
        let restent = avant.filter { id, date in (try? modifier(id) { $0.refuseLe = $0.refuseLe ?? date }) == nil }
        guard restent != avant else { return }
        if restent.isEmpty { try? effacer([urlDesRefus]) } else { try? Disque.ecrire(LigneJSON.ecrire(restent), urlDesRefus) }
    }

    private func fiche(_ id: UUID) -> Reunion? { try? dossier(id).lire(Reunion.self, .reunion) }

    /// Tient lieu de fiche à une réunion abîmée : ses durées de conservation courent quand même, depuis la création du dossier.
    private func ficheDeSecours(_ id: UUID) -> Reunion {
        Reunion(id: id, titre: "", debut: creation(id), statut: .acceptee, prises: [])
    }

    /// Un dossier créé avec une horloge en avance prend la date du jour où on s'en aperçoit : ses durées courent enfin.
    private func creation(_ id: UUID) -> Date {
        let chemin = dossier(id).url.path, maintenant = Date.now
        guard let date = try? FileManager.default.attributesOfItem(atPath: chemin)[.creationDate] as? Date else { return maintenant }
        if date > maintenant { try? FileManager.default.setAttributes([.creationDate: maintenant], ofItemAtPath: chemin) }
        return min(date, maintenant)
    }

    private func identifiants() throws -> [UUID] {
        try verifierRacine()
        do {
            return try FileManager.default.contentsOfDirectory(atPath: racine.path).compactMap(UUID.init)
        } catch {
            throw ErreurReunions.dossierIntrouvable
        }
    }

    /// Un dossier absent, ou un autre posé à sa place. Sans ce contrôle, une écriture recréerait un dossier vide et sans protection,
    /// et toutes les réunions passeraient pour supprimées.
    private func verifierRacine() throws {
        guard let numero, Self.numero(racine) == numero else { throw ErreurReunions.dossierIntrouvable }
    }

    private func absente(_ id: UUID) -> ErreurReunions {
        (try? verifierRacine()) == nil ? .dossierIntrouvable : .reunionIllisible(id)
    }

    // MARK: Textes

    public func transcription(_ id: UUID) throws -> Transcription? { try lire(.transcription, de: id) }
    public func enregistrer(_ transcription: Transcription, pour id: UUID) throws { try ecrire(transcription, .transcription, pour: id) }
    public func compteRendu(_ id: UUID, version: Int) throws -> CompteRendu? { try lire(.compteRendu(version: version), de: id) }
    public func enregistrer(_ compteRendu: CompteRendu, pour id: UUID) throws {
        try ecrire(compteRendu, .compteRendu(version: compteRendu.version), pour: id)
    }
    public func mots(_ id: UUID) throws -> MotsTranscrits? { try lire(.mots, de: id) }
    public func separation(_ id: UUID) throws -> Separation? { try lire(.separation, de: id) }
    public func controle(_ id: UUID) throws -> Controle? { try lire(.controle, de: id) }

    public func notes(_ id: UUID) throws -> String {
        guard dossier(id).existe(.notes) else { return "" }
        do { return try String(contentsOf: dossier(id).url(.notes), encoding: .utf8) } catch { throw absente(id) }
    }

    public func enregistrer(notes: String, pour id: UUID) throws {
        try avecLaFiche(id) { try Disque.ecrire(Data(notes.utf8), $0.url(.notes)) }
    }

    public func oublierLesParoles(horsDe transcription: Transcription, de id: UUID) throws {
        // Un dossier disparu ne prouve pas que ces mots n'existent plus.
        try verifierRacine()
        guard let avant = try mots(id) else { return }
        var retraits: [Piste: [Mot]] = [:]
        let apres = avant.encoreDans(transcription) { piste, mot in retraits[piste, default: []].append(mot) }
        guard !retraits.isEmpty else { return }
        func partis(_ piste: Piste) -> [Mot] { retraits[piste] ?? [] }
        // Sans casque, le micro entend aussi le son du Mac, un peu plus tard : ses extraits du même moment partent avec.
        let entendusAuMicro = partis(.moi) + partis(.autres).map { Mot($0.texte, $0.debut, $0.fin + Seuils.retardEcho.upperBound) }
        let voix = try separation(id)
        try effacer([(Piste.moi, entendusAuMicro), (.autres, partis(.autres))].flatMap { piste, mots in
            Set((voix?.variantes(piste) ?? []).flatMap(\.extraits.values))
                .filter { e in mots.contains { e.contient($0) || ($0.debut < e.fin && e.debut < $0.fin) } }
                .map { dossier(id).url(.extrait(piste, $0)) }
        })
        try ecrire(apres, .mots, pour: id)
    }

    private func lire<T: Decodable>(_ f: DossierReunion.Fichier, de id: UUID) throws -> T? {
        guard dossier(id).existe(f) else { return nil }
        do { return try dossier(id).lire(T.self, f) } catch { throw absente(id) }
    }

    private func ecrire(_ valeur: some Encodable, _ f: DossierReunion.Fichier, pour id: UUID) throws {
        try avecLaFiche(id) { try $0.ecrire(valeur, f) }
    }

    /// Un texte n'est écrit que si sa réunion existe encore.
    private func avecLaFiche(_ id: UUID, _ action: (DossierReunion) throws -> Void) throws {
        try ecritures.withLock {
            guard dossier(id).existe(.reunion) else { throw absente(id) }
            try action(dossier(id))
        }
    }

    // MARK: Supprimer

    /// L'en-tête des fichiers ne donne pas leur longueur : les raccourcir suffit.
    public func couperLeSon(_ id: UUID, prise: Int, a secondes: Double) throws {
        try verifierRacine()
        let octets = FormatSon.enTete.count + Int(secondes * Double(FormatSon.cadence)) * MemoryLayout<Float>.size
        for caf in Piste.allCases.map({ dossier(id).url(.son($0, prise: prise)) }) where FormatSon.duree(caf: caf) > secondes {
            guard truncate(caf.path, off_t(octets)) == 0 else { throw ErreurReunions.ecritureImpossible }
        }
    }

    public func supprimer(_ sous: DossierReunion.Sous, de id: UUID) throws { try effacer([dossier(id).url(sous)]) }

    public func supprimerTranscription(_ id: UUID) throws {
        let d = dossier(id)
        try supprimerLeSon(id)
        try effacer([d.url(.morceaux)])
        try effacer([d.url(.transcription)])
    }

    /// Les morceaux de cette version partent aussi : la prochaine rédaction peut reprendre le même numéro.
    public func supprimerCompteRendu(_ id: UUID, version: Int) throws {
        let d = dossier(id)
        try effacer([d.url(.compteRendu(version: version)), d.url(.morceau(version: version, numero: 1)).deletingLastPathComponent()])
    }

    public func supprimer(_ id: UUID) throws {
        try verifierRacine()
        try ecritures.withLock {
            let d = dossier(id)
            guard FileManager.default.fileExists(atPath: d.url.path) else { return }
            var r = fiche(id) ?? ficheDeSecours(id)
            r.statut = .aSupprimer
            // Sur un disque plein, la marque ne s'écrit pas, et supprimer est justement ce qui rend de la place.
            do { try d.ecrire(r, .reunion) } catch ErreurReunions.disquePlein {}
            try vider(d)
        }
    }

    /// La fiche part en dernier : c'est elle qui dit, au lancement suivant, de finir une suppression coupée.
    private func vider(_ d: DossierReunion) throws {
        let contenu = (try? FileManager.default.contentsOfDirectory(atPath: d.url.path)) ?? []
        try effacer(contenu.filter { $0 != DossierReunion.Fichier.reunion.chemin }.map { d.url.appending(path: $0) })
        try effacer([d.url])
    }

    /// Les restes d'une écriture coupée partent avec le son et la transcription : ils en contiennent. Plus aucun moteur n'écrit
    /// alors dans cette réunion.
    private func supprimerLeSon(_ id: UUID) throws {
        let d = dossier(id), present = d.presence.son
        let effacement = Result { try effacer([d.url(.son), d.url(.voix)] + restes(d.url)) }
        // Même si les extraits ont résisté : au passage suivant, plus rien ne dirait que le son vient de partir.
        // Pas l'heure passée à `purger`, qui est en avance : les écrans affichent cette date.
        if present, !d.presence.son, fiche(id) != nil { _ = try modifier(id) { $0.sonSupprimeLe = .now } }
        try effacement.get()
    }

    /// Essaie tout avant de signaler un échec. Ce qui est déjà absent n'en est pas un.
    private func effacer(_ urls: [URL]) throws {
        var echec = false
        for u in urls {
            do {
                try FileManager.default.removeItem(at: u)
            } catch let e as CocoaError where e.code == .fileNoSuchFile {
            } catch {
                echec = true
            }
        }
        if echec { throw ErreurReunions.ecritureImpossible }
    }

    // MARK: Au lancement, puis toutes les heures

    /// Un échec sur une réunion n'empêche pas l'application de s'ouvrir : `purger`, appelé ensuite, essaie à nouveau.
    public func reprendre() throws {
        let ids = try identifiants()
        // Les suppressions d'abord : elles rendent la place dont les écritures ont besoin.
        for id in ids where fiche(id)?.statut == .aSupprimer { try? vider(dossier(id)) }
        try? effacer(restes(racine))
        rangerLesRefus()
        for id in ids {
            // Refuse un dossier qui contient quelque chose. Vide, c'est la fin d'une suppression ou un tout premier fichier jamais fini.
            rmdir(dossier(id).url.path)
            if fiche(id)?.statut == .enregistrement { try? interrompre(id) }
        }
    }

    /// Fichiers à moitié écrits. `avant` : un moteur en écrit peut-être un en ce moment.
    private func restes(_ dossier: URL, avant: Date = .distantFuture) -> [URL] {
        let fichiers = FileManager.default.enumerator(at: dossier, includingPropertiesForKeys: [.contentModificationDateKey])
        return (fichiers?.compactMap { $0 as? URL } ?? []).filter { f in
            f.pathExtension == "partiel"
                && (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { $0 < avant } ?? true
        }
    }

    /// Un refus que l'arrêt n'a pas eu le temps de ranger reste un refus.
    private func interrompre(_ id: UUID) throws {
        let d = dossier(id)
        _ = try modifier(id) { r in
            r.statut = r.refuseLe == nil ? .interrompue : .refusee
            for i in r.prises.indices where r.prises[i].duree == 0 { r.prises[i].duree = d.duree(prise: r.prises[i].numero) }
        }
    }

    public func purger(maintenant: Date, _ conformite: Conformite?) throws {
        var echec: (any Error)?
        let ids = try identifiants()
        try? effacer(restes(racine, avant: .now - Seuils.purge))
        for id in ids {
            do { try purger(id, maintenant, conformite) } catch { echec = echec ?? error }
        }
        if let echec { throw echec }
    }

    public func purges(_ r: Reunion, maintenant: Date, _ conformite: Conformite?) -> [Purge] {
        Purge.pour(r, presence(r.id), maintenant: maintenant, conformite, creeLe: creation(r.id))
    }

    private func purger(_ id: UUID, _ maintenant: Date, _ conformite: Conformite?) throws {
        var r = fiche(id) ?? ficheDeSecours(id)
        // Une coupure que `reprendre` n'a pas pu noter.
        if r.statut == .enregistrement, maintenant >= r.sonAuPlusTard, !ecriteDepuisUnJour(dossier(id)) {
            try? interrompre(id)
            r.statut = r.refuseLe == nil ? .interrompue : .refusee
        }
        for purge in purges(r, maintenant: maintenant, conformite) {
            switch purge {
            case .preparer: _ = try modifier(id) { $0.statut = .acceptee }
            case .son: try supprimerLeSon(id)
            case .transcription: try supprimerTranscription(id)
            case .reunion: try supprimer(id)
            }
        }
    }

    /// La réunion s'enregistre peut-être encore : reprise des jours plus tard, ou horloge du Mac remise à l'heure. Ces dates-là
    /// suivent l'horloge quand elle saute, pas celles de la fiche.
    private func ecriteDepuisUnJour(_ d: DossierReunion) -> Bool {
        let sons = (try? FileManager.default.contentsOfDirectory(at: d.url(.son), includingPropertiesForKeys: nil)) ?? []
        return ([d.url(.reunion)] + sons).contains { fichier in
            let date = try? fichier.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return date.map { abs($0.timeIntervalSinceNow) < 86_400 } ?? false
        }
    }

    // MARK: Réglages

    private var urlDesReglages: URL { racine.appending(path: "reglages.json") }

    /// Des réglages absents ou abîmés reprennent leurs valeurs de départ : ils ne doivent pas fermer l'accès aux réunions.
    public func reglages() throws -> Reglages {
        try verifierRacine()
        guard FileManager.default.fileExists(atPath: urlDesReglages.path) else { return Reglages() }
        // Ceux-là existent, mais macOS refuse de les ouvrir : ils ne doivent être ni remplacés, ni pris pour un dossier disparu.
        guard let donnees = try? Data(contentsOf: urlDesReglages) else { throw ErreurReunions.ecritureImpossible }
        return (try? LigneJSON.lire(Reglages.self, donnees)) ?? Reglages()
    }

    public func enregistrer(_ reglages: Reglages) throws {
        try verifierRacine()
        try ecritures.withLock { try Disque.ecrire(LigneJSON.ecrire(reglages), urlDesReglages) }
    }
}
