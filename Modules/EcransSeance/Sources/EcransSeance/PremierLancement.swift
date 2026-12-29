import Apparence
import Noyau
import SwiftUI

/// Écrans 1 à 5, dans une fenêtre de taille fixe.
public struct PremierLancement: View {
    private let contexte: Contexte
    private let terminer: () -> Void
    private let machine: Machine
    private let notice: String?
    @State private var accueil: Accueil
    @State private var noticeOuverte = false
    /// Dernière vérification de l'installation qui n'a rien changé.
    @State private var verifieeLe: Date?

    public init(_ contexte: Contexte, terminer: @escaping () -> Void) {
        let fichier = Bundle.main.url(forResource: "Notice", withExtension: "txt")
        self.init(
            contexte, accueil: Accueil(contexte), machine: .actuelle,
            notice: fichier.flatMap { try? String(contentsOf: $0, encoding: .utf8) }, terminer: terminer)
    }

    package init(_ contexte: Contexte, accueil: Accueil, machine: Machine, notice: String?, terminer: @escaping () -> Void) {
        self.contexte = contexte
        self.terminer = terminer
        self.machine = machine
        self.notice = notice
        _accueil = State(initialValue: accueil)
    }

    /// À lire au lancement : vrai tant que la mise en place n'est pas finie, ou si l'accès au micro a été perdu.
    public static func estAFaire(_ contexte: Contexte) -> Bool {
        !contexte.catalogue.premierLancementFini || Accueil.microAAutoriser(contexte)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let panne {
                Explication(panne.titre, "\(panne.cause) Prévenez la personne qui a installé l'application.")
                RienNAChange(verifieeLe).padding(.top, 16)
            } else {
                progression.padding(.bottom, 22)
                VStack(alignment: .leading, spacing: 16) { page }
            }
            Spacer(minLength: 16)
            HStack(spacing: 12) {
                if panne == nil, accueil.page != .bienvenue { Button("Retour", action: accueil.reculer) }
                Spacer()
                principal
            }
        }
        .padding(24)
        .frame(width: 560, height: 500, alignment: .topLeading)
        .background(Couleur.page)
        .racineDeFenetre()
        .sheet(isPresented: $noticeOuverte) { FeuilleDeNotice(texte: notice ?? "") }
    }

    private var progression: some View {
        VStack(spacing: 12) {
            HStack(spacing: 9) {
                MarqueVocale(24)
                Text(Emplacements.nomAffiche).font(Police.titreCarte)
                Spacer()
                Text("Étape \(accueil.page.rawValue) sur \(Accueil.Page.allCases.count)")
                    .font(Police.controle.monospacedDigit()).foregroundStyle(Couleur.secondaire)
            }
            HStack(spacing: 5) {
                ForEach(Accueil.Page.allCases, id: \.rawValue) { etape in
                    Capsule().fill(etape.rawValue <= accueil.page.rawValue ? Couleur.action : Couleur.filet)
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var page: some View {
        switch accueil.page {
        case .bienvenue:
            Text("De la réunion au compte rendu").font(Police.titreReunion).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 18) {
                Repere("mic", "Enregistrez", "Choisissez le micro, puis le son du Mac pour les appels.")
                Repere("person.2", "Identifiez les voix", "Vous pourrez ajouter les noms après la réunion.")
                Repere("doc.text", "Relisez le résultat", "Vérifiez le résumé et les tâches avant de les partager.")
            }
            .padding(.vertical, 4)
            Label(TextesConformite.promesse, systemImage: "lock")
                .font(Police.controle).foregroundStyle(Couleur.action)
            Precision(TextesConformite.limite)
            if contexte.usage == .essai { Avertissement(TextesConformite.miseAuPoint) }
            if contexte.usage == .personnel { Precision(TextesConformite.personnel) }
        case .regles:
            TitreDEtat("Trois règles avant d'enregistrer")
            if contexte.usage == .personnel {
                Regle("Réunions personnelles uniquement", "Demandez l’accord de chaque personne. En cas de refus, n’enregistrez pas.")
                Regle("Choisissez ce que vous gardez", TextesConformite.conservationLocale + " " + TextesConformite.sansOuverture)
            } else {
                Regle("Prévenez tout le monde", "Chaque participant doit savoir qu'il est enregistré et pouvoir refuser.")
                Regle("N'enregistrez pas ces réunions", TextesConformite.reunionsExclues.joined(separator: "\n"))
            }
            Regle("Relisez toujours", "Le compte rendu peut contenir des erreurs.")
            if notice != nil { Button("Lire la notice") { noticeOuverte = true } }
        case .micro: PageMicro(contexte: contexte, accueil: accueil)
        case .visio: PageSonDuMac(contexte: contexte, accueil: accueil)
        case .pret: pret
        }
    }

    @ViewBuilder private var pret: some View {
        switch contexte.atelier.mac {
        case .aPreparer, .enPreparation:
            Explication("Préparation de ce Mac…", "Cela n'arrive qu'à l'installation ou après une mise à jour.")
            ProgressView().controlSize(.small)
        case .arrete(let code):
            Explication(
                "La préparation de ce Mac n'a pas abouti",
                code == .disquePlein
                    ? "Le disque est plein. Libérez de la place, puis réessayez." : "Fermez les applications inutiles, puis réessayez.")
        case .pret:
            Explication(
                "Tout est prêt",
                "Au début d'une réunion, cliquez sur Enregistrer une réunion, dans la fenêtre ou en haut de l'écran, dans la barre "
                    + "de menus. L'application n'enregistre jamais seule.")
            if machine.juste {
                Precision(
                    "Ce Mac a \(machine.memoireGo) Go de mémoire. Fermez les applications inutiles pendant la préparation "
                        + "d'un compte rendu.",
                    police: Police.lecture)
            }
            Toggle("Ouvrir \(Emplacements.nomAffiche) quand j'ouvre ma session", isOn: $accueil.ouvrirALaSession)
                .toggleStyle(CaseACocher())
            if !accueil.ouvrirALaSession { Precision(TextesConformite.sansOuverture) }
            if accueil.ouvertureRefusee {
                Avertissement("Votre Mac a refusé ce changement. Vous pourrez le refaire plus tard dans les réglages.")
            }
        }
    }

    /// Un seul bouton en couleur : celui du bas quand la page est finie, sinon celui de la page.
    @ViewBuilder private var principal: some View {
        if panne != nil {
            Button("Vérifier à nouveau") {
                contexte.atelier.demarrer()
                verifieeLe = panne == nil ? nil : .now
            }
            .boutonPrincipal()
        } else if accueil.finie(accueil.page) {
            switch accueil.page {
            case .bienvenue: Button("Commencer", action: accueil.avancer).boutonPrincipal()
            case .regles: Button("J'ai compris", action: accueil.avancer).boutonPrincipal()
            case .micro, .visio: Button("Continuer", action: accueil.avancer).boutonPrincipal()
            case .pret: Button("Ouvrir mes réunions") { if accueil.terminer() { terminer() } }.boutonPrincipal()
            }
        } else if accueil.page == .visio, accueil.essai != .enCours {
            Button("Plus tard", action: accueil.avancer)
        } else if accueil.page == .pret, case .arrete = contexte.atelier.mac {
            Button("Réessayer", action: contexte.atelier.demarrer).boutonPrincipal()
        }
    }

    private var panne: (titre: String, cause: String)? { contexte.catalogue.panneDInstallation }
}

/// Même case que dans les réglages. Celle de macOS grise dans une fenêtre inactive et prend la couleur choisie dans le Mac.
struct CaseACocher: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                Coche(cochee: configuration.isOn)
                configuration.label
            }
            .frame(minHeight: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox) }
    }

    private struct Coche: View {
        let cochee: Bool
        @Environment(\.colorSchemeContrast) private var contraste

        var body: some View {
            let forme = RoundedRectangle(cornerRadius: 4)
            forme.fill(cochee ? Couleur.action : Couleur.page)
                .overlay {
                    if cochee {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Couleur.surBouton)
                    } else {
                        // Sans texte dedans, le bord fin des boutons ne se verrait pas assez.
                        forme.strokeBorder(Couleur.secondaire.opacity(contraste == .increased ? 1 : 0.6))
                    }
                }
                .frame(width: 16, height: 16)
        }
    }
}

/// Même habillage que les longs textes des réglages, où la notice se relit.
package struct FeuilleDeNotice: View {
    let texte: String
    @Environment(\.dismiss) private var fermer

    package init(texte: String) { self.texte = texte }

    package var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitreDEtat("Notice").padding(20)
            Filet()
            ScrollView {
                Text(texte).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            Filet()
            HStack {
                Spacer()
                Button("Fermer") { fermer() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 440)
        .background(Couleur.page)
        .racineDeFenetre()
    }
}
