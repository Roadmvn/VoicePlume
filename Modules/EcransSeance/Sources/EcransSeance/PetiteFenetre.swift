import Apparence
import Noyau
import SwiftUI

/// Écran 9. Réduite, puis ouverte avec le titre, le micro et les notes.
struct PetiteFenetre: View {
    let contexte: Contexte
    let seance: SeanceLocale
    let reunion: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            entete
            HStack(spacing: 0) {
                Niveaux(enregistreur: contexte.enregistreur, mac: seance.signaux.macOuvert)
                Button { seance.depliee.toggle() } label: {
                    Label(seance.depliee ? "Réduire" : "Ouvrir", systemImage: seance.depliee ? "chevron.up" : "chevron.down")
                        .font(Police.detail).frame(minHeight: 24).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            if let sources { Precision(sources) }
            if let alerte = seance.alerte {
                Filet()
                Avertissement(alerte.phrase, bouton: bouton(alerte)) { repondre(alerte) }
            }
            if seance.depliee {
                Filet()
                Details(contexte: contexte, seance: seance, reunion: reunion)
            }
        }
        .padding(12)
        .frame(width: Mesures.largeurDuPanneau, alignment: .leading)
    }

    private var entete: some View {
        HStack(spacing: 8) {
            Circle().fill(Couleur.rouge).frame(width: 9, height: 9).accessibilityHidden(true)
            Text("Enregistrement").fontWeight(.semibold)
            Text(Horaire.instant(seance.duree)).monospacedDigit().accessibilityLabel("Durée : \(Horaire.dit(seance.duree))")
            Spacer(minLength: 8)
            if seance.arretEnCours {
                Precision("Arrêt…", police: Police.controle).frame(minHeight: 28)
            } else {
                Button("Arrêter", action: seance.demanderArret).boutonPrincipal(Couleur.rouge)
            }
        }
    }

    /// La personne doit savoir ce qui est enregistré, sans ouvrir la fenêtre. Rien quand une piste est muette, ou que l'alerte le dit.
    private var sources: String? {
        let signaux = seance.signaux
        if signaux.pisteMuette || seance.alerte == .visioSansSon { return nil }
        if signaux.macOuvert && !signaux.macEntendu {
            return seance.visioEnCours
                ? "Aucun son du Mac reçu pour l’instant. Demandez à quelqu’un de parler et vérifiez la barre Son du Mac."
                : "Aucun son du Mac reçu pour l’instant."
        }
        return switch (seance.macEnregistre, signaux.microAbsent) {
        case (false, true): nil
        case (false, false): "Seul le micro est enregistré."
        case (true, true): "Seul le son du Mac est enregistré."
        case (true, false):
            "Le micro et le son du Mac sont enregistrés" + (signaux.autreSon.map { ", dont «\u{A0}\($0)\u{A0}»." } ?? ".")
        }
    }

    /// Le menu des micros est déjà sous les yeux quand la fenêtre est ouverte en grand.
    private func bouton(_ alerte: Alerte) -> String? { alerte == .microMuet && seance.depliee ? nil : alerte.bouton }

    private func repondre(_ alerte: Alerte) {
        switch alerte {
        case .visioMuette, .visioSansSon: seance.relancerLaVisio()
        case .visioAPrevenir, .visioEntendue: seance.prevenir()
        case .ecritureRefusee: contexte.catalogue.reessayer()
        default: seance.depliee = true
        }
    }
}

/// À part, pour ne redessiner que les barres dix fois par seconde.
private struct Niveaux: View {
    let enregistreur: any Enregistreur
    /// Le son du Mac est enregistré aussi.
    let mac: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let n = enregistreur.niveaux
            HStack(spacing: 0) {
                BarreDeNiveau("Micro", niveau: n.moi)
                Spacer(minLength: 8)
                if mac {
                    BarreDeNiveau("Son du Mac", niveau: n.autres)
                    Spacer(minLength: 8)
                }
            }
        }
    }
}

private struct Details: View {
    let contexte: Contexte
    let seance: SeanceLocale
    let reunion: UUID
    @State private var titre = ""

    var body: some View {
        Defilant { fiche }
        VStack(spacing: 8) {
            BoutonConfirme(
                "Copier le message pour les participants", confirmation: "Message copié", large: true, action: contexte.copierLeMessage)
            BoutonConfirme(
                SeanceLocale.texteDArrivee, confirmation: "C'est noté", large: true, action: seance.noterUneArrivee)
            BoutonLarge("Quelqu'un refuse : arrêter", action: seance.refuser)
        }
        .disabled(seance.arretEnCours)
    }

    private var fiche: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Titre")
                    TextField("Titre", text: $titre).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Micro")
                    ChoixDuMicro(
                        enregistreur: contexte.enregistreur, sansChoix: seance.signaux.micro == nil ? "Aucun micro" : nil, micro: micro)
                }
            }
            // Renommée ailleurs pendant ce temps : ce champ suit, au lieu de remettre l'ancien titre en se fermant.
            .onChange(of: contexte.catalogue[reunion]?.titre ?? "", initial: true) { _, actuel in if actuel != propre { titre = actuel } }
            // Chaque écriture va jusqu'au disque : attendre une pause dans la frappe.
            .task(id: titre) { if (try? await Task.sleep(for: .seconds(1))) != nil { renommer() } }
            .onDisappear(perform: renommer)
            if seance.visioEnCours {
                Precision("Vous êtes enregistré même si vous coupez votre micro dans la réunion à distance.")
            }

            Text("Mes notes privées").fontWeight(.semibold).padding(.top, 2).accessibilityAddTraits(.isHeader)
            TextEditor(text: notes)
                .font(Police.controle)
                .scrollContentBackground(.hidden)
                .padding(.vertical, 6)
                .frame(height: 120)
                .background(Couleur.page)
                .overlay(alignment: .topLeading) {
                    if notes.wrappedValue.isEmpty {
                        Precision("Visibles par vous seul, absentes du compte rendu.", police: Police.controle)
                            .padding(.horizontal, 5).padding(.vertical, 6).allowsHitTesting(false)
                    }
                }
                .clipShape(.rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Couleur.filet) }
                .accessibilityLabel("Mes notes privées")
            Precision("Si vous partagez votre écran, les autres peuvent voir ces notes.")
        }
    }

    private var propre: String { titre.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Un titre vide redevient celui d'avant.
    private func renommer() {
        guard let actuel = contexte.catalogue[reunion]?.titre, !propre.isEmpty, propre != actuel else { return }
        contexte.catalogue.modifier(reunion) { $0.titre = propre }
    }

    private var notes: Binding<String> {
        Binding { contexte.catalogue.notes[reunion, default: ""] } set: { contexte.catalogue.noter($0, pour: reunion) }
    }

    private var micro: Binding<Micro?> {
        Binding { seance.signaux.micro } set: { seance.choisir($0) }
    }
}
