import Apparence
import Noyau
import SwiftUI

// Les deux pages d'autorisation, communes au premier lancement et au panneau du rappel.

/// Zone centrale, de même hauteur avant et après l'accord : rien ne saute.
private struct Zone<Contenu: View>: View {
    @ViewBuilder let contenu: Contenu

    var body: some View {
        VStack(spacing: 12) { contenu }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(Couleur.action.opacity(0.055), in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Couleur.action.opacity(0.18)) }
    }
}

/// Écran 3.
struct PageMicro: View {
    let contexte: Contexte
    let accueil: Accueil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch accueil.etatMicro {
            case .jamaisDemande:
                Explication(titre, "Votre Mac va vous demander l'accès au micro. Cliquez sur Autoriser.")
                Zone {
                    if accueil.demandeEnCours {
                        Precision("En attente de votre réponse à la fenêtre de macOS…", police: Police.controle)
                    } else {
                        Button("Demander l'accès au micro") { Task { await accueil.demanderLeMicro() } }.boutonPrincipal()
                    }
                }
            case .autorise:
                Explication(titre, "Micro autorisé. Dites quelques mots : la barre doit bouger.")
                Zone {
                    HStack(spacing: 12) {
                        Text("Micro")
                        ChoixDuMicro(contexte)
                    }
                    Precision(contexte.microDeRemplacement)
                    BarreDeNiveau("Micro", niveau: accueil.niveau)
                }
                .task(id: contexte.catalogue.reglages.micro) { await accueil.ecouterLeMicro() }
                if accueil.rienEntendu { Avertissement("Nous n'entendons rien. Choisissez un autre micro.") }
            case .refuse:
                Explication(
                    "Le micro est bloqué",
                    "Ouvrez Réglages Système, puis Confidentialité et sécurité, puis Micro, et activez \(Emplacements.nomAffiche). "
                        + "Si votre Mac propose Quitter et rouvrir, acceptez.")
                Zone {
                    Button("Ouvrir Réglages Système") { contexte.gestes.ouvrirReglagesDuMac(.micro) }.boutonPrincipal()
                    Button("Vérifier à nouveau", action: accueil.verifierLeMicro)
                    RienNAChange(accueil.verifieLe)
                }
            case .absent:
                Explication(titre, "Aucun micro trouvé. Branchez un micro.")
                Zone {
                    Button("Chercher à nouveau", action: accueil.verifierLeMicro).boutonPrincipal()
                    RienNAChange(accueil.verifieLe)
                }
            }
        }
    }

    private var titre: String { "Autoriser le micro" }
}

/// Écran 4. Facultatif. macOS livre du silence quand l'accès est refusé : seul un vrai son le montre.
struct PageSonDuMac: View {
    let contexte: Contexte
    let accueil: Accueil
    /// Une réunion à distance attend derrière cette page : dire à quoi elle sert, plus si elle est utile.
    var enReunion = false
    @Environment(\.accessibilityReduceMotion) private var sansAnimation

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch accueil.essai {
            case .nonRecu:
                Explication(
                    "Le son du Mac n'arrive pas",
                    "L'accès est sans doute bloqué. Ouvrez Réglages Système, puis Confidentialité et sécurité, "
                        + "puis Enregistrement de l'écran et des sons du système. Activez \(Emplacements.nomAffiche) dans la liste "
                        + "Enregistrement des sons du système uniquement. Si votre Mac propose Quitter et rouvrir, acceptez.",
                    "Sans lui, seul le micro est enregistré.")
                Zone {
                    Button("Ouvrir Réglages Système") { contexte.gestes.ouvrirReglagesDuMac(.sonVisio) }.boutonPrincipal()
                    Button("Vérifier à nouveau", action: essayer)
                }
            case .recu:
                Explication(titre, "Pendant la réunion, vérifiez que la barre « Son du Mac » bouge quand quelqu’un parle à distance.")
                Zone {
                    Label("Le son du Mac est bien reçu.", systemImage: "checkmark.circle.fill")
                        .font(Police.titreCarte).foregroundStyle(Couleur.action)
                    if !enReunion {
                        Precision("Cliquez sur « Continuer » pour passer à la dernière étape.", police: Police.controle)
                    }
                }
            case .enCours:
                Explication(titre, "Si macOS demande l’accès au son, cliquez sur « Autoriser ».")
                Zone {
                    HStack(spacing: 8) {
                        if !sansAnimation { ProgressView().controlSize(.small).accessibilityHidden(true) }
                        Text("Un instant, \(Emplacements.nomAffiche) vérifie le son du Mac…")
                            .font(Police.lecture.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Precision("Le bouton « Continuer » apparaîtra dès que le son sera reçu.", police: Police.controle)
                }
                .multilineTextAlignment(.center)
            case .aFaire:
                if accueil.accesPerdu {
                    Explication(
                        "Autorisation à redonner", "Depuis la mise à jour, votre Mac doit de nouveau autoriser le son du Mac.")
                } else if enReunion {
                    Explication(titre, "Votre Mac va vous le demander : cliquez sur Autoriser.")
                } else {
                    Explication(
                        titre,
                        "Autorisez le son du Mac pour entendre les autres personnes dans vos appels. Tous les sons du Mac peuvent être enregistrés.",
                        "Tout le monde est dans la même pièce ? Choisissez « Plus tard ».")
                }
                Zone { Button("Autoriser", action: essayer).boutonPrincipal() }
            }
        }
    }

    private var titre: String { enReunion ? "Autoriser le son du Mac" : "Des réunions à distance ?" }

    private func essayer() { Task { await accueil.essayerLaVisio() } }
}
