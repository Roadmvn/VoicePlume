import Apparence
import Noyau
import SwiftUI

/// Une ligne du document : les heures dans la marge, le texte à droite.
struct LigneDatee<Heures: View, Contenu: View>: View {
    @ViewBuilder let heures: Heures
    @ViewBuilder let contenu: Contenu

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) { heures }
                .frame(width: Mesures.margeDesHeures, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) { contenu }
                .frame(maxWidth: Mesures.largeurDeLecture, alignment: .leading)
        }
    }
}

extension LigneDatee where Heures == EmptyView {
    /// Texte sans heure, aligné sur les autres.
    init(@ViewBuilder _ contenu: () -> Contenu) { self.init(heures: { EmptyView() }, contenu: contenu) }
}

/// Les trois premières heures tiennent dans la marge. Un bouton déplie les suivantes.
struct Preuves: View {
    let instants: [Double]
    let lecture: Lecture
    let ligne: UUID
    @State private var deplies = false

    var body: some View {
        let heures = Set(instants).sorted()
        ForEach(heures.prefix(deplies ? heures.count : 3), id: \.self) { instant in
            if lecture.passage(a: instant) != nil {
                HeureDePreuve(instant) { lecture.ouvrir(instant, depuis: ligne) }
            } else {
                Heure(instant)
            }
        }
        if heures.count > 3, !deplies {
            let autres = heures.count - 3
            Button("+\(autres)") { deplies = true }
                .font(Police.detail).buttonStyle(.plain).foregroundStyle(Couleur.action)
                .accessibilityLabel("Afficher \(Phrases.compter(autres, "autre passage", "autres passages"))")
                .help("Afficher les autres passages")
        }
    }
}

/// Heure qui n'ouvre rien.
struct Heure: View {
    let instant: Double

    init(_ instant: Double) { self.instant = instant }

    var body: some View {
        Text(Horaire.instant(instant)).font(Police.detail.monospacedDigit()).foregroundStyle(Couleur.secondaire)
            .accessibilityLabel(Horaire.dit(instant))
    }
}

/// Séparation de la couleur des cadres. Celle de macOS est plus foncée.
struct Filet: View {
    @Environment(\.colorSchemeContrast) private var contraste

    var body: some View { Divider().overlay(contraste == .increased ? Couleur.secondaire : Couleur.filet) }
}

struct TitreDePartie: View {
    let titre: String

    init(_ titre: String) { self.titre = titre }

    var body: some View {
        LigneDatee { Text(titre).font(Police.titrePartie).accessibilityAddTraits(.isHeader) }.padding(.top, 14)
    }
}

/// Texte lu, ou champ pendant la correction, sur la même colonne.
struct TexteCorrigeable: View {
    let invite: String
    let texte: Binding<String>
    let enCorrection: Bool
    var police = Police.lecture
    var selection: Binding<TextSelection?>?

    var body: some View {
        if enCorrection {
            Champ(nom: invite, texte: texte, axe: .vertical, selection: selection).lineSpacing(4).font(police)
        } else {
            Text(texte.wrappedValue).lineSpacing(4).font(police).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension View {
    /// Aligne un menu ou un bouton sur le bord des champs qui l'entourent.
    func auBordDesChamps(_ actif: Bool = true, _ cotes: Edge.Set = .horizontal) -> some View { padding(cotes, actif ? -Champ.debord : 0) }
}

/// Même bord que les boutons neutres. Il déborde de la colonne, pour que le texte garde sa place.
struct Champ: View {
    static let debord = 8.0
    /// Écrit dans le champ vide. VoiceOver le lit aussi quand le champ est rempli.
    let nom: String
    @Binding var texte: String
    var axe = Axis.horizontal
    var deborde = true
    var selection: Binding<TextSelection?>?
    @FocusState private var actif: Bool
    @Environment(\.colorSchemeContrast) private var contraste

    var body: some View {
        Group {
            if let selection {
                // AppKit partage le même éditeur entre les champs d'une fenêtre. Seul le champ
                // actif peut donner un sens à ses indices, même si deux lignes ont le même texte.
                TextField(nom, text: $texte, selection: Binding {
                    selection.wrappedValue
                } set: { plage in
                    if actif { selection.wrappedValue = plage }
                }, axis: axe)
            } else { TextField(nom, text: $texte, axis: axe) }
        }
            .accessibilityLabel(nom)
            .textFieldStyle(.plain)
            .focused($actif)
            .padding(.horizontal, Self.debord)
            .padding(.vertical, 5)
            .background(Couleur.page, in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(bord) }
            .auBordDesChamps(deborde)
    }

    private var bord: Color { actif ? Couleur.action : contraste == .increased ? Couleur.secondaire : Couleur.filet }
}

/// À droite, comme les autres gestes d'une ligne : à gauche, il se confondrait avec le bouton qui en ajoute une.
struct BoutonDeRetrait: View {
    let titre: String
    let action: () -> Void

    init(_ titre: String, action: @escaping () -> Void) {
        self.titre = titre
        self.action = action
    }

    var body: some View {
        Button(titre, action: action).frame(maxWidth: .infinity, alignment: .trailing).auBordDesChamps(true, .trailing)
    }
}

/// Une information sans gravité, avec son geste s'il y en a un.
struct Avis: View {
    let phrase: String
    var bouton: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(phrase).foregroundStyle(Couleur.secondaire).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let bouton { Button(bouton, action: action) }
        }
        .font(Police.controle)
    }
}

/// Partie sans contenu : ce qui manque, pourquoi, et quoi faire. Même dessin que les pages d'état de la fenêtre principale.
struct Vide<Boutons: View>: View {
    let titre: String
    let phrase: String
    @ViewBuilder let boutons: Boutons

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                TitreDEtat(titre)
                if !phrase.isEmpty {
                    Text(phrase).font(Police.lecture).foregroundStyle(Couleur.secondaire).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) { boutons }
        }
        .frame(maxWidth: Mesures.largeurDeLecture, alignment: .leading)
    }
}

/// Le même bouton fait entendre un extrait et l'arrête. `quoi` : ce que VoiceOver ajoute, par exemple « l'extrait de Personne 1 ».
struct BoutonEcouter: View {
    let lecteur: LecteurDeSon
    let extrait: LecteurDeSon.Extrait
    let quoi: String

    var body: some View {
        let enCours = lecteur.enCours == extrait
        let geste = enCours ? "Arrêter" : "Écouter"
        Button(geste, systemImage: enCours ? "stop.fill" : "play.fill") { lecteur.basculer(extrait) }
            .accessibilityLabel("\(geste) \(quoi)")
    }
}
