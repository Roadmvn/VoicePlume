import Apparence
import Noyau
import SwiftUI

/// Une réunion : résumé, tâches, transcription et notes privées.
public struct FicheReunion: View {
    private let contexte: Contexte
    private let id: UUID

    public init(_ contexte: Contexte, reunion: UUID) {
        self.contexte = contexte
        id = reunion
    }

    public var body: some View {
        if let lecture = Lecture(contexte, reunion: id) { Fiche(lecture).id(id) }
    }
}

package struct Fiche: View {
    @State private var lecture: Lecture
    @State private var confirmation: Confirmation?
    @State private var message: String?
    @Environment(\.undoManager) private var annulation
    private let aiguillage: Aiguillage

    package init(_ lecture: Lecture) {
        _lecture = State(initialValue: lecture)
        aiguillage = lecture.contexte.aiguillage
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                BarreDeFiche(lecture: lecture, confirmation: $confirmation, message: $message)
                EnTete(lecture: lecture)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 0)
            Filet()
            if lecture.chargee {
                switch aiguillage.onglet {
                case .resume: page { OngletResume(lecture: lecture, confirmation: $confirmation) }
                case .taches: page { OngletTaches(lecture: lecture, confirmation: $confirmation) }
                case .transcription: OngletTranscription(lecture: lecture, confirmation: $confirmation)
                case .notes: OngletNotes(lecture: lecture)
                }
            }
            Spacer(minLength: 0)
        }
        // Sans minimum explicite, un texte sur plusieurs lignes imposerait sa hauteur à toute la fenêtre.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .background(Couleur.page)
        .confirmer($confirmation)
        .message($message)
        .task(id: lecture.cle) { lecture.charger() }
        .onChange(of: aiguillage.onglet) { lecture.ongletChange() }
        .onDisappear { lecture.fermer(annulation) }
    }

    private func page(@ViewBuilder _ contenu: () -> some View) -> some View {
        let lignes = contenu()
        return ScrollViewReader { defileur in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { lignes }
                    .frame(maxWidth: Mesures.margeDesHeures + Mesures.largeurDeLecture, alignment: .leading)
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .task(id: lecture.cibleDeLecture) {
                guard let ligne = lecture.cibleDeLecture, !Task.isCancelled else { return }
                defileur.scrollTo(ligne, anchor: .center)
                lecture.cibleDeLecture = nil
            }
        }
    }
}

private struct BarreDeFiche: View {
    let lecture: Lecture
    @Binding var confirmation: Confirmation?
    @Binding var message: String?
    @State private var copie = false

    private var onglet: Onglet { lecture.contexte.aiguillage.onglet }

    var body: some View {
        // Dans la plus petite fenêtre, les noms entiers seraient coupés.
        ViewThatFits(in: .horizontal) {
            if retourAbsent && aContenu { barre(courte: false, avecPortee: true) }
            barre(courte: false)
            barre(courte: true)
        }
        .task(id: copie) {
            guard copie else { return }
            try? await Task.sleep(for: .seconds(3))
            copie = false
        }
        .onChange(of: onglet) { copie = false }
    }

    private func barre(courte: Bool, avecPortee: Bool = false) -> some View {
        HStack(spacing: 8) {
            if onglet == .transcription, let retour = lecture.retour {
                let nom = retour == .taches ? "Revenir aux tâches" : "Revenir au résumé"
                Button(courte ? "Revenir" : nom, systemImage: "chevron.left") { lecture.revenir() }.accessibilityLabel(nom)
            }
            if avecPortee {
                Label(libelleCopie, systemImage: onglet == .notes ? "lock" : "doc.text")
                    .foregroundStyle(Couleur.secondaire).font(Police.detail).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 0)
            if aContenu {
                if onglet != .notes { correction }
                boutonCopier(court: courte)
                if onglet != .notes {
                    Button(onglet == .taches && !courte ? "Exporter les tâches…" : "Exporter…", action: exporter)
                        .accessibilityLabel(onglet == .taches ? "Exporter les tâches…" : "Exporter…")
                        .help("Document Word proposé pour \(libelleCopie.lowercased()). Les notes privées sont exclues.")
                }
            }
            MenuDeChoix("Supprimer") {
                if lecture.compteRendu != nil {
                    Button("Ce compte rendu…") { confirmation = .version(lecture) }
                }
                if lecture.transcription != nil {
                    Button("La transcription…") { confirmation = .transcription(lecture) }
                }
                Button("Toute la réunion…") { confirmation = .supprimer(lecture.id, lecture.contexte) }
            }
            .fixedSize()
        }
        .frame(minHeight: 28)
    }

