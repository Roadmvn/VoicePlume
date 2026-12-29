import Apparence
import Noyau
import SwiftUI

/// Le premier écran occupe toute la fenêtre tant qu’il n’y a pas d’historique.
struct AucuneReunion: View {
    let contexte: Contexte
    let enregistrable: Bool
    let microBloque: Bool

    var body: some View {
        VStack(spacing: 20) {
            MarqueVocale(60)
            VStack(spacing: 8) {
                Text("Votre première réunion").font(.system(size: 28, weight: .semibold, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Text("VoicePlume prépare la transcription et le compte rendu sur ce Mac.")
                    .font(Police.lecture).foregroundStyle(Couleur.secondaire)
            }
            VStack(alignment: .leading, spacing: 15) {
                Repere("mic", "Dans la même pièce", "Placez le Mac près des participants et laissez-le ouvert.")
                Filet()
                Repere("headphones", "À distance", contexte.catalogue.sonDuMacRecu
                    ? "Le test du son du Mac a réussi. Vérifiez la barre de son pendant l’appel."
                    : "Au prochain écran, autorisez le son du Mac pour inclure les autres voix.")
                Filet()
                Repere("person.2", "Avant de commencer", "Prévenez tout le monde. Vous ajouterez les noms après la réunion.")
            }
            .padding(18)
            .background(Couleur.panneau, in: .rect(cornerRadius: 16))
            .frame(maxWidth: 450)
            if contexte.usage == .essai, contexte.seance.etat.libre {
                Avertissement(TextesConformite.miseAuPoint).frame(maxWidth: 450)
            } else if contexte.usage == .personnel {
                Label(TextesConformite.personnel, systemImage: "lock").foregroundStyle(Couleur.secondaire)
            }
            if microBloque {
                Button(Alerte.autorisation.bouton) { contexte.reparer(.autorisation) }.boutonPrincipal()
            } else if enregistrable, contexte.seance.etat.libre {
                Button { contexte.seance.demander(suiteDe: nil) } label: {
                    Label("Enregistrer une réunion…", systemImage: "record.circle").padding(.horizontal, 10).frame(minHeight: 36)
                }
                .boutonPrincipal()
                Text("Vous pourrez vérifier les réglages avant l’enregistrement.")
                    .font(Police.detail).foregroundStyle(Couleur.secondaire)
            }
        }
        .padding(24)
    }
}

/// Sans sélection, donner un accès direct aux dernières fiches sans en ouvrir une à la place de la personne.
struct AccueilReunions: View {
    let contexte: Contexte

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Réunions récentes").font(Police.titreReunion).accessibilityAddTraits(.isHeader)
            if contexte.catalogue.reunions.isEmpty {
                Text("Choisissez une réunion à vérifier dans la liste.").foregroundStyle(Couleur.secondaire)
            } else {
                ForEach(contexte.catalogue.reunions.prefix(3)) { r in
                    Button { contexte.choisir(r.id) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "doc.text").font(.system(size: 18))
                                .foregroundStyle(Couleur.action).frame(width: 36, height: 36)
                                .background(Couleur.action.opacity(0.10), in: .rect(cornerRadius: 9))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(r.titre).font(Police.lecture.weight(.semibold))
                                    .multilineTextAlignment(.leading).lineLimit(2)
                                Text(Horaire.moment(r.debut)).font(Police.detail).foregroundStyle(Couleur.secondaire)
                                if let etat = contexte.etatDeLigne(r) {
                                    Text(etat.texte).font(Police.detail.weight(.medium)).foregroundStyle(etat.couleur)
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").foregroundStyle(Couleur.secondaire).accessibilityHidden(true)
                        }
                        .padding(14).background(Couleur.panneau, in: .rect(cornerRadius: 12))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Ouvrir cette réunion")
                }
            }
        }
        .frame(maxWidth: 510, alignment: .leading)
        .padding(30)
    }
}

/// « Enregistrement en cours » seulement quand du son s'écrit vraiment.
struct EnregistrementEnCours: View {
    let reunion: Reunion
    let captation: Captation

    var body: some View { PageDEtat(reunion: reunion, titre: titre, phrases: [phrase]) {} }

    private var titre: String {
        switch captation {
        case .demarrage: "Démarrage…"
        case .enCours: "Enregistrement en cours"
        case .arretee: "Enregistrement arrêté"
        }
    }

    private var phrase: String {
        switch captation {
        case .demarrage: "Rien n'est encore enregistré."
        case .enCours: "Vos notes et l'arrêt sont dans la petite fenêtre. La préparation commencera après la réunion."
        case .arretee:
            "Le son est gardé, mais cette réunion n'a pas pu être mise à jour. S'il manque de la place sur ce Mac, libérez-en : "
                + "l'application réessaie toute seule."
        }
    }
}

struct ReunionAbimee: View {
    let contexte: Contexte
    let id: UUID
    /// Dernier essai qui n'a rien changé.
    @State private var essayeLe: Date?

    var body: some View {
        PageDEtat(
            reunion: contexte.catalogue[id], titre: "Cette réunion ne peut pas être ouverte",
            phrases: ["Un de ses fichiers est abîmé. Les autres réunions ne sont pas touchées."]
        ) {
            RangeeDeBoutons {
                Button("Réessayer") {
                    contexte.catalogue.recharger()
                    essayeLe = contexte.catalogue.illisibles.contains(id) ? .now : nil
                }
                .boutonPrincipal()
                Button("Supprimer…") { contexte.aiguillage.demande = .supprimer(id) }
            }
            RienNAChange(essayeLe)
        }
    }
}

