import Foundation
import Noyau
import Synchronization

/// Tue chaque moteur une fois, en plein travail. Pour la rédaction, après le premier morceau écrit : c'est lui qui doit resservir.
final class Coupes: Sendable {
    private struct Etat {
        var faites: Set<String> = []
        /// Morceaux écrits avant la coupe, et leur date.
        var morceaux: [String: Date] = [:]
        var reecrits: Set<String> = []
    }
    private let etat = Mutex(Etat())

    var morceauxGardes: (gardes: Int, reecrits: Int) { etat.withLock { ($0.morceaux.count, $0.reecrits.count) } }

    func tuer(_ demande: DemandeMoteur, _ part: Double) -> Bool {
        etat.withLock { e in
            let encore = !e.faites.contains(demande.nom)
            let moment: Bool
            switch demande {
            case .chauffer: moment = true
            // Tard : la première piste est finie, et ce que le moteur aurait écrit trop tôt se verrait à la reprise.
            case .transcrire, .separer: moment = part >= 0.7
            case .rediger(let dossier, let d):
                let presents = Self.morceaux(dossier.url(.morceau(version: d.version, numero: 0)).deletingLastPathComponent())
                if encore { e.morceaux = presents }
                e.reecrits.formUnion(e.morceaux.filter { presents[$0.key] != $0.value }.keys)
                moment = !presents.isEmpty
            case .repondre: moment = false
            }
            if encore, moment { e.faites.insert(demande.nom) }
            return encore && moment
        }
    }

    private static func morceaux(_ dossier: URL) -> [String: Date] {
        let fichiers = (try? FileManager.default.contentsOfDirectory(at: dossier, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return fichiers.filter { $0.pathExtension == "json" }.reduce(into: [:]) {
            $0[$1.lastPathComponent] = try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
    }
}

/// La réunion préparée une fois, et ce que chaque moteur a coûté.
struct Passe {
    let dossier: DossierReunion
    let releves: [Releve]
}

/// La même réunion deux fois : sans arrêt, puis avec un moteur tué à chaque étape. Vrai si tout ce qui est écrit est pareil.
@MainActor func coupures(_ o: Options) async throws -> Bool {
    try dossierNeuf(o.sortie)
    let verite = try Verite.lire(o.sujet), coupes = Coupes()

    func preparer(_ nom: String, tuer: @escaping @Sendable (DemandeMoteur, Double) -> Bool) async throws -> Passe {
        let banc = try Banc(o.sortie.appending(path: nom), o, tuer: tuer)
        let id = try banc.ajouter(o.sujet, verite)
        banc.atelier.demarrer()
        try await banc.attendre(id)
        await banc.atelier.arreter()
        print("Réunion \(verite.id), \(nom)")
        afficher(banc.releves)
        return Passe(dossier: banc.catalogue.rangement.dossier(id), releves: banc.releves)
    }
    let entiere = try await preparer("sans arrêt") { _, _ in false }
    let coupee = try await preparer("avec arrêts") { coupes.tuer($0, $1) }
    return try comparer(entiere, coupee, coupes.morceauxGardes)
}

func comparer(_ entiere: Passe, _ coupee: Passe, _ morceaux: (gardes: Int, reecrits: Int)) throws -> Bool {
    var reussi = true
    func verifier(_ quoi: String, _ vrai: Bool) {
        print("\(vrai ? "oui" : "NON")  \(quoi)")
        reussi = reussi && vrai
    }
    for etape in Set(entiere.releves.map(\.nom)).sorted() {
        let siens = coupee.releves.filter { $0.nom == etape }
        verifier("\(etape) : arrêté une fois, puis fini", siens.map { $0.mesure != nil } == [false, true])
    }
    if entiere.dossier.existe(.compteRendu(version: 1)) {
        verifier(
            "rédaction reprise avec \(morceaux.gardes) morceau(x) déjà écrit(s), aucun refait", morceaux.gardes > 0 && morceaux.reecrits == 0)
    }
    let fichiers = [DossierReunion.Fichier.mots, .separation, .controle, .transcription, .compteRendu(version: 1)]
    for f in fichiers where entiere.dossier.existe(f) {
        verifier("\(f.chemin) identique", try contenu(entiere.dossier.url(f)) == contenu(coupee.dossier.url(f)))
    }
    return reussi
}

/// Sans les identifiants tirés au hasard ni l'heure d'écriture.
func contenu(_ fichier: URL) throws -> NSObject? {
    func nettoyer(_ x: Any) -> Any {
        if let objet = x as? [String: Any] { return objet.filter { !["id", "creeLe"].contains($0.key) }.mapValues(nettoyer) }
        return (x as? [Any])?.map(nettoyer) ?? x
    }
    guard let donnees = try? Data(contentsOf: fichier) else { return nil }
    return nettoyer(try JSONSerialization.jsonObject(with: donnees)) as? NSObject
}
