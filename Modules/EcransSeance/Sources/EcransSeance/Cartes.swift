import Apparence
import Noyau
import SwiftUI

/// Écran 7. Propose, ne lance jamais.
struct Proposition: View {
    let contexte: Contexte
    let seance: SeanceLocale
    let apres: SeanceLocale.Suite?

    var body: some View {
        if seance.place.insuffisante {
            Carte(titre: titre, phrase: "Il n'y a plus assez de place sur ce Mac pour enregistrer.", avertissement: apres?.rappel) {
                BoutonLarge("Fermer", action: seance.renoncer).keyboardShortcut(.cancelAction)
            }
        } else if Accueil.microAAutoriser(contexte) {
            Carte(
                titre: titre, phrase: "L'enregistrement n'est pas encore possible : il manque une autorisation.",
                avertissement: apres?.rappel
            ) {
                BoutonLarge("Terminer la mise en place", action: contexte.terminerLaMiseEnPlace).boutonPrincipal()
                pasCetteFois
            }
        } else {
            Carte(titre: titre, phrase: "Voulez-vous l'enregistrer ?", avertissement: apres?.rappel) {
                BoutonLarge("Enregistrer cette réunion…") { seance.demander(suiteDe: nil) }.boutonPrincipal()
                pasCetteFois
            }
        }
    }

    private var titre: String { "Une réunion à distance a commencé" }

    private var pasCetteFois: some View {
        BoutonLarge("Pas cette fois", action: seance.renoncer).keyboardShortcut(.cancelAction)
    }
}

/// Écran 10. L'enregistrement continue pendant la question.
struct QuestionDeFin: View {
    let contexte: Contexte
    let seance: SeanceLocale
    let cause: CauseArret

    var body: some View {
        if seance.arretEnCours {
            Carte(titre: titre, phrase: "Arrêt de l'enregistrement…")
        } else {
            // L'alerte en cours sans son bouton : la question a déjà les siens.
            Carte(titre: titre, phrase: phrase, avertissement: seance.alerte?.phrase) { boutons }
        }
    }

    @ViewBuilder private var boutons: some View {
        if cause == .visioReprise {
            BoutonLarge("C'est la même réunion, continuer", action: seance.continuer).boutonPrincipal()
            BoutonLarge("C'est une autre réunion, arrêter") { Task { await seance.arreterEtRediger() } }
        } else {
            BoutonLarge(
                contexte.atelier.redactionPossible ? "Arrêter et rédiger le compte rendu" : "Arrêter et écrire la transcription"
            ) { Task { await seance.arreterEtRediger() } }
                .boutonPrincipal()
            if cause == .autreVisio {
                // Sans touche : Échap ne doit pas affirmer à la place de la personne.
                BoutonLarge("Tout le monde est prévenu, continuer", action: seance.continuer)
                BoutonConfirme(
                    "Copier le message pour les participants", confirmation: "Message copié", large: true,
                    action: contexte.copierLeMessage)
            } else {
                BoutonLarge("Continuer l'enregistrement", action: seance.continuer).keyboardShortcut(.cancelAction)
            }
        }
    }

    private var titre: String {
        switch cause {
        case .clic: "La réunion est finie ?"
        case .visioTerminee: "La réunion à distance semble terminée"
        case .silence: "L'application n'entend plus personne"
        case .autreVisio: "Une autre réunion à distance a commencé"
        case .visioReprise: "La réunion à distance a repris"
        }
    }

    private var phrase: String {
        switch cause {
        case .autreVisio:
            "Elle s'enregistre aussi. Avez-vous prévenu tout le monde ? Sans réponse dans la minute, l'enregistrement s'arrête. "
                + "Sans votre accord, elle n'est pas gardée."
        case .visioReprise:
            "Est-ce la même réunion ? Sans réponse, la suite est gardée aussi. "
                + "Si c'est une autre, arrêtez : seule la première sera gardée."
        case .clic: "L'enregistrement continue. Sans réponse pendant \(minutes(Seuils.arretDeSecours)) minutes, il s'arrête."
        case .visioTerminee: "L'enregistrement continue tant que quelqu'un parle."
        case .silence:
            "Depuis \(minutes(seance.silence)) minutes. L'enregistrement continue. "
                + "Il s'arrêtera au bout de \(minutes(Seuils.silenceMaximal)) minutes sans parole."
        }
    }
}

