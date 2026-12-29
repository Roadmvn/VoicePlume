import AppKit
import EcransSeance
import Export
import Noyau
import SwiftUI

/// Menus de l'application. Cmd F appartient à la fenêtre principale.
struct Menus: Commands {
    let contexte: Contexte
    let avantLaMiseEnPlace: () -> Void
    @Environment(\.openWindow) private var ouvrir

    var body: some Commands {
        // Premier endroit où SwiftUI donne de quoi ouvrir une fenêtre, avant même que l'une d'elles existe.
        let _ = brancher()
        // Services enverrait le texte choisi à d'autres programmes, et il n'y a pas d'aide à ouvrir.
        CommandGroup(replacing: .systemServices) {}
        CommandGroup(replacing: .help) {}
        CommandGroup(replacing: .newItem) { Enregistrer(contexte: contexte) }
        CommandGroup(replacing: .toolbar) { Onglets(contexte: contexte) }
        CommandGroup(replacing: .singleWindowList) { Button(Emplacements.nomAffiche, action: contexte.aiguillage.ouvrirFenetre) }
    }

    private func brancher() {
        contexte.aiguillage.ouvrirFenetre = { montrer(Fenetres.Identifiant.principale) }
        contexte.aiguillage.ouvrirMiseEnPlace = {
            avantLaMiseEnPlace()
            montrer(Fenetres.Identifiant.miseEnPlace)
        }
    }

    /// La demande vient souvent d'un panneau ou de la barre de menus, quand une autre application est au premier plan.
    private func montrer(_ id: String) {
        for f in NSApp.windows where f.identifier?.rawValue == id && f.isMiniaturized { f.deminiaturize(nil) }
        ouvrir(id: id)
        NSApp.activate()
    }
}

private struct Enregistrer: View {
    let contexte: Contexte

    var body: some View {
        // Avant la fin de la mise en place, Cmd N y ramène : ni les règles ni les autorisations ne se contournent.
        Button("Enregistrer une réunion…", action: contexte.terminerLaMiseEnPlace).keyboardShortcut("n").disabled(!possible)
    }

    private var possible: Bool {
        switch contexte.seance.etat {
        case .repos, .proposee: contexte.catalogue.problemes.isDisjoint(with: [.dossierIntrouvable, .modelesManquants, .modelesAbimes, .disquePlein])
        default: false
        }
    }
}

private struct Onglets: View {
    let contexte: Contexte

    var body: some View {
        let onglets: [(String, Onglet, KeyEquivalent)] = [
            ("Résumé", .resume, "1"), ("Tâches", .taches, "2"), ("Transcription", .transcription, "3"), ("Notes privées", .notes, "4"),
        ]
        ForEach(onglets, id: \.1) { nom, onglet, touche in
            Button(nom) { contexte.aiguillage.montrer(onglet) }.keyboardShortcut(touche)
        }
        .disabled(!ficheOuverte)
    }

    /// Un enregistrement en cours, coupé ou refusé a sa propre page, sans onglets.
    private var ficheOuverte: Bool {
        guard let id = contexte.aiguillage.reunion else { return false }
        return contexte.catalogue[id]?.statut == .acceptee && !contexte.catalogue.illisibles.contains(id)
    }
}

/// Ferme les sorties que macOS ajoute lui-même : « Rechercher avec Google », « Traduire », « Partager… », « Signaler un problème »,
/// les outils d'écriture. Seuls les gestes de cette liste restent dans le menu Édition et dans le clic droit d'un texte.
@MainActor final class MenusPropres: NSObject {
    private static let gestes: Set<String> = [
        "undo:", "redo:", "cut:", "copy:", "paste:", "pasteAsPlainText:", "delete:", "selectAll:",
        // Orthographe. « Apprendre » écrirait un nom de personne dans le dictionnaire du Mac, où il survivrait à la réunion.
        "_changeSpellingFromMenu:", "_ignoreSpellingFromMenu:",
    ]
    /// Remplacé par les tests.
    static var copie = ExportateurMac()

