import Noyau
import SwiftUI

/// La navigation reste au même endroit quand le compte rendu remplace la progression.
public struct OngletsDeReunion: View {
    private let aiguillage: Aiguillage
    private let nombreDeTaches: Int?

    public init(_ aiguillage: Aiguillage, nombreDeTaches: Int? = nil) {
        self.aiguillage = aiguillage
        self.nombreDeTaches = nombreDeTaches
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            navigation(symboles: true)
            navigation(symboles: false)
        }
    }

    /// Une ligne sous le choix actif reste perceptible en niveaux de gris et en fenêtre inactive.
    private func navigation(symboles: Bool) -> some View {
        return HStack(spacing: symboles ? 20 : 16) {
            ForEach(Onglet.allCases, id: \.self) { onglet in
                let choisi = aiguillage.onglet == onglet
                let (nom, icone) = libelle(onglet)
                Button { aiguillage.onglet = onglet } label: {
                    HStack(spacing: 6) {
                        if symboles { Image(systemName: icone).accessibilityHidden(true) }
                        Text(nom)
                    }
                    .font(Police.controle.weight(.medium))
                    .foregroundStyle(choisi ? Couleur.action : Couleur.secondaire)
                    .frame(height: 37)
                    .overlay(alignment: .bottom) {
                        if choisi { Capsule().fill(Couleur.action).frame(height: 3).accessibilityHidden(true) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(nom)
                .accessibilityAddTraits(choisi ? .isSelected : [])
                .onMoveCommand { sens in
                    guard sens == .left || sens == .right, let i = Onglet.allCases.firstIndex(of: aiguillage.onglet) else { return }
                    let suivant = i + (sens == .left ? -1 : 1)
                    if Onglet.allCases.indices.contains(suivant) { aiguillage.onglet = Onglet.allCases[suivant] }
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Partie de la réunion")
    }

    private func libelle(_ onglet: Onglet) -> (String, String) {
        switch onglet {
        case .resume: ("Résumé", "doc.text")
        case .taches: (taches, "checklist")
        case .transcription: ("Transcription", "waveform")
        case .notes: ("Notes privées", "lock")
        }
    }

    private var taches: String {
        guard let n = nombreDeTaches, n > 0 else { return "Tâches" }
        return "Tâches (\(n))"
    }
}
