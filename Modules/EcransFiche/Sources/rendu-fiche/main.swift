import AppKit
import Apparence
import Doublures
import EcransFiche
import Noyau
import SwiftUI

// Dessine chaque état dans un fichier PNG, en clair et en sombre, sans afficher de fenêtre.
// rendu-fiche <dossier de sortie> [début du nom des images à refaire]

/// Se dit active : sinon macOS grise les boutons et les champs.
final class FenetreActive: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

let sortie = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
let filtre = CommandLine.arguments.dropFirst(2).first ?? ""
NSApplication.shared.setActivationPolicy(.prohibited)
try FileManager.default.createDirectory(at: sortie, withIntermediateDirectories: true)

func dessinerLesDeux(_ nom: String, _ taille: CGSize?, _ vue: () -> AnyView) throws {
    guard nom.hasPrefix(filtre) else { return }
    for (mode, apparence) in [("clair", NSAppearance.Name.aqua), ("sombre", .darkAqua)] {
        let hote = NSHostingView(rootView: vue().racineDeFenetre().background(Couleur.page))
        let taille = taille ?? hote.fittingSize
        let fenetre = FenetreActive(
            contentRect: CGRect(origin: .zero, size: taille), styleMask: .borderless, backing: .buffered, defer: false)
        fenetre.isReleasedWhenClosed = false
        fenetre.appearance = NSAppearance(named: apparence)
        fenetre.contentView = hote
        try photographier(hote, "\(nom)-\(mode)", taille, 0.5)
    }
}

func photographier(_ vue: NSView, _ nom: String, _ taille: CGSize, _ attente: Double) throws {
    vue.frame = CGRect(origin: .zero, size: taille)
    vue.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: .now + attente)
    let image = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(taille.width * 2), pixelsHigh: Int(taille.height * 2), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    image.size = taille
    vue.effectiveAppearance.performAsCurrentDrawingAppearance {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        NSColor.windowBackgroundColor.setFill()
        CGRect(origin: .zero, size: taille).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    vue.cacheDisplay(in: vue.bounds, to: image)
    try image.representation(using: .png, properties: [:])!.write(to: sortie.appending(path: "\(nom).png"))
    print(nom, Int(taille.width), "x", Int(taille.height))
}

dessin = dessinerLesDeux
try images()
try imagesDuRetour()
try imagesDesAlertes()
print("fenêtres visibles :", NSApp.windows.filter(\.isVisible).count)
