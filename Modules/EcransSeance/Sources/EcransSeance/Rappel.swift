import Apparence
import Noyau
import SwiftUI

/// Panneau centré : le rappel, ou la page d'une autorisation à sa place.
package struct PanneauDuRappel: View {
    private let contexte: Contexte
    private let seance: SeanceLocale
    @State private var accueil: Accueil
    /// Le micro s'il manque, le son du Mac si la personne le demande.
    @State private var autorisation: Accueil.Page?

    /// `autorisation` : donnée seulement pour dessiner cette page.
    package init(contexte: Contexte, seance: SeanceLocale, autorisation: Accueil.Page? = nil) {
        self.contexte = contexte
        self.seance = seance
        _accueil = State(initialValue: Accueil(contexte))
        _autorisation = State(initialValue: autorisation ?? (Accueil.microAAutoriser(contexte) ? .micro : nil))
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch autorisation {
            case .micro:
                PageMicro(contexte: contexte, accueil: accueil)
                pied("Annuler", seance.renoncer)
            case .visio:
                PageSonDuMac(contexte: contexte, accueil: accueil, enReunion: true)
                    // La personne vient de cliquer sur « Autoriser le son du Mac » : ne pas le lui redemander.
                    .onAppear { if accueil.essai == .aFaire { Task { await accueil.essayerLaVisio() } } }
                pied("Retour") { autorisation = nil }
            default:
                Rappel(contexte: contexte, seance: seance) { autorisation = .visio }
            }
        }
        .padding(20)
        .frame(width: 460, alignment: .leading)
    }

    private func pied(_ sortie: String, _ sortir: @escaping () -> Void) -> some View {
        HStack {
            Button(sortie, action: sortir).keyboardShortcut(.cancelAction)
            Spacer()
            if let autorisation, accueil.finie(autorisation) {
                Button("Continuer") {
                    if autorisation == .visio { seance.inclureSonDuMac = true }
                    self.autorisation = nil
                }.boutonPrincipal()
            }
        }
    }
}

/// Écran 8. Aucun réglage ne le supprime, et la touche Retour ne le valide pas.
struct Rappel: View {
    let contexte: Contexte
    let seance: SeanceLocale
    let autoriserLeSonDuMac: () -> Void
    @State private var microPresent: Bool

    init(contexte: Contexte, seance: SeanceLocale, autoriserLeSonDuMac: @escaping () -> Void) {
        self.contexte = contexte
        self.seance = seance
        self.autoriserLeSonDuMac = autoriserLeSonDuMac
        _microPresent = State(initialValue: contexte.autorisations.micro() != .absent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Defilant(guider: true) { aLire }
            if possible, case .rappel = seance.etat { sources }
            ForEach(avertissements, id: \.self) { Avertissement($0) }
            pied
        }
        // Un micro branché pendant que le rappel est ouvert suffit : rien à fermer, rien à cliquer.
        .task {
            while (try? await Task.sleep(for: .seconds(1))) != nil { microPresent = contexte.autorisations.micro() != .absent }
        }
    }

