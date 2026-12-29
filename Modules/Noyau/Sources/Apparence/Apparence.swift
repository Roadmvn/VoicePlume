import AppKit
import Noyau
import SwiftUI

/// Couleurs contrôlées pour un contraste d'au moins 4,5 en clair et en sombre.
public enum Couleur {
    /// Vert sapin : bouton principal, heures.
    public static let action = adaptee(0x1F6F5C, 0x7CCDB6)
    /// Réservé à l'enregistrement et aux suppressions.
    public static let rouge = adaptee(0xB8261D, 0xFF8A80)
    /// À relire ou à faire.
    public static let ambre = adaptee(0x7F4C00, 0xF3BD5A)
    public static let texte = adaptee(0x1B1E1D, 0xECEFED)
    /// À la place du gris du système, trop pâle pour une phrase utile.
    public static let secondaire = adaptee(0x565C59, 0xB3B9B6)
    public static let page = adaptee(0xFFFFFF, 0x1C1F1E)
    public static let panneau = adaptee(0xF4F5F4, 0x262A28)
    public static let filet = adaptee(0xDDE0DE, 0x3A3F3D)
    /// Texte posé sur un bouton de couleur.
    public static let surBouton = adaptee(0xFFFFFF, 0x10201B)

    private static func adaptee(_ clair: UInt32, _ sombre: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { apparence in
            let v = apparence.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? sombre : clair
            return NSColor(
                srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255,
                alpha: 1)
        })
    }
}

/// Les six barres de l’icône, sans dépendance au paquet de l’application dans les rendus.
public struct MarqueVocale: View {
    private let taille: CGFloat

    public init(_ taille: CGFloat) { self.taille = taille }

