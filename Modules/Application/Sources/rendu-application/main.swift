import AppKit
import BancApplication
import Coquille
import Doublures
import Noyau
import SwiftUI

// Dessine la fenêtre principale d'un vrai dossier de réunions : la liste seule, puis chaque réunion et chaque onglet.
// rendu-application <dossier de réunions ou --exemple> <dossier d'images> [--sombre]
// Travaille sur une copie : rien n'est corrigé, purgé ni préparé dans le dossier donné. Aucune fenêtre ne s'affiche.

let arguments = CommandLine.arguments.dropFirst().filter { $0 != "--sombre" }
guard arguments.count == 2 else {
    print("rendu-application <dossier de réunions ou --exemple> <dossier d'images> [--sombre]")
    exit(2)
}
let images = URL(filePath: arguments[1], directoryHint: .isDirectory)
let copie = URL.temporaryDirectory.appending(path: "rendu-\(UUID().uuidString)", directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: copie) }

FenetresInvisibles.installer()
let contexte: Contexte
if arguments[0] == "--exemple" {
    // Réunions fictives en mémoire. Aucun accès aux dossiers ni aux appareils d’un utilisateur.
    contexte = .exemple(usage: .personnel)
} else {
    try FileManager.default.copyItem(at: URL(filePath: arguments[0]).resolvingSymlinksInPath(), to: copie)
    var moyens = Moyens(gestes: FauxGestes())
    moyens.usage = .essai
    moyens.reunions = copie
    moyens.manifeste = try .lire(URL(filePath: #filePath).appending(path: "../../../../../Ressources/manifeste.json").standardized)
    moyens.enregistreur = EnregistreurDEssai()
    moyens.ecoute = EcouteDEssai()
    moyens.autorisations = FaussesAutorisations()
    moyens.exportateur = FauxExportateur()
    contexte = try Application(moyens).contexte
}

let taille = CGSize(width: 1100, height: 720)
let hote = NSHostingView(rootView: FenetreDesReunions(contexte))
// Sinon le contenu fixe la taille de la fenêtre.
hote.sizingOptions = []
let fenetre = NSWindow(
    contentRect: CGRect(origin: .zero, size: taille), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
    backing: .buffered, defer: false)
fenetre.title = Emplacements.nomAffiche
fenetre.appearance = NSAppearance(named: CommandLine.arguments.contains("--sombre") ? .darkAqua : .aqua)
fenetre.contentView = hote
fenetre.makeKeyAndOrderFront(nil)

@MainActor func dessiner(_ nom: String) throws {
    // Le temps de lire les fichiers, puis de placer le texte.
    RunLoop.main.run(until: .now + 0.6)
    fenetre.setFrame(CGRect(origin: .zero, size: taille), display: false)
    hote.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: .now + 0.2)
    // Avec la barre de titre.
    let cadre = hote.superview ?? hote
    guard let image = cadre.bitmapImageRepForCachingDisplay(in: cadre.bounds) else { throw CocoaError(.fileWriteUnknown) }
    cadre.cacheDisplay(in: cadre.bounds, to: image)
    try image.representation(using: .png, properties: [:])?.write(to: images.appending(path: "\(nom).png"))
    print(nom, image.pixelsWide, "x", image.pixelsHigh)
}

// La fenêtre s'ouvre d'elle-même sur une réunion qui attend une réponse.
RunLoop.main.run(until: .now + 0.2)
contexte.aiguillage.reunion = nil
try dessiner("00-liste")
for (rang, reunion) in contexte.catalogue.reunions.enumerated() {
    // Un enregistrement coupé ou refusé a une seule page, sans onglets.
    for onglet in reunion.statut == .acceptee ? Onglet.allCases : [.resume] {
        contexte.aiguillage.reunion = reunion.id
        contexte.aiguillage.onglet = onglet
        try dessiner(String(format: "%02d-%@", rang + 1, String(describing: onglet)))
    }
}
print("fenêtres à l'écran :", FenetresInvisibles.aLEcran.count)
