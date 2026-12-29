import Apparence
import Noyau
import SwiftUI

/// Colonne de gauche : recherche, réunions, et le bouton d'enregistrement toujours au même endroit.
struct Liste: View {
    let contexte: Contexte
    let enregistrable: Bool
    @Binding var renommee: UUID?
    let choisir: (UUID) -> Void
    @State private var maintenant = Date.now
    @FocusState private var champActif: Bool
    @FocusState private var listeActive: Bool
    @Environment(\.colorSchemeContrast) private var contraste

    private var catalogue: Catalogue { contexte.catalogue }
    private var vide: Bool { contexte.aucuneReunion }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                MarqueVocale(28)
                Text(Emplacements.nomAffiche).font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 15).padding(.top, 16).padding(.bottom, 14)
            if boutonVisible {
                BoutonDEnregistrement(contexte: contexte)
                    .padding(.horizontal, 12).padding(.bottom, 12)
            }
            if vide {
                Spacer()
            } else {
                champ.padding(.horizontal, 12).padding(.bottom, 4)
                liste
            }
            if contexte.usage == .essai {
                Filet()
                Avertissement(TextesConformite.miseAuPoint).padding(12)
            } else if contexte.usage == .personnel {
                Filet()
                Label(TextesConformite.personnel, systemImage: "lock")
                    .font(Police.detail).foregroundStyle(Couleur.secondaire)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Couleur.panneau)
        .background {
            Button("Chercher") { champActif = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
        }
    }

    // MARK: Recherche

    private var champ: some View {
        @Bindable var aiguillage = contexte.aiguillage
        let invite = contexte.questionsProposees ? "Chercher ou poser une question" : "Chercher un mot"
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Couleur.secondaire).accessibilityHidden(true)
            TextField(invite, text: $aiguillage.recherche, prompt: Text(verbatim: ""))
                .consigne(invite, visible: aiguillage.recherche.isEmpty)
                .accessibilityLabel(invite)
                .textFieldStyle(.plain)
                .focused($champActif)
                .onExitCommand { aiguillage.recherche = "" }
            if !aiguillage.recherche.isEmpty {
                Button("Effacer la recherche", systemImage: "xmark.circle.fill") { aiguillage.recherche = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Couleur.secondaire)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Couleur.page, in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(champActif ? Couleur.action : contraste == .increased ? Couleur.secondaire : Couleur.filet)
        }
    }

    // MARK: Réunions

    private var liste: some View {
        ScrollViewReader { defilement in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !contexte.sansFiche.isEmpty {
                        titre("À vérifier")
                        ForEach(contexte.sansFiche, id: \.self) { id in
                            ligne(id) { Ligne(titre: "Réunion abîmée", detail: nil, etat: .illisible) }
                        }
                    }
                    ForEach(GroupeDeReunions.former(catalogue.reunions, maintenant: maintenant)) { groupe in
                        titre(groupe.titre)
                        ForEach(groupe.reunions) { r in
                            if renommee == r.id {
                                VStack(alignment: .leading, spacing: 5) {
                                    ChampDeTitre(titre: r.titre) { nouveau in
                                        contexte.renommer(r.id, nouveau)
                                        renommee = nil
                                    }
                                    Ligne(titre: nil, detail: detail(r), etat: contexte.etatDeLigne(r)).padding(.horizontal, 10)
                                }
                                .padding(.vertical, 6)
                            } else {
                                ligne(r.id) { Ligne(titre: r.titre, detail: detail(r), etat: contexte.etatDeLigne(r)) }
                                    .contextMenu { menu(r) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .focusable()
            .focused($listeActive)
            .focusEffectDisabled()
            .onMoveCommand { sens in
                guard sens == .up || sens == .down else { return }
                guard let id = contexte.voisine(sens == .down ? 1 : -1) else { return }
                choisir(id)
                defilement.scrollTo(id)
            }
        }
        // La fenêtre reste ouverte des jours : sans cela, « Aujourd'hui » garderait les réunions de la veille.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            maintenant = .now
        }
    }

    private func titre(_ texte: String) -> some View {
        Text(texte)
            .font(Police.detail.weight(.semibold))
            .foregroundStyle(Couleur.secondaire)
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func ligne(_ id: UUID, @ViewBuilder _ contenu: () -> Ligne) -> some View {
        let choisie = contexte.aiguillage.reunion == id
        return Button { choisir(id) } label: { contenu() }
            .buttonStyle(StyleDeLigne(choisie: choisie, auClavier: choisie && listeActive))
            .accessibilityAddTraits(choisie ? .isSelected : [])
            .id(id)
    }

    private func detail(_ r: Reunion) -> String {
        let recente = ["Aujourd'hui", "Hier"].contains(Dates.groupe(r.debut, maintenant: maintenant))
        let quand = recente ? Horaire.heure(r.debut) : Horaire.jourEtMois(r.debut)
        return r.duree == 0 ? quand : "\(quand), \(Dates.duree(r.duree))"
    }

    @ViewBuilder private func menu(_ r: Reunion) -> some View {
        Button("Renommer") { renommee = r.id }
        if let p = catalogue.presences[r.id], p.transcription || !p.versions.isEmpty {
            Button("Exporter…") { contexte.aiguillage.demande = .exporter(r.id) }
        }
        if r.statut != .enregistrement {
            Button("Supprimer…") { contexte.aiguillage.demande = .supprimer(r.id) }
        }
    }

    private var boutonVisible: Bool { contexte.seance.etat.libre ? !vide && enregistrable : true }
}

/// Une réunion : titre, moment, état.
private struct Ligne: View {
    /// `nil` : un champ de saisie le remplace.
    let titre: String?
    let detail: String?
    let etat: EtatDeLigne?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let titre { Text(titre).font(Police.controle.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading) }
            if let detail { Text(detail).font(Police.detail.monospacedDigit()).foregroundStyle(Couleur.secondaire) }
            if let etat {
                HStack(spacing: 4) {
                    if let signe = signe(etat) { Image(systemName: signe).imageScale(.small).accessibilityHidden(true) }
                    Text(etat.texte)
                }
                .font(Police.detail)
                .foregroundStyle(etat.couleur)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func signe(_ etat: EtatDeLigne) -> String? {
        switch etat {
        case .enregistrement: "record.circle.fill"
        case .interrompue, .ficheEnAttente, .refus, .suppression, .illisible, .preparationArretee: "exclamationmark.triangle"
        case .voixANommer, .nomsAVerifier: "person.2"
        case .brouillon: "pencil.line"
        case .preparation: "waveform"
        case .attente: "clock"
        default: nil
        }
    }

}

extension EtatDeLigne {
    var couleur: Color {
        switch self {
        case .enregistrement: Couleur.rouge
        case .interrompue, .ficheEnAttente, .refus, .suppression, .illisible, .preparationArretee, .brouillon, .attente(.memoire): Couleur.ambre
        case .voixANommer, .nomsAVerifier: Couleur.action
        default: Couleur.secondaire
        }
    }
}

private struct StyleDeLigne: ButtonStyle {
    let choisie: Bool
    let auClavier: Bool

    func makeBody(configuration: Configuration) -> some View {
        Fond(choisie: choisie, auClavier: auClavier) { configuration.label }
    }

    private struct Fond<Contenu: View>: View {
        let choisie: Bool
        let auClavier: Bool
        @ViewBuilder let contenu: Contenu
        @Environment(\.colorSchemeContrast) private var contraste

        var body: some View {
            contenu
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Couleur.action.opacity(choisie ? 0.12 : 0), in: .rect(cornerRadius: 6))
                .overlay(alignment: .leading) {
                    if choisie {
                        Capsule().fill(Couleur.action).frame(width: 3).padding(.vertical, 7).accessibilityHidden(true)
                    }
                }
                .overlay {
                    if auClavier || choisie && contraste == .increased {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Couleur.action, lineWidth: 1.5)
                    }
                }
                .contentShape(.rect)
        }
    }
}

/// Entrée ou un clic ailleurs valide. Échap vide le champ : un titre vide ne remplace rien.
private struct ChampDeTitre: View {
    /// Écrit dans le champ vide. VoiceOver le lit aussi quand le champ est rempli.
    private static let nom = "Titre de la réunion"
    @State var titre: String
    let finir: (String) -> Void
    @FocusState private var actif: Bool

    var body: some View {
        TextField(Self.nom, text: $titre)
            .accessibilityLabel(Self.nom)
            .textFieldStyle(.roundedBorder)
            .focused($actif)
            .padding(.horizontal, 4)
            .onAppear { actif = true }
            .onSubmit { finir(titre) }
            .onExitCommand {
                titre = ""
                finir(titre)
            }
            .onChange(of: actif) { if !actif { finir(titre) } }
    }
}

/// Suit la séance : enregistrer, attendre une réponse ailleurs, ou arrêter.
private struct BoutonDEnregistrement: View {
    let contexte: Contexte

    private var titre: String {
        if case .retrouvee = contexte.droite { return "Nouvelle réunion…" }
        return "Enregistrer une réunion…"
    }

    var body: some View {
        switch contexte.seance.etat {
        case .repos, .proposee:
            Button { contexte.seance.demander(suiteDe: nil) } label: {
                Label(titre, systemImage: "record.circle")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .boutonPrincipal()
        case .rappel: phrase("Répondez au rappel affiché pour enregistrer.")
        case .demarrage: phrase("Démarrage…")
        case .enregistre:
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let duree = Horaire.instant(contexte.enregistreur.niveaux.duree)
                bouton("Arrêter l'enregistrement", "stop.fill", duree: duree) { contexte.seance.demanderArret() }
            }
        case .arretPropose: phrase("L'enregistrement continue. Répondez à la question affichée.")
        case .refus: phrase("L'enregistrement est arrêté. Répondez à la question affichée.")
        }
    }

    private func phrase(_ texte: String) -> some View {
        Text(texte).foregroundStyle(Couleur.secondaire).fixedSize(horizontal: false, vertical: true)
    }

    /// Neutre : la couleur est réservée à l'action principale de la partie droite.
    private func bouton(_ titre: String, _ image: String, duree: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: image).foregroundStyle(Couleur.rouge).accessibilityHidden(true)
                Text(titre)
                if let duree { Text(duree).monospacedDigit() }
            }
            .foregroundStyle(duree == nil ? Couleur.texte : Couleur.rouge)
            .frame(maxWidth: .infinity)
        }
    }
}

extension Contexte {
    /// Sans effet sur la réunion déjà ouverte : elle garde son onglet.
    func choisir(_ id: UUID) {
        if aiguillage.reunion != id { aiguillage.montrer(id) }
    }

    /// Flèches haut et bas, dans l'ordre affiché. `nil` au bout de la liste.
    func voisine(_ pas: Int) -> UUID? {
        let ids = sansFiche + catalogue.reunions.map(\.id)
        let rang = aiguillage.reunion.flatMap(ids.firstIndex(of:)).map { $0 + pas } ?? (pas > 0 ? 0 : ids.count - 1)
        return ids.indices.contains(rang) ? ids[rang] : nil
    }
}
