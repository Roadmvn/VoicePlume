import AppKit
import Doublures
import Export
import Foundation
import Noyau
import SwiftUI
import Testing

@testable import Coquille

/// Le programme entier avec SwiftUI, dans un vrai paquet d'application et sans rien montrer : voir Tests/essai-coquille.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct FenetresTests {
    private let racine = URL.temporaryDirectory.appending(path: "coquille-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var reunions: URL { racine.appending(path: "reunions", directoryHint: .isDirectory) }

    private final class Repere {}

    private struct Resultat {
        let lignes: [String]
        let code: Int32
        let duree: Duration

        func apres(_ debut: String) -> [String] {
            lignes.filter { $0.hasPrefix("\(debut) : ") }.map { String($0.dropFirst(debut.count + 3)) }
        }
    }

    private func lancer(_ parcours: String) async throws -> Resultat {
        let app = racine.appending(path: "Essai.app/Contents", directoryHint: .isDirectory), programme = app.appending(path: "MacOS/essai-coquille")
        try Disque.creerDossier(programme.deletingLastPathComponent())
        let construit = Bundle(for: Repere.self).bundleURL.deletingLastPathComponent().appending(path: "essai-coquille")
        try FileManager.default.copyItem(at: construit, to: programme)
        // Le nom et la langue viennent du paquet, comme dans l'application livrée. LSBackgroundOnly : ni Dock, ni barre de menus.
        let plist: [String: Any] = [
            "CFBundleIdentifier": "local.reunions.essai", "CFBundleName": Emplacements.nomAffiche, "CFBundleExecutable": "essai-coquille",
            "CFBundlePackageType": "APPL", "CFBundleVersion": "0", "CFBundleDevelopmentRegion": "fr", "CFBundleLocalizations": ["fr"],
            "LSBackgroundOnly": true,
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appending(path: "Info.plist"))

        let p = Process(), sortie = Pipe()
        p.executableURL = programme
        p.arguments = ["-AppleLanguages", "(fr)"]
        p.environment = [
            "REUNIONS": reunions.path, "PARCOURS": parcours, "TMPDIR": racine.path + "/", "HOME": racine.path, "CFFIXED_USER_HOME": racine.path,
        ]
        p.standardOutput = sortie
        let debut = ContinuousClock.now
        try p.run()
        let garde = Task {
            try await Task.sleep(for: .seconds(30))
            p.terminate()
        }
        var lignes: [String] = []
        for try await ligne in sortie.fileHandleForReading.bytes.lines { lignes.append(ligne) }
        garde.cancel()
        while p.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        return Resultat(lignes: lignes, code: p.terminationStatus, duree: debut.duration(to: .now))
    }

    /// Une réunion prête, et la mise en place finie sans le son du Mac : seul le micro est obligatoire.
    private func poserUneReunion() throws {
        let dossier = DossierReunion(racine: reunions, id: Exemples.prete.id)
        try dossier.ecrire(Exemples.prete, .reunion)
        try dossier.ecrire(Exemples.transcription, .transcription)
        try dossier.ecrire(Exemples.compteRendu, .compteRendu(version: 1))
        var r = Reglages()
        r.accueil = 5
        try Disque.ecrire(LigneJSON.ecrire(r), reunions.appending(path: "reglages.json"))
    }

    private func ranger() {
        try? FileManager.default.removeItem(at: racine)
        // macOS garde la largeur de la liste avec les préférences de la personne, quel que soit HOME.
        try? FileManager.default.removeItem(at: .libraryDirectory.appending(path: "Preferences/local.reunions.essai.plist"))
    }

    @Test func lesMenusNeProposentQueCeQuiMarche() async throws {
        defer { ranger() }
        try poserUneReunion()
        let r = try await lancer("menus"), lancement = r.apres("menu au lancement")
        #expect(r.code == 0 && r.lignes.last == "fin")
        // Pareil après que SwiftUI a refait ses menus.
        for menus in [lancement, r.apres("menu pendant le rappel")] {
            let titres = menus.reduce(into: [String]()) { t, ligne in
                let titre = String(ligne.prefix { $0 != ">" }.dropLast())
                if t.last != titre { t.append(titre) }
            }
            #expect(titres == ["VoicePlume", "Fichier", "Édition", "Présentation", "Fenêtre"])
            let edition = menus.filter { $0.hasPrefix("Édition") }.compactMap { $0.split(separator: " ").last.map(String.init) }
            #expect(edition == ["undo:", "redo:", "cut:", "copy:", "paste:", "delete:", "selectAll:"])
        }
        // Rien n'est choisi dans la liste : les onglets attendent.
        #expect(r.apres("onglet sans réunion") == ["resume"] && r.apres("onglet") == ["taches"] && r.apres("recherche quittée") == ["true"])
        #expect(r.apres("enregistrer") == ["rappel(suiteDe: nil)"])
        for nom in ["Résumé", "Tâches", "Transcription", "Notes privées"] {
            #expect(lancement.contains { $0.hasPrefix("Présentation > \(nom) gris") })
            #expect(r.apres("menu pendant le rappel").contains { $0.hasPrefix("Présentation > \(nom) actif") })
        }
        #expect(r.apres("panneaux") == ["1"] && r.apres("vraiment à l'écran") == ["0"])
        #expect(r.apres("menu pendant le rappel").contains { $0.hasPrefix("Fichier > Enregistrer une réunion… gris") })
        #expect(!r.lignes.contains { $0.localizedCaseInsensitiveContains("visio") })
    }

    @Test func fermerLaFenetreNArreteRienEtLeDockLaRouvre() async throws {
        defer { ranger() }
        try poserUneReunion()
        let r = try await lancer("fenetres")
        #expect(r.apres("fenetres au lancement") == ["VoicePlume 1100x720"])
        #expect(r.apres("fenetres après la fermeture") == [""])
        #expect(r.apres("fenetres après un clic dans le Dock") == ["VoicePlume 1100x720"])
        #expect(r.apres("fenetres avec la mise en place") == ["VoicePlume 1100x720, Mise en place 560x532"])
        #expect(r.apres("gardées par macOS") == ["0"] && r.apres("vraiment à l'écran") == ["0"])
        #expect(r.code == 0 && r.lignes.last == "fin")
    }

    /// Rouverte plus tard, elle repart de ce qui manque : macOS, lui, garderait la page d'avant.
    @Test func laMiseEnPlaceSOuvreSeuleLaPremiereFois() async throws {
        defer { ranger() }
        let r = try await lancer("mise-en-place")
        #expect(r.apres("fenetres au lancement") == ["Mise en place 560x532"])
        // Cmd N ne contourne ni les règles ni les autorisations.
        #expect(r.apres("enregistrer") == ["repos"])
        #expect(r.apres("même page") == ["false"])
    }

    @Test func uneSecondeCopieLeDitEtSeFerme() async throws {
        defer { ranger() }
        let banc = try Banc(), premiere = try banc.ouvrir(dans: reunions)
        let r = try await lancer("rien")
        #expect(r.apres("fenetres au lancement").first?.hasPrefix("VoicePlume 460x") == true)
        #expect(!r.apres("menu refus").contains { $0.contains("Réglages") || $0.contains("Enregistrer") })
        #expect(r.code == 0 && r.lignes.last == "fin" && premiere.catalogue.problemes.isEmpty)
    }

    /// Un nom tapé dans les réglages, sans touche Retour, juste avant de quitter : macOS ferme les fenêtres après l'arrêt.
    @Test func quitterGardeCeQuiVientDEtreTape() async throws {
        defer { ranger() }
        try poserUneReunion()
        #expect(try await lancer("frappe").code == 0)
        #expect(try LigneJSON.lire(Reglages.self, Data(contentsOf: reunions.appending(path: "reglages.json"))).nom == "Camille")
    }

    /// Un arrêt qui ne répond plus ne retient pas le programme.
    @Test func laSortieAUneLimite() async throws {
        defer { ranger() }
        try poserUneReunion()
        let r = try await lancer("bloque")
        #expect(r.code == 0 && r.duree < .seconds(15) && r.lignes.last != "fin")
    }
}