    private var retourAbsent: Bool { onglet != .transcription || lecture.retour == nil }

    private var libelleCopie: String {
        switch onglet {
        case .resume: lecture.compteRendu?.propre.taches.isEmpty == false ? "Compte rendu avec tâches" : "Compte rendu"
        case .taches: lecture.participants.isEmpty ? "Tâches" : "Tâches et participants"
        case .transcription: "Transcription"
        case .notes: "Notes privées"
        }
    }

    private var aContenu: Bool {
        switch onglet {
        case .resume, .taches: lecture.compteRendu != nil
        case .transcription: !(lecture.transcription?.visibles.isEmpty ?? true)
        case .notes: !(lecture.catalogue.notes[lecture.id] ?? "").estVide
        }
    }

    @ViewBuilder private var correction: some View {
        if lecture.enCorrection {
            Button("Terminer la correction") { lecture.terminerLaCorrection() }.boutonPrincipal()
        } else if !lecture.ecritureRefusee {
            Button("Corriger") { lecture.commencerLaCorrection() }
        }
    }

    /// Les deux textes tiennent la même place : la barre ne bouge pas quand la copie est faite.
    private func boutonCopier(court: Bool) -> some View {
        let (avant, apres) =
            switch onglet {
            case .resume: ("Copier le compte rendu", "Compte rendu copié")
            case .taches: ("Copier les tâches", "Tâches copiées")
            case .transcription: ("Copier la transcription", "Transcription copiée")
            case .notes: ("Copier mes notes", "Notes copiées")
            }
        return Button {
            lecture.copier()
            copie = true
            AccessibilityNotification.Announcement(apres).post()
        } label: {
            ZStack {
                Text(court ? "Copier" : avant).opacity(copie ? 0 : 1)
                Text(court ? "Copié" : apres).opacity(copie ? 1 : 0)
            }
        }
        .accessibilityLabel(copie ? apres : avant)
        .help(aideCopie)
    }

    private var aideCopie: String {
        switch onglet {
        case .resume: "\(libelleCopie), sans la transcription ni les notes privées."
        case .taches: "Les tâches avec le titre, la date, la durée et les participants connus."
        case .transcription: "La transcription avec l’en-tête de la réunion."
        case .notes: "Les notes privées avec l’en-tête de la réunion et les participants connus."
        }
    }

    private func exporter() {
        guard let choix = ChoixExport.depuis(onglet, dans: lecture) else {
            message = "Cette partie n’est plus disponible."
            return
        }
        Task { if await Export(lecture).lancer(choix) { message = "Document enregistré" } }
    }
}

private struct EnTete: View {
    let lecture: Lecture
    @State private var titre = ""
    @FocusState private var titreChoisi: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if lecture.enCorrection {
                Champ(nom: "Titre de la réunion", texte: $titre).font(Police.titreReunion)
                    .frame(maxWidth: Mesures.margeDesHeures + Mesures.largeurDeLecture)
                    .focused($titreChoisi)
                    // La liste peut renommer la réunion pendant ce temps.
                    .onChange(of: lecture.reunion.titre, initial: true) { titre = lecture.reunion.titre }
                    .onSubmit(renommer)
                    .onChange(of: titreChoisi) { if !titreChoisi { renommer() } }
                    .onDisappear { lecture.renommer(titre) }
            } else {
                Text(lecture.reunion.titre)
                    .font(lecture.reunion.titre.count > 58 ? Police.titrePartie : Police.titreReunion)
                    .lineLimit(2).help(lecture.reunion.titre).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            }
            Text(details).font(Police.controle).foregroundStyle(Couleur.secondaire).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            OngletsDeReunion(lecture.contexte.aiguillage, nombreDeTaches: lecture.compteRendu?.taches.count)
                .padding(.top, 4)
        }
    }

    private var details: String {
        let personnes = lecture.participants
        return Phrases.enTete(lecture.reunion) + (personnes.isEmpty ? "" : ". \(personnes.joined(separator: ", ")).")
    }

    private func renommer() { titre = lecture.renommer(titre) }
}