    public var body: some View {
        RoundedRectangle(cornerRadius: taille * 0.235, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(red: 0.18, green: 0.56, blue: 0.47), Color(red: 0.09, green: 0.34, blue: 0.28)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: taille, height: taille)
            .overlay {
                HStack(spacing: taille * 0.038) {
                    ForEach([0.14, 0.34, 0.52, 0.28, 0.42, 0.18], id: \.self) { hauteur in
                        Capsule().fill(.white).frame(width: taille * 0.047, height: taille * hauteur)
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

/// Repères de lecture communs au premier lancement et à la liste.
public struct Repere: View {
    private let symbole: String
    private let titre: String
    private let detail: String

    public init(_ symbole: String, _ titre: String, _ detail: String) {
        self.symbole = symbole
        self.titre = titre
        self.detail = detail
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbole).font(.system(size: 16, weight: .medium))
                .foregroundStyle(Couleur.action).frame(width: 32, height: 32)
                .background(Couleur.action.opacity(0.10), in: .rect(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(titre).font(Police.lecture.weight(.semibold))
                Text(detail).font(Police.controle).foregroundStyle(Couleur.secondaire)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

public enum Police {
    public static let titreReunion = Font.system(size: 24, weight: .semibold, design: .serif)
    public static let titrePartie = Font.system(size: 16, weight: .semibold, design: .serif)
    public static let titrePanneau = Font.system(size: 20, weight: .semibold)
    /// Titre d'un panneau étroit ou d'une bulle.
    public static let titreCarte = Font.system(size: 15, weight: .semibold)
    public static let lecture = Font.system(size: 14)
    public static let controle = Font.system(size: 13)
    public static let detail = Font.system(size: 12)
}

public enum Mesures {
    /// Marge des heures, à gauche de chaque décision, tâche et parole.
    public static let margeDesHeures = 68.0
    public static let largeurDeLecture = 640.0
    public static let largeurDuPanneau = 340.0
}

/// L'heure d'une preuve. Un clic ouvre le passage dans la transcription.
public struct HeureDePreuve: View {
    private let instant: Double
    private let ouvrir: () -> Void

    public init(_ instant: Double, ouvrir: @escaping () -> Void) {
        self.instant = instant
        self.ouvrir = ouvrir
    }

    public var body: some View {
        Button(action: ouvrir) {
            Text(Horaire.instant(instant)).font(Police.detail.monospacedDigit()).underline().foregroundStyle(Couleur.action)
                // La zone cliquable déborde du texte sans prendre de place : l'heure reste sur la ligne qu'elle prouve.
                .padding(5).contentShape(.rect).padding(-5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ouvrir le passage à \(Horaire.dit(instant))")
    }
}

/// Niveau d'une source, en 8 cases. Un mot remplace les cases si les animations sont réduites.
public struct BarreDeNiveau: View {
    private let nom: String
    private let niveau: Float
    @Environment(\.accessibilityReduceMotion) private var sansAnimation

    public init(_ nom: String, niveau: Float) {
        self.nom = nom
        self.niveau = niveau
    }

    public var body: some View {
        HStack(spacing: 6) {
            Text(nom)
            if sansAnimation {
                Text(etat)
            } else {
                HStack(spacing: 2) {
                    ForEach(0..<8, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Float(i) < niveau * 8 ? Couleur.action : Couleur.filet)
                            .frame(width: 5, height: 10)
                    }
                }
            }
        }
        .font(Police.detail)
        .foregroundStyle(Couleur.secondaire)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(nom) : \(etat)")
    }

    private var etat: String { niveau > 0 ? "son reçu" : "aucun son" }
}

/// Titre d'une page qui n'a pas encore de contenu : « Votre compte rendu se prépare », « Pas encore de compte rendu ».
public struct TitreDEtat: View {
    private let texte: String

    public init(_ texte: String) { self.texte = texte }

    public var body: some View {
        Text(texte).font(Police.titrePanneau).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
}

/// Une phrase et au plus un bouton. Un message qui demande une action ne disparaît pas seul.
/// Le bouton est neutre. Il se met en couleur avec `boutonPrincipal()` posé sur le bandeau, s'il est l'action de la page.
public struct Bandeau: View {
    private let phrase: String
    private let bouton: String?
    private let action: () -> Void

    public init(_ phrase: String, bouton: String? = nil, action: @escaping () -> Void = {}) {
        self.phrase = phrase
        self.bouton = bouton
        self.action = action
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            PhraseAmbre(phrase)
            Spacer(minLength: 0)
            if let bouton { Button(bouton, action: action).fixedSize() }
        }
        .padding(10)
        .background(Couleur.panneau)
    }
}

/// Le même message dans un panneau étroit : le bouton passe sous la phrase.
public struct Avertissement: View {
    private let phrase: String
    private let bouton: String?
    private let action: () -> Void

    public init(_ phrase: String, bouton: String? = nil, action: @escaping () -> Void = {}) {
        self.phrase = phrase
        self.bouton = bouton
        self.action = action
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PhraseAmbre(phrase)
            if let bouton { Button(bouton, action: action).padding(.leading, PhraseAmbre.retrait) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Réponse à un bouton qui vérifie quand le problème est toujours là : sans elle, le clic semblerait perdu.
public struct RienNAChange: View {
    private let date: Date?

    /// `nil` : rien n'a encore été vérifié, ou tout est réglé.
    public init(_ date: Date?) { self.date = date }

    public var body: some View {
        if let date {
            Text(Horaire.rienNAChange(date)).font(Police.detail).foregroundStyle(Couleur.secondaire)
                .task(id: date) { AccessibilityNotification.Announcement(Horaire.rienNAChange(date)).post() }
        }
    }
}

/// La couleur s'arrête à la phrase : un bouton ambre se confondrait avec elle.
private struct PhraseAmbre: View {
    static let retrait = 24.0
    private let phrase: String

    init(_ phrase: String) { self.phrase = phrase }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Image(systemName: "exclamationmark.triangle").frame(width: Self.retrait, alignment: .leading).accessibilityHidden(true)
            Text(phrase).fixedSize(horizontal: false, vertical: true)
        }
        .font(Police.controle)
        .foregroundStyle(Couleur.ambre)
    }
}

/// Dessine son propre fond. Un panneau posé sur une autre fenêtre appartient à une application qui n'est pas au premier plan :
/// macOS y grise les boutons `.borderedProminent`, et leur texte devient illisible.
public struct StylePrincipal: ButtonStyle {
    private let couleur: Color

    public init(_ couleur: Color = Couleur.action) { self.couleur = couleur }

    public func makeBody(configuration: Configuration) -> some View {
        Fond(couleur: couleur, appuye: configuration.isPressed) { configuration.label }
    }

    private struct Fond<Texte: View>: View {
        let couleur: Color
        let appuye: Bool
        @ViewBuilder let texte: Texte
        @Environment(\.isFocused) private var choisiAuClavier
        @Environment(\.isEnabled) private var actif

        var body: some View {
            texte
                .font(Police.controle.weight(.medium))
                .foregroundStyle(actif ? Couleur.surBouton : Couleur.secondaire)
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(actif ? couleur.opacity(appuye ? 0.8 : 1) : Couleur.filet, in: .rect(cornerRadius: 6))
                .overlay { if choisiAuClavier { RoundedRectangle(cornerRadius: 9).stroke(couleur, lineWidth: 2).padding(-3) } }
                .contentShape(.rect)
        }
    }
}

/// Bouton blanc à bord fin, de la même taille que `StylePrincipal`. Dessiné par nous pour la même raison.
public struct StyleNeutre: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Fond(appuye: configuration.isPressed) { configuration.label }
    }

    private struct Fond<Texte: View>: View {
        let appuye: Bool
        @ViewBuilder let texte: Texte
        @Environment(\.isFocused) private var choisiAuClavier
        @Environment(\.colorSchemeContrast) private var contraste
        @Environment(\.isEnabled) private var actif

        var body: some View {
            texte
                .font(Police.controle)
                .foregroundStyle(Couleur.texte)
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(appuye ? Couleur.filet : Couleur.page, in: .rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(contraste == .increased ? Couleur.secondaire : Couleur.filet)
                }
                .overlay { if choisiAuClavier { RoundedRectangle(cornerRadius: 9).stroke(Couleur.action, lineWidth: 2).padding(-3) } }
                .opacity(actif ? 1 : 0.5)
                .contentShape(.rect)
        }
    }
}

/// Liste déroulante du même dessin que `StyleNeutre`, à la place des menus gris de macOS.
public struct MenuDeChoix<Contenu: View>: View {
    private let titre: String
    private let valeur: String?
    private let contenu: Contenu

    /// Des gestes, `MenuDeChoix("Supprimer") { Button… }`, ou un choix au contenu libre, avec la `valeur` à montrer.
    public init(_ titre: String, valeur: String? = nil, @ViewBuilder contenu: () -> Contenu) {
        self.titre = titre
        self.valeur = valeur
        self.contenu = contenu()
    }

    public var body: some View {
        Menu { contenu } label: {
            HStack(spacing: 8) {
                Text(valeur ?? titre).lineLimit(1).truncationMode(.middle)
                // Deux flèches pour choisir une valeur, une seule pour ouvrir des gestes, comme dans macOS.
                Image(systemName: valeur == nil ? "chevron.down" : "chevron.up.chevron.down")
                    .imageScale(.small).foregroundStyle(Couleur.secondaire)
                    // Sans cela, VoiceOver rencontre le même menu deux fois.
                    .accessibilityHidden(true)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .boutonNeutre()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(titre)
        .accessibilityValue(valeur ?? "")
    }
}

extension MenuDeChoix where Contenu == AnyView {
    /// Une valeur parmi d'autres, cochée dans la liste. `titre` est lu par VoiceOver, `nom` est écrit.
    public init<Valeur: Hashable>(_ titre: String, _ choisie: Binding<Valeur>, parmi valeurs: [Valeur], nom: @escaping (Valeur) -> String) {
        self.init(titre, valeur: nom(choisie.wrappedValue)) {
            AnyView(
                Picker(titre, selection: choisie) { ForEach(valeurs, id: \.self) { Text(nom($0)).tag($0) } }
                    .pickerStyle(.inline).labelsHidden())
        }
    }
}

extension View {
    /// À poser sur la vue racine de chaque fenêtre, feuille et panneau.
    /// Coupe les outils d'écriture d'Apple : selon les réglages du Mac, ils peuvent envoyer du texte à ses serveurs.
    /// Tout bouton sans style y est neutre.
    public func racineDeFenetre() -> some View {
        writingToolsBehavior(.disabled)
            .boutonNeutre()
            .font(Police.controle)
            .foregroundStyle(Couleur.texte)
            .environment(\.locale, Locale(identifier: "fr_FR"))
    }

    /// Un seul par écran. Vert pour avancer, rouge pour arrêter ou supprimer.
    public func boutonPrincipal(_ couleur: Color = Couleur.action) -> some View {
        buttonStyle(StylePrincipal(couleur))
    }

    /// Déjà posé par `racineDeFenetre()`. À remettre seulement dans une vue qui a changé de style.
    public func boutonNeutre() -> some View { buttonStyle(StyleNeutre()) }
}
