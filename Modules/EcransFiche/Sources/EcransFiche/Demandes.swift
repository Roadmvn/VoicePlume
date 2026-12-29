import Apparence
import Noyau
import SwiftUI

extension View {
    /// « Qui parle ? », export et suppression d'une réunion, quel que soit l'écran qui les demande par `Aiguillage.demande`.
    /// À poser une seule fois, sur la fenêtre principale.
    public func demandesDeReunion(_ contexte: Contexte) -> some View { modifier(DemandesDeReunion(contexte: contexte)) }
}

private struct DemandesDeReunion: ViewModifier {
    let contexte: Contexte
    @State private var nommage: Nommage?
    @State private var confirmation: Confirmation?
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .sheet(item: $nommage, onDismiss: { contexte.aiguillage.demande = nil }) { n in
                QuiParle(n) { reussite in
                    message = reussite
                    nommage = nil
                }
            }
            .confirmer($confirmation)
            .message($message)
            // L'enregistrement de cette réunion vient de reprendre depuis un panneau : la question n'a plus d'objet.
            .onChange(of: contexte.seance.etat) {
                if let id = confirmation?.reunion, contexte.enregistre(id) { confirmation = nil }
            }
            .onChange(of: contexte.aiguillage.demande, initial: true) { _, demande in
                switch demande {
                case .nommerLesVoix(let id):
                    let ouvert = Nommage(contexte, reunion: id)
                    nommage = ouvert
                    if ouvert == nil { contexte.aiguillage.demande = nil }
                case .supprimer(let id):
                    contexte.aiguillage.demande = nil
                    confirmation = .supprimer(id, contexte)
                case .exporter(let id):
                    contexte.aiguillage.demande = nil
                    exporter(id)
                case nil: break
                }
            }
    }

    private func exporter(_ id: UUID) {
        guard let lecture = Lecture(contexte, reunion: id) else { return }
        lecture.charger()
        Task { if await Export(lecture).lancer(ChoixExport(lecture.presence)) { message = "Document enregistré" } }
    }
}

/// Une question avant un geste sans retour. Le bouton sans danger est celui de la touche Retour.
package struct Confirmation {
    package let titre: String
    package var phrase: String
    /// `nil` : rien à confirmer, un seul bouton ferme la fenêtre.
    package let bouton: String?
    package var destructif = true
    /// Réunion que l'action supprimerait en entier.
    package var reunion: UUID?
    /// Un second geste, plus large que le premier.
    package var autre: (bouton: String, action: @MainActor () -> Void)?
    package let action: @MainActor () -> Void
}

extension Contexte {
    /// Du son de cette réunion s'écrit, ou va s'écrire.
    fileprivate func enregistre(_ id: UUID) -> Bool {
        switch seance.etat {
        case .demarrage(id), .enregistre(id), .arretPropose(id, _): true
        default: false
        }
    }
}

extension Confirmation {
    @MainActor
    package static func supprimer(_ id: UUID, _ contexte: Contexte) -> Confirmation {
        guard !contexte.enregistre(id) else {
            return Confirmation(
                titre: "Cette réunion est en cours d'enregistrement", phrase: "Arrêtez l'enregistrement avant de la supprimer.",
                bouton: nil, action: {})
        }
        let presence = contexte.catalogue.presences[id]
        let sansTexte = presence.map { !$0.transcription && $0.versions.isEmpty } ?? false
        let notes = (contexte.catalogue.notes[id] ?? "").estVide ? "" : " Vos notes privées seront supprimées aussi."
        let supprimer: @MainActor () -> Void = {
            // La question a pu rester ouverte pendant que l'enregistrement reprenait.
            guard !contexte.enregistre(id) else { return }
            contexte.catalogue.supprimer(id)
            if contexte.catalogue[id] == nil, contexte.aiguillage.reunion == id { contexte.aiguillage.reunion = nil }
        }
        return sansTexte
            ? Confirmation(
                titre: "Supprimer cet enregistrement ?", phrase: "Aucun texte n'existe encore pour cette réunion." + notes,
                bouton: "Supprimer l'enregistrement", reunion: id, action: supprimer)
            : Confirmation(
                titre: "Supprimer cette réunion ?",
                phrase: "Le compte rendu, la transcription et vos notes seront supprimés de ce Mac. "
                    + "Vous ne pourrez pas revenir en arrière.",
                bouton: "Supprimer la réunion", reunion: id, action: supprimer)
    }

    @MainActor
    package static func passage(_ r: Replique, _ lecture: Lecture) -> Confirmation {
        var question = Confirmation(
            titre: "Supprimer ce passage ?", phrase: "Le compte rendu n'est pas modifié : relisez-le.", bouton: "Supprimer le passage"
        ) { lecture.supprimer(r) }
        if lecture.presence.son {
            question.phrase += " Ces paroles restent dans le son, au plus tard jusqu'au \(Horaire.jourEtMois(lecture.reunion.sonAuPlusTard))."
            question.autre = ("Supprimer le passage et le son", {
                lecture.supprimer(r)
                lecture.supprimerLeSon()
            })
        }
        return question
    }

