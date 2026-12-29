import AppKit
import BancApplication
import Coquille
import Doublures
import Foundation
import Noyau

// La vraie application, ses vraies fenêtres et ses vrais menus, sans rien montrer ni ouvrir aucun appareil.
// Écrit ce qu'elle voit, une ligne par fait. Lancée par les tests avec deux variables, REUNIONS et PARCOURS : macOS prendrait un
// argument pour un document à ouvrir, et l'application ne montrerait plus sa première fenêtre.

setvbuf(stdout, nil, _IOLBF, 0)
let variables = ProcessInfo.processInfo.environment
let reunions = URL(filePath: variables["REUNIONS"] ?? "", directoryHint: .isDirectory), parcours = variables["PARCOURS"] ?? ""

@MainActor func dire(_ fait: String) { print(fait) }

@MainActor func attendre(_ secondes: Double = 0.4) async { try? await Task.sleep(for: .seconds(secondes)) }

/// Sans les panneaux ni la place de l'icône dans la barre de menus.
@MainActor func fenetres(_ quand: String) {
    let titrees = FenetresInvisibles.ouvertes.filter { $0.styleMask.contains(.titled) }
    dire("fenetres \(quand) : " + titrees.map { "\($0.title) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: ", "))
}

@MainActor func menus(_ quand: String) {
    for titre in NSApp.mainMenu?.items ?? [] where !titre.isHidden {
        // Comme à l'ouverture du menu.
        if let menu = titre.submenu { menu.delegate?.menuNeedsUpdate?(menu) }
        for ligne in titre.submenu?.items ?? [] where !ligne.isHidden && !ligne.isSeparatorItem {
            dire("menu \(quand) : \(titre.title) > \(ligne.title) \(ligne.isEnabled ? "actif" : "gris") \(ligne.action.map(NSStringFromSelector) ?? "")")
        }
    }
}

/// Appuie sur les touches écrites à côté d'une ligne de menu, sans ouvrir ce menu.
@MainActor func raccourci(_ nom: String) async {
    let lignes = (NSApp.mainMenu?.items ?? []).flatMap { $0.submenu?.items ?? [] }
    guard let ligne = lignes.first(where: { $0.title == nom }),
        let touches = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: ligne.keyEquivalentModifierMask, timestamp: 0, windowNumber: 0, context: nil,
            characters: ligne.keyEquivalent, charactersIgnoringModifiers: ligne.keyEquivalent, isARepeat: false, keyCode: 0)
    else { return dire("raccourci absent : \(nom)") }
    // Une application au premier plan ferait les deux à la suite.
    NSApp.sendEvent(touches)
    _ = NSApp.mainMenu?.performKeyEquivalent(with: touches)
    await attendre()
}

/// Ce que montre la dernière fenêtre ouverte.
@MainActor func dessin() -> Data? {
    guard let vue = FenetresInvisibles.ouvertes.last?.contentView, let image = vue.bitmapImageRepForCachingDisplay(in: vue.bounds) else { return nil }
    vue.cacheDisplay(in: vue.bounds, to: image)
    return image.tiffRepresentation
}

@MainActor func champDeTexte(_ vue: NSView) -> NSTextField? {
    if let champ = vue as? NSTextField, champ.isEditable { return champ }
    return vue.subviews.lazy.compactMap(champDeTexte).first
}

/// Hors d'une tâche : macOS attend la fin de l'arrêt dans sa propre boucle, où une tâche en cours bloquerait toutes les autres.
@MainActor func quitter() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }

@MainActor func derouler() async {
    await attendre()
    fenetres("au lancement")
    guard let application = Lancement.application else {
        menus("refus")
        return quitter()
    }
    let contexte = application.contexte
    switch parcours {
    case "menus":
        menus("au lancement")
        await raccourci("Tâches")
        dire("onglet sans réunion : \(contexte.aiguillage.onglet)")
        contexte.aiguillage.reunion = contexte.catalogue.reunions.first?.id
        await attendre()
        await raccourci("Tâches")
        dire("onglet : \(contexte.aiguillage.onglet)")
        // Au moins un : la touche peut arriver deux fois, voir `raccourci`.
        dire("recherche quittée : \(contexte.aiguillage.appels > 0)")
        await raccourci("Enregistrer une réunion…")
        dire("enregistrer : \(contexte.seance.etat)")
        menus("pendant le rappel")
        dire("panneaux : \(FenetresInvisibles.ouvertes.filter { $0 is NSPanel }.count)")
    case "fenetres":
        dire("gardées par macOS : \(NSApp.windows.filter(\.isRestorable).count)")
        FenetresInvisibles.ouvertes.forEach { $0.close() }
        await attendre()
        fenetres("après la fermeture")
        // Ce que fait un clic sur l'icône du Dock.
        _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)
        await attendre()
        fenetres("après un clic dans le Dock")
        contexte.aiguillage.ouvrirMiseEnPlace()
        await attendre()
        fenetres("avec la mise en place")
    case "mise-en-place":
        let premiere = dessin()
        await raccourci("Enregistrer une réunion…")
        dire("enregistrer : \(contexte.seance.etat)")
        contexte.catalogue.regler { $0.accueil = 5 }
        FenetresInvisibles.ouvertes.forEach { $0.close() }
        contexte.aiguillage.ouvrirMiseEnPlace()
        await attendre()
        dire("même page : \(dessin() == premiere)")
    case "frappe":
        await raccourci("Réglages…")
        if let champ = FenetresInvisibles.ouvertes.last?.contentView.flatMap(champDeTexte) {
            champ.window?.makeFirstResponder(champ)
            champ.currentEditor()?.insertText("Camille")
        }
    // Depuis une tâche du fil principal, macOS attend une réponse qui ne peut plus venir.
    case "bloque": return NSApp.terminate(nil)
    default: break
    }
    dire("vraiment à l'écran : \(FenetresInvisibles.aLEcran.count)")
    quitter()
}

FenetresInvisibles.installer()
var moyens = Moyens(gestes: FauxGestes())
moyens.reunions = reunions
moyens.modeles = URL.temporaryDirectory.appending(path: "modeles", directoryHint: .isDirectory)
// Aucun moteur à lancer : la préparation du Mac échoue, et rien d'autre n'en dépend ici.
moyens.moteurs = moyens.modeles
moyens.manifeste = ModelesDEssai.manifeste
try ModelesDEssai.poser(dans: moyens.modeles)
moyens.usage = .essai
moyens.enregistreur = EnregistreurDEssai()
moyens.ecoute = EcouteDEssai()
moyens.autorisations = FaussesAutorisations()
moyens.exportateur = FauxExportateur()
moyens.iconeDeBarre = false
moyens.delaiDeSortie = 2
NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { _ in
    Task { @MainActor in await derouler() }
}
NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in print("fin") }
Lancement.ouvrir(moyens)

