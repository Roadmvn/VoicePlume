import Apparence
import AppKit
import EcransFiche
import EcransReunions
import EcransSeance
import Noyau
import SwiftUI

/// Les fenêtres et leurs menus.
/// Aucune ne s'ouvre seule : `Delegue` choisit au lancement. Aucune n'est rouverte par macOS, qui en garderait une image et un titre.
struct Fenetres: Scene {
    enum Identifiant { static let principale = "principale", miseEnPlace = "mise-en-place" }

    let contexte: Contexte
    /// Chaque ouverture de la mise en place repart de ce qui manque à ce moment-là.
    @State private var misesEnPlace = 0

    var body: some Scene {
        Window(Emplacements.nomAffiche, id: Identifiant.principale) { FenetreDesReunions(contexte) }
            .defaultSize(width: 1100, height: 720)
            .windowResizability(.contentMinSize)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .commandsRemoved()
            .commands { Menus(contexte: contexte) { misesEnPlace += 1 } }

        Window("Mise en place", id: Identifiant.miseEnPlace) { MiseEnPlace(contexte: contexte).id(misesEnPlace) }
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .commandsRemoved()

        Settings { EcranReglages(contexte) }
            .restorationBehavior(.disabled)
    }
}

/// La liste et la fiche, avec les feuilles et les alertes qu'elles demandent.
public struct FenetreDesReunions: View {
    private let contexte: Contexte

    public init(_ contexte: Contexte) { self.contexte = contexte }

    public var body: some View {
        FenetrePrincipale(contexte) { FicheReunion(contexte, reunion: $0) }
            .demandesDeReunion(contexte)
    }
}

private struct MiseEnPlace: View {
    let contexte: Contexte
    @Environment(\.dismissWindow) private var fermer

    var body: some View {
        PremierLancement(contexte) {
            fermer(id: Fenetres.Identifiant.miseEnPlace)
            contexte.aiguillage.ouvrirFenetre()
        }
    }
}

extension Application {
    /// Un enregistrement coupé ou un refus sans réponse : la fenêtre s'ouvre dessus, même avec la session.
    var attendUneReponse: Bool { contexte.catalogue.reunions.contains { [.interrompue, .refusee].contains($0.statut) } }
}