/// Une coupure pendant l'enregistrement. Rien ne repart sans la personne, sauf la préparation avant la date limite du son.
struct EnregistrementRetrouve: View {
    let contexte: Contexte
    let reunion: Reunion
    let enregistrable: Bool

    var microBloque = false

    private var sonPresent: Bool { contexte.catalogue.presences[reunion.id]?.son == true }
    private var sonLisible: Bool { reunion.duree > 0 && sonPresent }
    /// Une réunion tenue autour d'une table ne continue pas dans la réunion à distance d'à côté.
    private var continueADistance: Bool { contexte.seance.visioEnCours && reunion.visio != false }
    private func suitePossible(_ maintenant: Date) -> Bool {
        (continueADistance || reunion.coupeeDepuisPeu(maintenant)) && contexte.seance.etat.libre && (enregistrable || microBloque)
    }
    /// Le rappel est ouvert pour cette réunion : la question ne doit pas avoir deux réponses.
    private var suiteDemandee: Bool { contexte.seance.etat == .rappel(suiteDe: reunion.id) }

    var body: some View {
        // Passé l'heure, le bouton de la suite part sans attendre un clic.
        TimelineView(.periodic(from: .now, by: 60)) { page(suitePossible: suitePossible($0.date)) }
    }

    private func page(suitePossible: Bool) -> some View {
        PageDEtat(
            reunion: reunion, titre: "Un enregistrement interrompu a été retrouvé", phrases: phrases(suitePossible: suitePossible)
        ) {
            RangeeDeBoutons {
                if suiteDemandee {
                    EmptyView()
                } else if sonLisible {
                    // Tant que la réunion continue, chaque minute compte : la suite passe avant la rédaction.
                    if suitePossible {
                        Button(microBloque ? "Autoriser le micro pour reprendre…" : "Enregistrer la suite…") {
                            demanderLaSuite()
                        }.boutonPrincipal()
                        boutonPreparer
                    } else {
                        boutonPreparer.boutonPrincipal()
                    }
                    Button("Supprimer cet enregistrement…") { contexte.aiguillage.demande = .supprimer(reunion.id) }
                } else if sonPresent {
                    Button("Supprimer le son illisible") { contexte.garderLesNotes(reunion.id) }.boutonPrincipal(Couleur.rouge)
                } else {
                    Button("Lire mes notes") { contexte.garderLesNotes(reunion.id) }.boutonPrincipal()
                }
            }
        }
    }

    func demanderLaSuite() {
        guard sonLisible, suitePossible(.now), contexte.catalogue[reunion.id]?.statut == .interrompue,
            !contexte.alertes(.autorise).contains(where: \.empecheEnregistrer) else { return }
        contexte.seance.demander(suiteDe: reunion.id)
    }

    private var boutonPreparer: some View {
        Button(contexte.atelier.redactionPossible ? "Rédiger le compte rendu" : "Écrire la transcription") {
            contexte.preparer(reunion.id)
        }
    }

    private func phrases(suitePossible: Bool) -> [String] {
        guard sonLisible else {
            let constat = sonPresent ? "Le son retrouvé ne peut pas être lu." : "Aucun son n'a été retrouvé."
            return ["\(constat) Vos notes privées sont gardées."]
        }
        if suiteDemandee { return [Horaire.minutesGardees(reunion.duree), "Répondez au rappel affiché pour enregistrer la suite."] }
        return [
            Horaire.minutesGardees(reunion.duree),
            !suitePossible
                ? "La suite de la réunion n'a pas été enregistrée."
                : continueADistance
                    ? "Un appel est en cours. Si c’est la même réunion, enregistrez la suite."
                    : "Si la réunion continue, vous pouvez ajouter la suite à cet enregistrement.",
            "Sans réponse de votre part, la préparation commencera seule le \(Horaire.jourEtMois(reunion.prepareeSansReponse)).",
        ]
    }
}

/// Un refus dont la question n'a pas reçu de réponse, par exemple parce que l'application a été fermée.
struct RefusSansReponse: View {
    let contexte: Contexte
    let reunion: Reunion

    /// Le panneau de la séance pose déjà la question : elle ne doit pas avoir deux réponses.
    private var dejaDemande: Bool { contexte.seance.etat == .refus(reunion.id) }

    var body: some View {
        PageDEtat(reunion: reunion, titre: "Quelqu'un a refusé l'enregistrement", phrases: phrases) {
            if !dejaDemande {
                RangeeDeBoutons {
                    Button("Tout supprimer") { contexte.catalogue.supprimer(reunion.id) }.boutonPrincipal(Couleur.rouge)
                    Button("Garder ce qui précède le refus") { contexte.preparer(reunion.id) }
                }
            }
        }
    }

    private var phrases: [String] {
        [
            "L'enregistrement est arrêté. "
                + (dejaDemande
                    ? "Répondez à la question affichée." : "Voulez-vous aussi supprimer ce qui a été enregistré et vos notes ?"),
            "Sans réponse de votre part, tout sera supprimé après le \(Horaire.moment(reunion.supprimeeSansReponse)).",
        ]
    }
}

struct SuppressionRefusee: View {
    let contexte: Contexte
    let reunion: Reunion

    var body: some View {
        PageDEtat(
            reunion: reunion, titre: "La suppression n'a pas abouti",
            phrases: ["Des fichiers de cette réunion restent sur ce Mac. L'application réessaiera aussi toute seule."]
        ) {
            Button("Réessayer la suppression") { contexte.catalogue.supprimer(reunion.id) }.boutonPrincipal(Couleur.rouge)
        }
    }
}
