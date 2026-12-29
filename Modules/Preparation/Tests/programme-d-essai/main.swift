import Foundation
import Noyau
import Preparation
import Soutien

// Avec trois dossiers (réunions, modèles, moteurs) : la file de l'application, sans écran. Se termine quand il ne reste rien à faire.
// Les tests la tuent en plein travail.
// Sans argument, sous le nom d'un moteur : écrit sans arrêt dans le dossier de la réunion, pour éprouver les suppressions.

private struct AucuneVisio: EcouteVisio {
    let enCours = false
    func evenements() -> AsyncStream<EvenementVisio> { AsyncStream { _ in } }
}

private struct AucuneRecherche: Recherche {
    func chercher(_ texte: String) async throws -> [Trouvaille] { [] }
    func passages(pour question: String, limite: Int) async throws -> [Passage] { [] }
}

let dossiers = CommandLine.arguments.dropFirst().map { URL(filePath: $0, directoryHint: .isDirectory) }
guard dossiers.count == 3 else {
    await ServiceMoteur.servir { appel, dire in
        guard case .rediger(let dossier, let demande) = appel.demande else { return }
        dire(.avancement(0.5))
        var n = 0
        while true {
            n += 1
            try dossier.ecrire([n], .morceau(version: demande.version, numero: n % 50))
        }
    }
}
let (reunions, modeles, moteurs) = (dossiers[0], dossiers[1], dossiers[2])
let manifeste = try ManifesteModeles.lire(modeles.appending(path: "manifeste.json"))
let catalogue = Catalogue(try RangementSurDisque(reunions))
let atelier = AtelierLocal(
    catalogue: catalogue, recherche: AucuneRecherche(), ecoute: AucuneVisio(),
    lanceur: MoteurEnfant(programmes: moteurs, modeles: modeles, manifeste: manifeste), manifeste: manifeste, modeles: modeles)
atelier.demarrer()
// La mémoire libre du Mac d'essai ne doit pas décider du résultat.
for id in atelier.etats.keys { atelier.insister(id) }
while !atelier.etats.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
