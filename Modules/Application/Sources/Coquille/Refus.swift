import AppKit
import Apparence
import Noyau
import SwiftUI

struct ProfilInvalide: Error {}

/// Pourquoi l'application ne s'ouvre pas, et quoi faire.
struct Refus: Equatable {
    let titre: String
    let phrases: [String]

    /// `octetsLibres` : macOS ne dit pas toujours qu'une écriture a échoué faute de place. Mesuré : un disque où plus rien ne
    /// s'écrit en annonce encore deux millions.
    init(_ erreur: any Error, octetsLibres: Int64) {
        let nom = Emplacements.nomAffiche
        if erreur is ProfilInvalide {
            titre = "Configuration de confidentialité incomplète"
            phrases = [
                "Le profil ou la notice de cette version est invalide. Vos réunions n’ont pas été modifiées.",
                "Réinstallez une copie complète de l’application.",
            ]
        } else if erreur as? ErreurReunions == .dejaOuverte {
            titre = "\(nom) est déjà ouvert"
            phrases = [
                "Une autre copie de l'application se sert de vos réunions en ce moment.",
                "Fermez cette fenêtre et continuez dans l'autre copie.",
            ]
        } else if erreur as? ErreurReunions == .disquePlein || octetsLibres < 100_000_000 {
            titre = "Le disque de ce Mac est plein"
            phrases = [
                "\(nom) ne peut pas s'ouvrir. Vos réunions n'ont pas été modifiées.",
                "Libérez de la place, puis ouvrez de nouveau \(nom).",
            ]
        } else {
            titre = "Vos réunions ne s'ouvrent pas"
            phrases = [
                "Leur dossier n'est pas accessible sur ce Mac. L'application n'y a rien modifié.",
                "Redémarrez le Mac, puis ouvrez de nouveau \(nom). Si cela continue, prévenez la personne qui a installé l'application.",
            ]
        }
    }
}

struct PageDeRefus: View {
    let refus: Refus

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TitreDEtat(refus.titre)
            ForEach(refus.phrases, id: \.self) { Text($0).font(Police.lecture).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Quitter") { NSApp.terminate(nil) }.keyboardShortcut(.defaultAction).boutonPrincipal()
            }
            .padding(.top, 12)
        }
        .padding(24)
        .frame(width: 460, alignment: .leading)
        .background(Couleur.page)
        .racineDeFenetre()
    }
}
