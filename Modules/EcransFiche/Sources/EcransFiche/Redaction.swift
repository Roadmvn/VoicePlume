import Apparence
import Noyau
import SwiftUI

/// Où en est la rédaction, dit en une phrase et au plus un geste. Sert au résumé et aux tâches.
struct EtatDeRedaction {
    let phrase: String
    var bouton: String?
    var action: @MainActor () -> Void = {}
}

extension Lecture {
    /// `nil` : rien en cours et rien à signaler.
    var redaction: EtatDeRedaction? {
        let atelier = contexte.atelier
        guard redactionPrevue, let preparation, preparation.etape == .rediger else { return nil }
        let ancienne = compteRendu != nil
        return switch preparation.activite {
        case .arretee:
            EtatDeRedaction(
                phrase: ancienne
                    ? "La nouvelle rédaction a échoué. Votre version est inchangée."
                    : "Le compte rendu n'a pas pu être rédigé. La transcription est prête.",
                bouton: ancienne ? "Réessayer" : "Rédiger à nouveau") { [self] in atelier.reessayer(id) }
        // Pendant une alerte critique du Mac, insister ne changerait rien : le bouton n'est pas montré.
        case .enAttente(.memoire) where atelier.memoire == .critique:
            EtatDeRedaction(phrase: "En attente de mémoire. Fermez des applications : la préparation reprendra seule. Rien n'est perdu.")
        case .enAttente(.memoire):
            EtatDeRedaction(
                phrase: "En attente de mémoire. Fermez des applications, puis reprenez. Rien n'est perdu.",
                bouton: "Reprendre la préparation") { [self] in atelier.insister(id) }
        case .enAttente(.visio):
            EtatDeRedaction(
                phrase: "La rédaction attend la fin de votre réunion à distance, pour ne pas la ralentir.",
                bouton: "Rédiger maintenant") { [self] in atelier.insister(id) }
        case .enAttente(.enregistrement):
            EtatDeRedaction(phrase: "En pause pendant votre enregistrement. La préparation reprendra seule.")
        case .enAttente(.preparationDuMac):
            EtatDeRedaction(phrase: "La rédaction attend que ce Mac soit prêt. Elle commencera seule.")
        case .enAttente(.tour), .enCours:
            EtatDeRedaction(
                phrase: ancienne
                    ? "Nouvelle rédaction en cours. Voici la version précédente."
                    : "Le compte rendu se rédige. Vous pouvez déjà lire la transcription.")
        }
    }
}

/// À la place du résumé ou des tâches quand aucun compte rendu n'existe.
struct SansCompteRendu: View {
    let lecture: Lecture
    let taches: Bool

    var body: some View {
        if let etat = lecture.redaction {
            Vide(titre: taches ? "Les tâches arrivent avec le compte rendu" : "Pas encore de compte rendu", phrase: etat.phrase) {
                if let bouton = etat.bouton { Button(bouton, action: etat.action).boutonPrincipal() }
                lire
            }
        } else if lecture.transcription == nil, lecture.redactionPrevue, lecture.preparation != nil || lecture.presence.son {
            Vide(
                titre: taches ? "Les tâches arrivent avec le compte rendu" : "Pas encore de compte rendu",
                phrase: "Il sera rédigé une fois la transcription prête.") {}
        } else if lecture.transcription == nil {
            Vide(titre: "Aucun compte rendu", phrase: sansTranscription) {}
        } else if lecture.tropCourte || lecture.transcription?.visibles.isEmpty == true {
            Vide(
                titre: taches ? "Aucune tâche relevée" : "Aucun compte rendu",
                phrase: "Il n'y a pas assez de paroles pour un résumé.") { lire }
        } else if lecture.peutRediger {
            Vide(titre: "Aucun compte rendu", phrase: "La transcription est là : vous pouvez en rédiger un.") {
                Button("Rédiger le compte rendu") { lecture.rediger(.trouver(lecture.reunion.modele)) }.boutonPrincipal()
                lire
            }
        } else {
            Vide(
                titre: "Aucun compte rendu",
                phrase: lecture.redactionPrevue
                    ? "Il sera rédigé dès que possible."
                    : (possible ? "" : "\(Self.pasInstallee) ") + "La transcription est prête."
            ) { lire }
        }
    }

    private static let pasInstallee = "La rédaction n'est pas installée sur ce Mac."
    private var possible: Bool { lecture.contexte.atelier.redactionPossible }

    /// Rien ne sera rédigé : dire pourquoi, sans le promettre.
    private var sansTranscription: String {
        if let perdu = lecture.reunion.sonPerdu(lecture.presence) { return perdu }
        if lecture.preparation == nil, !lecture.presence.son { return "Il n'y a pas de transcription pour en rédiger un." }
        return possible ? "Cette réunion est gardée sans compte rendu." : Self.pasInstallee
    }

    private var lire: some View { Button("Lire la transcription") { lecture.contexte.aiguillage.onglet = .transcription } }
}