private func minutes(_ secondes: Double) -> Int { Int(secondes / 60) }

/// Écran 11. L'enregistrement est déjà arrêté quand la question s'affiche. Aucune touche ne répond à la place d'un clic.
struct QuestionApresRefus: View {
    let contexte: Contexte
    let seance: SeanceLocale
    let reunion: UUID

    var body: some View {
        Carte(
            titre: "L'enregistrement est arrêté",
            phrase: "Voulez-vous aussi supprimer ce qui a été enregistré et vos notes ? "
                + "Sans réponse, tout sera supprimé après \(24 * Seuils.joursApresRefus) heures.",
            avertissement: contexte.manqueDePlace
        ) {
            BoutonLarge("Tout supprimer") { seance.toutSupprimer(reunion) }.boutonPrincipal(Couleur.rouge)
            BoutonLarge("Garder ce qui précède le refus") { seance.garder(reunion) }
        }
    }
}

/// Ce qui suit un arrêt : bonne nouvelle, question ou problème.
struct SuiteDeLArret: View {
    let contexte: Contexte
    let seance: SeanceLocale
    let suite: SeanceLocale.Suite

    var body: some View {
        switch suite {
        case .enPreparation(let id):
            Carte(titre: suite.titre, phrase: contexte.preparationEnMots) { voirLAvancement(id) }
        case .arretDeSecours(let id, let cause, let heure):
            Carte(titre: suite.titre, phrase: "Arrêté \(Horaire.quand(heure)). \(cause.phrase) \(contexte.preparationEnMots)") {
                voirLAvancement(id)
                fermer
            }
        case .disquePlein(let id):
            Carte(
                titre: suite.titre, phrase: "\(garde(id)) \(contexte.preparationEnMots)",
                avertissement: "Le disque est plein : libérez de la place."
            ) {
                voirLAvancement(id)
                fermer
            }
        case .coupee(let id, let endormiLe):
            let reprendre = BoutonLarge("Reprendre l'enregistrement…") { seance.demander(suiteDe: id) }
            let rediger = BoutonLarge(contexte.atelier.redactionPossible ? "Rédiger le compte rendu" : "Écrire la transcription") {
                seance.garder(id)
            }
            if let endormiLe {
                // Le Mac fermé, la réunion est sans doute finie.
                Carte(
                    titre: suite.titre, phrase: "Le Mac s'est mis en veille \(Horaire.quand(endormiLe)). \(garde(id))",
                    avertissement: contexte.manqueDePlace
                ) {
                    rediger.boutonPrincipal()
                    reprendre
                }
            } else {
                Carte(titre: suite.titre, phrase: garde(id), avertissement: contexte.manqueDePlace) {
                    reprendre.boutonPrincipal()
                    rediger
                }
            }
        case .tropCourte(let id):
            let notes = !(contexte.catalogue.notes[id] ?? "").allSatisfy(\.isWhitespace)
            Carte(
                titre: suite.titre,
                phrase: "Il n'y a pas assez de paroles pour un compte rendu."
                    + (notes ? " Supprimer l'enregistrement supprime aussi vos notes privées." : "")
            ) {
                BoutonLarge("Garder la transcription seule") { seance.garderLaTranscriptionSeule(id) }.boutonPrincipal()
                BoutonLarge(notes ? "Supprimer l'enregistrement et mes notes" : "Supprimer cet enregistrement") { seance.toutSupprimer(id) }
            }
        case .sansParole(let id):
            Carte(
                titre: suite.titre,
                phrase: "L'application n'a entendu personne. Elle vérifie quand même le son."
            ) {
                voirLAvancement(id)
                fermer
            }
        case .nonRangee:
            Carte(
                titre: suite.titre, phrase: "Le son est gardé, mais cette réunion n'a pas pu être mise à jour.",
                avertissement: "S'il manque de la place sur ce Mac, libérez-en : l'application réessaie toute seule.")
        case .supprimee:
            Carte(titre: suite.titre, phrase: "Tout a été supprimé de cette réunion.") { fermer }
        case .suppressionRefusee(let id):
            Carte(
                titre: suite.titre,
                phrase: "Des fichiers de cette réunion restent sur ce Mac. L'application réessaiera aussi toute seule."
            ) {
                BoutonLarge("Réessayer la suppression") { seance.toutSupprimer(id) }.boutonPrincipal(Couleur.rouge)
                fermer
            }
        }
    }

