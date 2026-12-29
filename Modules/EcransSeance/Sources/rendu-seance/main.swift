import AppKit
import BancSeance
import Noyau
import SwiftUI

// Dessine chaque état des écrans dans un fichier. Aucune fenêtre n'est jamais montrée.
// rendu-seance <dossier>

/// Les contrôles d'AppKit se dessinent autrement dans une fenêtre inactive.
final class FenetreCachee: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

@MainActor
func dessiner(_ nom: String, _ vue: some View) async {
    for (mode, apparence) in [("clair", NSAppearance(named: .aqua)!), ("sombre", NSAppearance(named: .darkAqua)!)] {
        let hote = NSHostingView(rootView: vue)
        let taille = hote.fittingSize
        let fenetre = FenetreCachee(contentRect: CGRect(origin: .zero, size: taille), styleMask: .borderless, backing: .buffered, defer: false)
        fenetre.isReleasedWhenClosed = false
        fenetre.appearance = apparence
        fenetre.contentView = hote
        hote.layoutSubtreeIfNeeded()
        // Laisse partir les tâches des vues : liste des micros, niveau, titre.
        try? await Task.sleep(for: .milliseconds(150))
        let finale = hote.fittingSize
        fenetre.setContentSize(finale)
        hote.layoutSubtreeIfNeeded()
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(finale.width * 2), pixelsHigh: Int(finale.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        image.size = finale
        hote.cacheDisplay(in: hote.bounds, to: image)
        try! image.representation(using: .png, properties: [:])!.write(to: dossier.appending(path: "\(nom)-\(mode).png"))
        precondition(!fenetre.isVisible)
        print(nom, mode, Int(finale.width), "x", Int(finale.height))
    }
}

NSApplication.shared.setActivationPolicy(.prohibited)
let dossier = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
try Disque.creerDossier(dossier)
let filtres = CommandLine.arguments.dropFirst(2)
await Etats.parcourir { etat in
    if filtres.isEmpty || filtres.contains(where: { etat.nom.hasPrefix($0) }) { await dessiner(etat.nom, etat.vue) }
}
precondition(NSApp.windows.allSatisfy { !$0.isVisible })
print("Fenêtres visibles : 0")
