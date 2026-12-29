import Apparence
import Noyau
import SwiftUI

/// Mots de l'entreprise, tels qu'ils sont saisis. Une ligne vide ou en double reste à l'écran sans être enregistrée.
@MainActor @Observable
final class Vocabulaire {
    struct Ligne: Identifiable, Equatable {
        let id = UUID()
        var mot = ""
        /// Séparées par des virgules.
        var variantes = ""

        init(mot: String = "", variantes: String = "") { (self.mot, self.variantes) = (mot, variantes) }
        init(_ terme: Terme) { self.init(mot: terme.mot, variantes: terme.variantes.joined(separator: ", ")) }
    }

    var lignes: [Ligne]
    /// Dernier vocabulaire vu dans les réglages : ce qui en diffère y a été ajouté depuis une fiche.
    @ObservationIgnored private var connus: [Terme]

    init(_ termes: [Terme]) {
        lignes = termes.map(Ligne.init)
        connus = termes
    }

    /// Lignes qui reprennent un mot déjà écrit plus haut, majuscules ou non.
    var doublons: Set<UUID> {
        var vus: Set<String> = []
        return Set(lignes.filter { l in
            let mot = Self.cle(l.mot)
            return !mot.isEmpty && !vus.insert(mot).inserted
        }.map(\.id))
    }

    var termes: [Terme] {
        let doublons = doublons
        return lignes.compactMap { l in
            let mot = Self.net(l.mot)
            guard !mot.isEmpty, !doublons.contains(l.id) else { return nil }
            return Terme(mot, variantes: Self.liste(l.variantes))
        }
    }

    /// Un mot ajouté depuis une fiche pendant que cette liste est ouverte y entre, sans toucher à ce qui est en train de s'écrire.
    func accueillir(_ gardes: [Terme]) {
        for terme in gardes where !connus.contains(terme) {
            if let rang = lignes.firstIndex(where: { Self.cle($0.mot) == Self.cle(terme.mot) }) {
                let deja = Self.liste(lignes[rang].variantes), nouvelles = terme.variantes.filter { !deja.contains($0) }
                if !nouvelles.isEmpty { lignes[rang].variantes = (deja + nouvelles).joined(separator: ", ") }
            } else {
                lignes.append(Ligne(terme))
            }
        }
        connus = gardes
    }

    func enregistrer(dans catalogue: Catalogue) {
        accueillir(catalogue.reglages.vocabulaire)
        let termes = termes
        if termes != connus { catalogue.regler { $0.vocabulaire = termes } }
        connus = catalogue.reglages.vocabulaire
    }

    private static func cle(_ mot: String) -> String { net(mot).lowercased() }
    private static func liste(_ variantes: String) -> [String] {
        variantes.split(separator: ",").map { net(String($0)) }.filter { !$0.isEmpty }
    }
    private static func net(_ texte: String) -> String { texte.trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct OngletVocabulaire: View {
    let contexte: Contexte
    @State private var vocabulaire: Vocabulaire
    @FocusState private var motActif: UUID?

    init(_ contexte: Contexte) {
        self.contexte = contexte
        _vocabulaire = State(initialValue: Vocabulaire(contexte.catalogue.reglages.vocabulaire))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ajoutez les noms et les mots du métier souvent mal écrits.").fixedSize(horizontal: false, vertical: true)
            if vocabulaire.lignes.isEmpty {
                Text("Exemple : «\u{A0}Tilverne\u{A0}», souvent écrit «\u{A0}tilver ne\u{A0}».").foregroundStyle(Couleur.secondaire)
            } else {
                tableau
            }
            HStack(alignment: .firstTextBaseline) {
                Button("Ajouter un mot") {
                    let ligne = Vocabulaire.Ligne()
                    vocabulaire.lignes.append(ligne)
                    motActif = ligne.id
                }
                Spacer()
                Text("S'applique aux prochaines réunions.").font(Police.detail).foregroundStyle(Couleur.secondaire)
            }
        }
        // Une seconde sans frappe, puis l'enregistrement. Fermer la fenêtre enregistre aussi.
        .task(id: vocabulaire.lignes) {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { vocabulaire.enregistrer(dans: contexte.catalogue) }
        }
        .onChange(of: contexte.catalogue.reglages.vocabulaire, initial: true) { _, gardes in vocabulaire.accueillir(gardes) }
        .onDisappear { vocabulaire.enregistrer(dans: contexte.catalogue) }
    }

    private static let aide = "Facultatif, séparé par des virgules"

    private var tableau: some View {
        let doublons = vocabulaire.doublons
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Mot juste").frame(maxWidth: .infinity, alignment: .leading)
                Text("Souvent écrit").frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 24, height: 1)
            }
            .font(Police.detail.weight(.semibold))
            .foregroundStyle(Couleur.secondaire)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($vocabulaire.lignes) { $ligne in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                TextField("Mot juste", text: $ligne.mot, prompt: Text(verbatim: ""))
                                    .focused($motActif, equals: ligne.id)
                                    .consigne("Nom ou mot", visible: ligne.mot.isEmpty, retrait: 6)
                                TextField("Souvent écrit", text: $ligne.variantes, prompt: Text(verbatim: ""))
                                    .consigne(Self.aide, visible: ligne.variantes.isEmpty, retrait: 6)
                                    .accessibilityHint(Self.aide)
                                Button("Supprimer le mot \(ligne.mot)", systemImage: "minus.circle") {
                                    vocabulaire.lignes.removeAll { $0.id == ligne.id }
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(Couleur.secondaire)
                                .frame(width: 24, height: 24)
                                .contentShape(.rect)
                                .help("Supprimer le mot")
                            }
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            if doublons.contains(ligne.id) {
                                Text("Ce mot est déjà dans la liste.").font(Police.detail).foregroundStyle(Couleur.ambre)
                            }
                        }
                    }
                }
                .padding(2)
            }
            // Le défilement coupe ce qui dépasse, bordure des champs comprise.
            .padding(.horizontal, -2)
            .frame(height: min(260, Double(vocabulaire.lignes.count) * 32 + Double(doublons.count) * 20))
        }
    }
}

extension View {
    /// Ce qu'on attend dans un champ vide. macOS garde sa propre couleur, trop pâle, quel que soit le style donné à `prompt`.
    func consigne(_ texte: String, visible: Bool, retrait: Double = 0) -> some View {
        overlay(alignment: .leading) {
            if visible {
                Text(texte).foregroundStyle(Couleur.secondaire).lineLimit(1).padding(.horizontal, retrait)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}