    @MainActor
    package static func version(_ lecture: Lecture) -> Confirmation {
        Confirmation(
            titre: "Supprimer ce compte rendu ?",
            phrase: lecture.presence.versions.count > 1
                ? "La version affichée est supprimée en entier : résumé court et détaillé, décisions et tâches. "
                    + "Les autres versions, la transcription et vos notes restent."
                : "Il est supprimé en entier, avec vos corrections : résumé court et détaillé, décisions et tâches. "
                    + "La transcription et vos notes restent.",
            bouton: "Supprimer le compte rendu"
        ) { lecture.supprimerLaVersion() }
    }

    @MainActor
    package static func transcription(_ lecture: Lecture) -> Confirmation {
        let son = lecture.presence.son ? " Le son est supprimé aussi." : ""
        return Confirmation(
            titre: "Supprimer la transcription ?",
            phrase: (lecture.compteRendu == nil
                ? "Elle ne pourra pas être refaite, et aucun compte rendu ne pourra être rédigé."
                : "Les heures du compte rendu n'ouvriront plus aucun passage, et il ne pourra plus être rédigé à nouveau.") + son,
            bouton: "Supprimer la transcription"
        ) { lecture.supprimerLaTranscription() }
    }

    /// Ne pas jeter le son si le travail relu a changé pendant que la question était à l’écran.
    @MainActor
    package static func relecture(_ lecture: Lecture) -> Confirmation {
        let version = lecture.compteRendu
        let revision = lecture.reunion.revision
        return Confirmation(
            titre: "Terminer la relecture et supprimer le son ?",
            phrase: (lecture.rappelDesVerifications.map { "Il reste \($0). " } ?? "")
                + (lecture.depassee ? "La transcription a changé depuis la rédaction de ce compte rendu. " : "")
                + "Vous ne pourrez plus réécouter la réunion. La transcription et le compte rendu resteront disponibles.",
            bouton: "Marquer comme relu et supprimer le son"
        ) {
            guard let version, let actuelle = lecture.catalogue[lecture.id],
                actuelle.revision == revision, lecture.compteRendu == version,
                lecture.catalogue.compteRendu(lecture.id) == version.propre, !lecture.ecritureRefusee,
                !lecture.contexte.enregistre(lecture.id) else { return }
            lecture.marquerRelu()
        }
    }

    @MainActor
    package static func son(_ lecture: Lecture) -> Confirmation {
        Confirmation(
            titre: "Supprimer le son ?", phrase: "Vous ne pourrez plus réécouter un passage. La transcription reste.",
            bouton: "Supprimer le son"
        ) { lecture.supprimerLeSon() }
    }

    @MainActor
    package static func rediger(_ modele: ModeleCompteRendu, _ lecture: Lecture) -> Confirmation {
        Confirmation(
            titre: "Rédiger à nouveau avec le modèle \(modele.nom) ?",
            phrase: "La version actuelle est gardée. Vous pourrez y revenir.", bouton: "Rédiger à nouveau", destructif: false
        ) { lecture.rediger(modele) }
    }
}

extension View {
    func confirmer(_ confirmation: Binding<Confirmation?>) -> some View {
        alert(
            confirmation.wrappedValue?.titre ?? "",
            isPresented: Binding { confirmation.wrappedValue != nil } set: { if !$0 { confirmation.wrappedValue = nil } },
            presenting: confirmation.wrappedValue
        ) { c in
            Button(c.bouton == nil ? "Fermer" : "Annuler", role: .cancel) {}.keyboardShortcut(.defaultAction)
            if let bouton = c.bouton { Button(bouton, role: c.destructif ? .destructive : nil, action: c.action) }
            if let autre = c.autre { Button(autre.bouton, role: .destructive, action: autre.action) }
        } message: { Text($0.phrase) }
    }

    /// Une réussite, montrée cinq secondes au bas de la fenêtre.
    func message(_ message: Binding<String?>) -> some View {
        overlay(alignment: .bottom) {
            if let texte = message.wrappedValue {
                Text(texte)
                    .font(Police.controle)
                    .foregroundStyle(Couleur.texte)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Couleur.panneau, in: .rect(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Couleur.filet) }
                    .padding(20)
                    .task(id: texte) {
                        AccessibilityNotification.Announcement(texte).post()
                        try? await Task.sleep(for: .seconds(5))
                        if !Task.isCancelled { message.wrappedValue = nil }
                    }
            }
        }
    }
}
