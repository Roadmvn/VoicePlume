import AppKit
import SwiftUI

/// Donne une fenêtre active sans rien afficher : sinon macOS n'annonce pas aux champs qu'une frappe est annulée.
private final class ApplicationDEssai: NSApplication {
    var fenetre: NSWindow?
    override var keyWindow: NSWindow? { fenetre }
}

/// Une vue dans une fenêtre jamais affichée. Ses éléments se lisent et se pressent comme le fait VoiceOver. Réservé aux essais.
@MainActor
public struct EcranInvisible {
    public struct Absent: Error {
        let nom: String
    }

    private let fenetre: NSWindow

    public init(_ vue: some View, taille: CGSize = CGSize(width: 820, height: 1400)) {
        // Avant la fenêtre, qui créerait sinon une application ordinaire.
        let application = ApplicationDEssai.shared
        application.setActivationPolicy(.prohibited)
        // L'écran ne se décrit que si un lecteur d'écran le demande.
        _ = application.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
        fenetre = NSWindow(contentRect: CGRect(origin: .zero, size: taille), styleMask: .borderless, backing: .buffered, defer: true)
        (application as? ApplicationDEssai)?.fenetre = fenetre
        fenetre.isReleasedWhenClosed = false
        fenetre.contentView = NSHostingView(rootView: vue)
        fenetre.contentView?.layoutSubtreeIfNeeded()
    }

    public func noms(_ role: NSAccessibility.Role) -> [String] { elements([role.rawValue], dans: racine).map(nom) }

    /// Tout ce qui est écrit, titres compris, dans l'ordre de lecture.
    public var textes: [String] {
        elements([NSAccessibility.Role.staticText.rawValue, "AXHeading"], dans: racine).map { e in
            (e.value(forKey: "accessibilityValue") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? nom(e)
        }
    }

    public func cliquer(_ bouton: String) throws {
        guard let element = elements([NSAccessibility.Role.button.rawValue], dans: racine).first(where: { nom($0) == bouton }) else { throw Absent(nom: bouton) }
        element.perform(#selector(NSAccessibilityElement.accessibilityPerformPress))
    }

    /// Au début du champ qui contient ce texte. Il reste actif, comme après une vraie frappe.
    public func taper(_ frappe: String, dans texte: String) throws {
        func champs(_ vue: NSView) -> [NSTextField] { [vue as? NSTextField].compactMap(\.self) + vue.subviews.flatMap(champs) }
        guard let champ = champs(racine).first(where: { $0.stringValue == texte }), fenetre.makeFirstResponder(champ),
            let editeur = champ.currentEditor() as? NSTextView
        else { throw Absent(nom: texte) }
        editeur.insertText(frappe, replacementRange: NSRange(location: 0, length: 0))
    }

    /// Utilise l'éditeur de texte réel du champ, sans presse-papiers ni événement envoyé à une autre fenêtre.
    public func selectionner(_ morceau: String, dans texte: String, auClavier: Bool = false, ligne: Int = 0) throws {
        func champs(_ vue: NSView) -> [NSTextField] { [vue as? NSTextField].compactMap(\.self) + vue.subviews.flatMap(champs) }
        let identiques = champs(racine).filter { $0.stringValue == texte }.sorted {
            $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY
        }
        guard identiques.indices.contains(ligne) else { throw Absent(nom: texte) }
        let champ = identiques[ligne]
        guard fenetre.makeFirstResponder(champ),
            let editeur = champ.currentEditor() as? NSTextView, let plage = texte.range(of: morceau)
        else { throw Absent(nom: texte) }
        // L'activation sélectionne tout le texte au prochain tour de boucle.
        RunLoop.main.run(until: Date.now + 0.06)
        (NSApp as? ApplicationDEssai)?.fenetre = fenetre
        let zone = NSRange(plage, in: texte)
        if auClavier {
            editeur.setSelectedRange(NSRange(location: zone.location, length: 0))
            for _ in morceau { editeur.moveRightAndModifySelection(nil) }
        } else {
            editeur.setSelectedRange(zone)
        }
        for _ in 0..<4 {
            RunLoop.main.run(until: Date.now + 0.04)
            racine.layoutSubtreeIfNeeded()
        }
        guard editeur.selectedRange() == NSRange(plage, in: texte) else { throw Absent(nom: morceau) }
    }

    /// Comme Édition > Annuler : la commande part de ce qui est actif et remonte jusqu'à la fenêtre.
    public func annuler() { fenetre.firstResponder?.tryToPerform(NSSelectorFromString("undo:"), with: nil) }

    private var racine: NSView { fenetre.contentView! }

    private func elements(_ roles: Set<String>, dans parent: NSObject) -> [NSObject] {
        let enfants = parent.value(forKey: "accessibilityChildren") as? [NSObject] ?? []
        let lui = (parent.value(forKey: "accessibilityRole") as? String).map(roles.contains) == true ? [parent] : []
        return lui + enfants.flatMap { elements(roles, dans: $0) }
    }

    /// Un menu porte son nom dans son titre, les autres éléments dans leur étiquette.
    private func nom(_ element: NSObject) -> String {
        let titre = element.value(forKey: "accessibilityTitle")
        return [element.value(forKey: "accessibilityLabel") as? String, (titre as? NSAttributedString)?.string]
            .compactMap(\.self).first { !$0.isEmpty } ?? ""
    }
}