@MainActor @Suite struct ClicDroitTests {
    private let general = PressePapiersDEssai.remplacerCeluiDuMac()

    @Test func leMenuDUnTexteNeFaitRienSortir() throws {
        _ = MenusPropres()
        let texte = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 40))
        texte.string = "Karim renouvvelle le certificat"
        texte.setSelectedRange(NSRange(location: 0, length: 5))
        let clic = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: CGPoint(x: 8, y: 8), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(texte.menu(for: clic))
        // Ce que macOS y met dépend de la version et des réglages du Mac : il suffit qu'il y ait de quoi retirer.
        let gestes = ["cut:", "copy:", "paste:", "pasteAsPlainText:"]
        #expect(!Set(menu.items.compactMap { $0.action.map(NSStringFromSelector) }).isSubset(of: gestes))
        texte.willOpenMenu(menu, with: clic)
        let apres = menu.items.filter { !$0.isHidden }.map { $0.isSeparatorItem ? "-" : $0.action.map(NSStringFromSelector) ?? "" }
        #expect(apres == gestes)
    }

    /// L'exportateur réserve la copie à ce Mac, ce que prouvent ses propres essais. Ici : rien ne passe à côté de lui, et rien ne
    /// vide le presse-papiers une seconde fois, ce qui lèverait cette réserve.
    @Test func copierEtCouperPassentParNotreExportateur() throws {
        _ = MenusPropres()
        let presse = NSPasteboard(name: .init("copie-\(UUID().uuidString)"))
        MenusPropres.copie = ExportateurMac(pressePapiers: presse)
        defer {
            MenusPropres.copie = ExportateurMac()
            presse.releaseGlobally()
        }
        let texte = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 40))
        texte.string = "Karim renouvelle le certificat"

        var vidages = presse.changeCount
        texte.copy(nil)
        #expect(presse.changeCount == vidages)

        texte.setSelectedRange(NSRange(location: 0, length: 5))
        texte.copy(nil)
        #expect(presse.string(forType: .string) == "Karim" && presse.changeCount == vidages + 1)

        vidages = presse.changeCount
        texte.setSelectedRange(NSRange(location: 6, length: 11))
        texte.isEditable = false
        texte.cut(nil)
        #expect(presse.changeCount == vidages)
        texte.isEditable = true
        texte.cut(nil)
        #expect(presse.string(forType: .string) == "renouvelle " && presse.changeCount == vidages + 1)
        #expect(texte.string == "Karim le certificat")
        texte.cut(nil)
        #expect(texte.string == "Karim le certificat" && presse.changeCount == vidages + 1)
    }

    /// Chaque sorte de texte de SwiftUI a son propre éditeur : tous doivent copier par notre chemin, sans passer par celui de macOS.
    @Test func tousLesTextesDeSwiftUICopientParNotreChemin() throws {
        _ = MenusPropres()
        let presse = NSPasteboard(name: .init("copie-\(UUID().uuidString)"))
        MenusPropres.copie = ExportateurMac(pressePapiers: presse)
        defer {
            MenusPropres.copie = ExportateurMac()
            presse.releaseGlobally()
        }
        let fenetre = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
        fenetre.isReleasedWhenClosed = false
        fenetre.contentView = NSHostingView(rootView: VStack {
            Text("Bonjour Karim").textSelection(.enabled)
            TextField("", text: .constant("Sophie"))
            TextField("", text: .constant("Antoine"), axis: .vertical)
            TextEditor(text: .constant("Notes"))
        })
        fenetre.contentView?.layoutSubtreeIfNeeded()
        func textes(_ v: NSView) -> [NSView] { (v is NSTextView || v is NSTextField ? [v] : []) + v.subviews.flatMap(textes) }
        for (texte, attendu) in zip(textes(try #require(fenetre.contentView)), ["Bonjour Karim", "Sophie", "Antoine", "Notes"]) {
            fenetre.makeFirstResponder(texte)
            (texte as? NSTextField)?.selectText(nil)
            let editeur = try #require(fenetre.firstResponder as? NSTextView), avant = general.changeCount
            editeur.selectAll(nil)
            #expect(NSApplication.shared.sendAction(#selector(NSText.copy(_:)), to: editeur, from: nil))
            #expect(presse.string(forType: .string) == attendu && general.changeCount == avant)
        }
    }

    /// « Apprendre l'orthographe » garderait le nom d'une personne dans le dictionnaire du Mac.
    @Test func lesSuggestionsDOrthographeRestentSansRienApprendre() {
        let menu = NSMenu()
        for geste in [
            "_changeSpellingFromMenu:", "_invokeProofreadingFeedbackReportConcern:", "", "_ignoreSpellingFromMenu:",
            "_learnSpellingFromMenu:", "", "_rvMenuItemAction", "", "copy:", "",
        ] {
            menu.addItem(geste.isEmpty ? .separator() : NSMenuItem(title: geste, action: Selector(geste), keyEquivalent: ""))
        }
        MenusPropres.garderLesGestes(menu)
        #expect(menu.items.map(\.isHidden) == [false, true, false, false, true, true, true, false, false, true])
    }
}

/// Tient lieu de presse-papiers du Mac dans ce programme de test : une copie qui nous échapperait ne remplace pas celle de la personne.
@MainActor private enum PressePapiersDEssai {
    private static let faux = NSPasteboard(name: .init("general-\(UUID().uuidString)"))
    private static let echange: Void = {
        let rendre: @convention(block) (AnyObject) -> NSPasteboard = { [faux] _ in faux }
        if let m = class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general)) {
            method_setImplementation(m, imp_implementationWithBlock(rendre))
        }
    }()

    static func remplacerCeluiDuMac() -> NSPasteboard {
        _ = echange
        precondition(NSPasteboard.general === faux)
        return faux
    }
}