    override init() {
        super.init()
        NSWindow.allowsAutomaticWindowTabbing = false
        _ = Self.textes
        // macOS complète le menu Édition après coup, et SwiftUI refait les siens quand un titre ou un état change.
        NotificationCenter.default.addObserver(self, selector: #selector(ajout), name: NSMenu.didAddItemNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(nettoyer), name: NSApplication.didFinishLaunchingNotification, object: nil)
        // SwiftUI n'actualise un menu qu'à son ouverture : un raccourci tapé avant suivrait un état dépassé.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { touche in
            if touche.modifierFlags.contains(.command) {
                for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] { menu.delegate?.menuNeedsUpdate?(menu) }
            }
            return touche
        }
    }

    @objc private func ajout(_ n: Notification) {
        guard let menu = n.object as? NSMenu, let barre = NSApp.mainMenu, menu === barre || menu.supermenu === barre else { return }
        nettoyer()
    }

    @objc private func nettoyer() {
        for titre in NSApp.mainMenu?.items ?? [] {
            guard let menu = titre.submenu else { continue }
            if menu.items.contains(where: { $0.action == #selector(NSText.paste(_:)) }) { Self.garderLesGestes(menu) }
            // « Aide », vide, garderait sa place dans la barre.
            titre.isHidden = menu.items.allSatisfy { $0.isHidden || $0.isSeparatorItem }
        }
    }

    /// Cache le reste au lieu de le retirer : macOS compte encore sur la place de ses propres lignes.
    static func garderLesGestes(_ menu: NSMenu) {
        var separateur: NSMenuItem?
        var vide = true
        for ligne in menu.items {
            if ligne.isSeparatorItem {
                ligne.isHidden = true
                if !vide { separateur = ligne }
            } else if let geste = ligne.action, gestes.contains(NSStringFromSelector(geste)) {
                separateur?.isHidden = false
                (separateur, vide) = (nil, false)
            } else {
                ligne.isHidden = true
            }
        }
    }

    /// Les textes de SwiftUI sont des `NSTextView` privés : seul ce passage commun les atteint tous. Une fois pour toutes.
    private static let textes: Void = {
        for (macOS, notre) in [
            (#selector(NSTextView.willOpenMenu(_:with:)), #selector(NSTextView.ouvrirUnMenuPropre(_:with:))),
            (#selector(NSTextView.quickLook(with:)), #selector(NSTextView.neRienChercher(with:))),
            (#selector(NSTextView.copy(_:)), #selector(NSTextView.copierSurCeMac(_:))),
            (#selector(NSTextView.cut(_:)), #selector(NSTextView.couperSurCeMac(_:))),
        ] {
            guard let ancien = class_getInstanceMethod(NSTextView.self, macOS), let nouveau = class_getInstanceMethod(NSTextView.self, notre)
            else { continue }
            method_exchangeImplementations(ancien, nouveau)
        }
    }()
}

extension NSTextView {
    /// Dernier appel avant l'affichage d'un menu du clic droit, après tous les ajouts de macOS.
    /// Échangée avec `willOpenMenu` : l'appel à elle-même est donc celui de macOS.
    @objc fileprivate func ouvrirUnMenuPropre(_ menu: NSMenu, with evenement: NSEvent) {
        ouvrirUnMenuPropre(menu, with: evenement)
        MenusPropres.garderLesGestes(menu)
    }

    /// Appuyer fort sur un mot ouvrirait sa définition, que macOS peut chercher en ligne.
    @objc fileprivate func neRienChercher(with evenement: NSEvent) {}

    /// Cmd C, le menu Édition et le clic droit passent par le même chemin que le bouton « Copier ». Celui de macOS envoie aussi la
    /// copie vers l'iPhone et les autres Mac de la personne.
    @objc fileprivate func copierSurCeMac(_ demandeur: Any?) {
        let choisis = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        guard !choisis.isEmpty else { return }
        MenusPropres.copie.copier(texte: choisis.map { (string as NSString).substring(with: $0) }.joined(separator: "\n"))
    }

    @objc fileprivate func couperSurCeMac(_ demandeur: Any?) {
        guard isEditable, selectedRange().length > 0 else { return }
        copy(demandeur)
        delete(demandeur)
    }
}

/// Rien à enregistrer ni à régler tant que l'application n'est pas ouverte.
struct MenusDuRefus: Commands {
    var body: some Commands {
        CommandGroup(replacing: .systemServices) {}
        CommandGroup(replacing: .help) {}
        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .toolbar) {}
    }
}