    private var aLire: some View {
        VStack(alignment: .leading, spacing: 14) {
            if contexte.usage == .essai { Avertissement(TextesConformite.miseAuPoint) }
            Explication(
                "Avez-vous prévenu tout le monde ?", "Chaque participant doit savoir que la réunion est enregistrée et pouvoir refuser.")
            message
            if contexte.usage == .personnel {
                Precision(TextesConformite.conservationLocale, police: Police.controle)
            } else {
                Precision(TextesConformite.nEnregistrezPas, police: Police.controle)
            }
            Filet()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Micro", systemImage: "mic").fontWeight(.medium)
                    Spacer(minLength: 8)
                    ChoixDuMicro(contexte)
                }
                Filet()
                HStack {
                    Label("Nombre de participants", systemImage: "person.2").fontWeight(.medium)
                    Spacer(minLength: 8)
                    TextField("Ex. 4", text: Binding(get: { seance.nombreSaisi }, set: { seance.nombreSaisi = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 76)
                        .accessibilityLabel("Nombre de participants, vous compris, facultatif")
                        .help("Ce nombre sert à vérifier les voix après la réunion. Laissez vide en cas de doute.")
                }
                Precision("Facultatif. Comptez-vous aussi. Vous pourrez nommer les voix après la réunion.")
            }
            .padding(12)
            .background(Couleur.page, in: .rect(cornerRadius: 12))
            conseil
            if let suite { Precision(suite, police: Police.controle) }
        }
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { seance.depliee.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: seance.depliee ? "chevron.down" : "chevron.right")
                        .font(Police.detail).frame(width: 12, alignment: .leading).accessibilityHidden(true)
                    Text("Message à lire ou à envoyer")
                }
                .frame(minHeight: 24).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(seance.depliee ? "ouvert" : "fermé")
            if seance.depliee {
                VStack(alignment: .leading, spacing: 10) {
                    Text(TextesConformite.messageAuxParticipants(contexte.conformite))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    BoutonConfirme("Copier ce message", confirmation: "Message copié", action: contexte.copierLeMessage)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Couleur.filet) }
            }
        }
    }

    @ViewBuilder private var conseil: some View {
        if !seance.visioEnCours {
            Precision("Autour d'une table, posez le Mac au milieu et laissez-le ouvert.")
        } else if seance.sonDuMacPrevu {
            Precision("Un casque limite les répétitions dans le texte.")
        }
    }

    /// La source effective et le risque restent visibles quand le message aux participants défile.
    private var sources: some View {
        @Bindable var seance = seance
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: seance.sonDuMacPrevu ? "waveform" : "mic").foregroundStyle(Couleur.action)
                    .accessibilityHidden(true)
                Text(seance.sonDuMacPrevu ? "Micro et son du Mac" : "Micro seul").fontWeight(.semibold)
                Spacer(minLength: 4)
                if contexte.catalogue.sonDuMacRecu {
                    Toggle("Inclure le son du Mac", isOn: $seance.inclureSonDuMac)
                        .toggleStyle(CaseACocher())
                } else {
                    let bouton = Button("Autoriser le son du Mac", action: autoriserLeSonDuMac)
                    if seance.visioEnCours { bouton.boutonPrincipal() } else { bouton }
                }
            }
            if seance.visioEnCours && !seance.sonDuMacPrevu {
                Avertissement("Les voix à distance risquent de manquer. Activez le son du Mac pour les enregistrer.")
            } else {
                Precision(seance.sonDuMacPrevu
                    ? "Tous les sons du Mac seront inclus, même les notifications."
                    : "Pour un appel, activez aussi le son du Mac.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var pied: some View {
        if case .demarrage = seance.etat {
            HStack(spacing: 8) {
                Spacer()
                ProgressView().controlSize(.small)
                Text("Démarrage…")
            }
            .frame(minHeight: 28)
        } else {
            if possible {
                if contexte.usage == .personnel {
                    @Bindable var seance = seance
                    Toggle("Réunion personnelle. Tout le monde a donné son accord.", isOn: $seance.accordPersonnel)
                        .toggleStyle(CaseACocher())
                        .accessibilityHint("Cochez cette case après avoir obtenu l’accord de chaque personne pour pouvoir enregistrer.")
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Precision("En enregistrant, vous confirmez que tout le monde est prévenu et que cette réunion peut être enregistrée.")
                }
            }
            HStack {
                Button("Annuler", action: seance.renoncer).keyboardShortcut(.cancelAction)
                Spacer()
                if possible {
                    if seance.visioEnCours && !seance.sonDuMacPrevu {
                        Button("Enregistrer le micro seul") { Task { await seance.confirmer() } }
                            .disabled(!seance.accordSuffisant)
                    } else if contexte.usage == .personnel {
                        Button("Démarrer l’enregistrement") { Task { await seance.confirmer() } }
                            .boutonPrincipal().disabled(!seance.accordSuffisant)
                    } else {
                        Button("Tout le monde est prévenu, enregistrer") { Task { await seance.confirmer() } }.boutonPrincipal()
                    }
                } else if empechement == nil, seance.place.insuffisante {
                    Button("Réessayer", action: seance.mesurerLaPlace).boutonPrincipal()
                }
            }
        }
    }

    // MARK: Ce qui empêche, ce qui prévient

    private var empechement: String? { contexte.catalogue.empechement }
    private var possible: Bool { empechement == nil && microPresent && !seance.place.insuffisante && !seance.nombreInvalide }

    private var avertissements: [String] {
        if let empechement { return [empechement] }
        return [
            seance.demarrageRate ? "L'enregistrement n'a pas démarré. Rien n'a été enregistré. Vous pouvez réessayer." : nil,
            seance.nombreInvalide ? "Indiquez un nombre entier positif ou laissez le champ vide." : nil,
            microPresent ? nil : "Aucun micro trouvé. Branchez un micro.",
            seance.place.phrase,
            contexte.atelier.memoire == .normale ? nil : Alerte.memoire.phrase,
        ].compactMap { $0 }
    }

    private var suite: String? {
        guard case .rappel(let id?) = seance.etat, let r = contexte.catalogue[id] else { return nil }
        return "La suite s'ajoutera à «\u{A0}\(r.titre)\u{A0}»."
    }
}
