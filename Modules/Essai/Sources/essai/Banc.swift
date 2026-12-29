import Foundation
import Noyau
import Preparation
import Stockage

/// L'application sans ses écrans : mêmes services, reliés de la même façon.
@MainActor final class Banc {
    private struct AucuneVisio: EcouteVisio {
        func evenements() -> AsyncStream<EvenementVisio> { AsyncStream { $0.finish() } }
        var enCours: Bool { false }
    }

    /// En secondes. La personne fermerait des applications, l'essai non.
    private static let attenteMemoire = 900.0

    let catalogue: Catalogue
    let atelier: AtelierLocal
    private let journal: LanceurReleve.Journal

    init(_ racine: URL, _ o: Options, tuer: @escaping @Sendable (DemandeMoteur, Double) -> Bool = { _, _ in false }) throws {
        let rangement = try RangementFichiers(racine: racine)
        try rangement.reprendre()
        catalogue = Catalogue(rangement)
        let lanceur = LanceurReleve(moteur: MoteurEnfant(programmes: o.programmes, modeles: o.modeles, manifeste: o.manifeste), tuer: tuer)
        journal = lanceur.journal
        atelier = AtelierLocal(
            catalogue: catalogue, recherche: RechercheFichiers(rangement), ecoute: AucuneVisio(), lanceur: lanceur, manifeste: o.manifeste,
            modeles: o.modeles)
    }

    var releves: [Releve] { journal.releves }

    /// Enregistre la réunion d'essai comme l'application : une prise, deux pistes, puis « acceptée ».
    func ajouter(_ dossier: URL, _ verite: Verite, rediger: Bool = true) throws -> UUID {
        let debut = (try? Date("\(verite.date)T10:00:00Z", strategy: .iso8601)) ?? .now
        var reunion = Reunion(
            titre: verite.titre, debut: debut, prises: [PriseDeSon(numero: 1, debut: debut, prevenusLe: debut)],
            visio: verite.participants.contains { $0.piste == .autres }, noms: [0: verite.proprietaire])
        reunion.versionVoulue = rediger ? 1 : 0
        catalogue.ajouter(reunion)
        let d = catalogue.rangement.dossier(reunion.id)
        for piste in Piste.allCases { try enregistrer(dossier.appending(path: "\(piste.rawValue).wav"), vers: d.url(.son(piste, prise: 1))) }
        catalogue.modifier(reunion.id) {
            $0.prises[0].duree = d.duree(prise: 1)
            $0.statut = .acceptee
        }
        catalogue.relire(reunion.id)
        return reunion.id
    }

    /// Par minutes : deux heures d'un seul coup prendraient 500 Mo.
    private func enregistrer(_ wav: URL, vers caf: URL) throws {
        guard FileManager.default.fileExists(atPath: wav.path) else { return }
        let son = try SonWav(wav)
        try Disque.creerDossier(caf.deletingLastPathComponent())
        try FormatSon.enTete.write(to: caf)
        let sortie = try FileHandle(forWritingTo: caf)
        defer { try? sortie.close() }
        try sortie.seekToEnd()
        for debut in stride(from: 0, to: son.duree, by: 60) {
            try autoreleasepool { try sortie.write(contentsOf: son.passage(Intervalle(debut, debut + 60)).withUnsafeBytes { Data($0) }) }
        }
    }

    /// Jusqu'à ce que la file n'ait plus rien à faire pour cette réunion.
    func attendre(_ id: UUID) async throws {
        var sansPlace = 0.0
        while let etat = atelier.etats[id] {
            if case .arretee(let code) = etat.activite { throw ErreurEssai(raison: "Étape « \(etat.etape) » arrêtée : \(code.rawValue)") }
            sansPlace = etat.activite == .enAttente(.memoire) ? sansPlace + 0.2 : 0
            if sansPlace > Self.attenteMemoire { throw ErreurEssai(raison: "Pas assez de mémoire libre pour ouvrir le modèle de rédaction.") }
            try await Task.sleep(for: .milliseconds(200))
        }
        if let probleme = catalogue.probleme { throw ErreurEssai(raison: "Problème signalé à l'écran : \(probleme)") }
    }
}

/// Un essai part de rien : une réunion restée là fausserait les mesures.
func dossierNeuf(_ url: URL) throws {
    let contenu = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    guard contenu.isEmpty else { throw ErreurEssai(raison: "Le dossier de sortie n'est pas vide : \(url.path)") }
}
