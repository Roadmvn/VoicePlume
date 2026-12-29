import SwiftUI

@main
struct Installeur: App {
    var body: some Scene {
        Window("Installer VoicePlume", id: "installation") {
            Fenetre()
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
private final class Etat: ObservableObject {
    @Published var message = ""
    @Published var fraction: Double?
    @Published var erreur: String?
    @Published var installee: URL?
    @Published var travail: Task<Void, Never>?

    func choisir() {
        let choix = NSOpenPanel()
        choix.canChooseFiles = false
        choix.canChooseDirectories = true
        choix.allowsMultipleSelection = false
        choix.canCreateDirectories = true
        choix.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        choix.prompt = "Installer ici"
        choix.message = "Choisissez un dossier pour VoicePlume."
        guard choix.runModal() == .OK, let dossier = choix.url, let ressources = Bundle.main.resourceURL else { return }
        erreur = nil
        fraction = nil
        message = "Préparation…"
        travail = Task {
            defer { travail = nil }
            do {
                installee = try await Installation.installer(ressources: ressources, dans: dossier) { texte, valeur in
                    Task { @MainActor in
                        self.message = texte
                        self.fraction = valeur
                    }
                }
            } catch {
                if !Task.isCancelled { erreur = error.localizedDescription }
            }
        }
    }
}

private struct Fenetre: View {
    @StateObject private var etat = Etat()

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 84, height: 84)
            Text(etat.installee == nil ? "Installer VoicePlume" : "VoicePlume est installé")
                .font(.title.bold())
            if let app = etat.installee {
                Text("Vous pouvez éjecter le disque VoicePlume et ouvrir l’application depuis le Finder.")
                Button("Afficher dans le Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([app])
                    NSApplication.shared.terminate(nil)
                }.keyboardShortcut(.defaultAction)
            } else if let travail = etat.travail {
                Text(etat.message)
                ProgressView(value: etat.fraction, total: 1).progressViewStyle(.linear)
                Button("Annuler") { travail.cancel() }.keyboardShortcut(.cancelAction)
            } else {
                Text("L’installation télécharge le modèle de rédaction Qwen depuis Hugging Face (2,74 Go). Ensuite, les réunions sont traitées sur votre Mac, hors ligne.")
                if let erreur = etat.erreur {
                    Text(erreur).foregroundStyle(.red).textSelection(.enabled)
                }
                Button("Choisir le dossier et installer…") { etat.choisir() }
                    .keyboardShortcut(.defaultAction)
                Text("Prévoyez 5 Go d’espace libre sur votre Mac.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(32)
        .frame(width: 460)
        .onDisappear { etat.travail?.cancel() }
    }
}
