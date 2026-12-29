import Apparence
import Noyau
import SwiftUI

struct OngletNotes: View {
    let lecture: Lecture

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vous seul voyez ces notes. Elles ne sont ni dans le compte rendu, ni dans l'export.")
                .font(Police.controle).foregroundStyle(Couleur.secondaire)
            if lecture.ecritureRefusee { Avertissement(Phrases.enAttente("notes")) }
            ZStack(alignment: .topLeading) {
                TextEditor(text: notes)
                    .font(Police.lecture).lineSpacing(4).scrollContentBackground(.hidden)
                    .accessibilityLabel("Notes privées")
                if notes.wrappedValue.isEmpty {
                    // TextEditor décale son texte de 5 points.
                    Text("Écrivez ici ce que vous voulez retenir pour vous.")
                        .font(Police.lecture).foregroundStyle(Couleur.secondaire).padding(.leading, 5)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .padding(10)
            .background(Couleur.page, in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Couleur.filet) }
        }
        .frame(maxWidth: Mesures.largeurDeLecture, maxHeight: .infinity)
        .padding(24)
    }

    private var notes: Binding<String> {
        Binding { lecture.catalogue.notes[lecture.id] ?? "" } set: { lecture.catalogue.noter($0, pour: lecture.id) }
    }
}