    private func voirLAvancement(_ id: UUID) -> some View {
        BoutonLarge("Voir l'avancement") {
            contexte.aiguillage.montrer(id)
            seance.fermerLaSuite()
        }
        .boutonPrincipal()
    }

    private var fermer: some View {
        BoutonLarge("Fermer", action: seance.fermerLaSuite).keyboardShortcut(.cancelAction)
    }

    private func garde(_ id: UUID) -> String { Horaire.minutesGardees(contexte.catalogue[id]?.duree ?? 0) }
}

/// Ce qui arrête l'enregistrement sans un clic, le Mac éveillé et le disque libre.
package enum ArretSeul {
    case silence
    /// Plus une parole non plus, mais l'application n'entendait plus la salle.
    case microEnPanne
    case visioTerminee, autreVisio, clic, dureeMaximale

    var phrase: String {
        switch self {
        case .silence: "Personne n'avait parlé depuis \(minutes(Seuils.silenceMaximal)) minutes."
        case .microEnPanne: "Le micro ne recevait plus aucun son."
        case .visioTerminee: "La réunion à distance était finie et plus personne ne parlait."
        case .autreVisio: "Une autre réunion à distance avait commencé. Elle n'est pas gardée."
        case .clic: "Vous aviez cliqué sur Arrêter."
        case .dureeMaximale: "Un enregistrement dure \(minutes(Seuils.dureeMaximale) / 60) heures au plus."
        }
    }
}

extension Horaire {
    /// « à 17:58 », « hier à 17:58 » ou « le 24 décembre à 17:58 » : une carte se lit parfois le lendemain.
    static func quand(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "à \(heure(date))" }
        return Calendar.current.isDateInYesterday(date) ? "hier à \(heure(date))" : "le \(moment(date))"
    }
}

extension SeanceLocale.Suite {
    var titre: String {
        switch self {
        case .enPreparation: "Enregistrement terminé"
        case .arretDeSecours, .disquePlein, .coupee, .nonRangee: "L'enregistrement s'est arrêté"
        case .tropCourte: "Enregistrement trop court"
        case .sansParole: "Aucune parole entendue"
        case .supprimee: "C'est supprimé"
        case .suppressionRefusee: "La suppression n'a pas abouti"
        }
    }

    /// Quand une réunion à distance est proposée par-dessus cette carte : la personne croit peut-être que tout s'enregistre encore.
    var rappel: String? {
        switch self {
        case .enPreparation, .supprimee: nil
        case .arretDeSecours, .disquePlein, .coupee, .nonRangee: "Votre enregistrement précédent s'est arrêté. Il est gardé."
        case .tropCourte: "Votre enregistrement précédent est trop court pour un compte rendu. Il est gardé."
        case .sansParole: "Aucune parole entendue dans votre enregistrement précédent. Il est gardé."
        case .suppressionRefusee: "La suppression de votre enregistrement précédent n'a pas abouti."
        }
    }

    /// Dit par VoiceOver après le titre, quand la carte attend un choix.
    var question: String? {
        switch self {
        case .coupee: "Voulez-vous reprendre l'enregistrement ou garder ce qui précède ?"
        case .tropCourte: "Voulez-vous garder la transcription ?"
        case .suppressionRefusee: "Des fichiers restent sur ce Mac."
        case .enPreparation, .arretDeSecours, .disquePlein, .sansParole, .nonRangee, .supprimee: nil
        }
    }
}

extension Contexte {
    /// Sans cette phrase, un bouton qui garde l'enregistrement semblerait ne rien faire.
    fileprivate var manqueDePlace: String? {
        catalogue.problemes.contains(.disquePlein) ? "Le disque est plein : libérez de la place pour garder l'enregistrement." : nil
    }
}
