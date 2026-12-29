// Exécute la même installation que le bouton, depuis le DMG monté et sans interface graphique.
import Foundation

@main
struct Essai {
    static func main() async throws {
        let ressources = URL(fileURLWithPath: CommandLine.arguments[1])
        let cible = URL(fileURLWithPath: CommandLine.arguments[2])
        let app = try await Installation.installer(ressources: ressources, dans: cible) { texte, _ in print(texte) }
        print("Installation vérifiée dans \(app.path)")
        do {
            _ = try await Installation.installer(ressources: ressources, dans: cible) { _, _ in }
            fatalError("Une installation existante a été écrasée.")
        } catch let erreur as Installation.Echec where erreur.raison.contains("existe déjà") {
            print("Installation existante préservée.")
        }
    }
}
