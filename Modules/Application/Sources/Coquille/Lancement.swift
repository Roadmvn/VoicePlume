import AppKit
import EcransSeance
import Noyau
import SwiftUI

/// Ouvre l'application, ou dit pourquoi elle ne peut pas s'ouvrir.
@MainActor public enum Lancement {
    /// SwiftUI crée lui-même les deux types ci-dessous : ce qu'ils montrent les attend ici.
    public private(set) static var application: Application?
    fileprivate static var refus: Refus?

    public static func ouvrir(_ moyens: Moyens) {
        do {
            application = try Application(moyens)
            if moyens.iconeDeBarre { ApplicationOuverte.main() } else { ApplicationSansIcone.main() }
        } catch {
            refus = Refus(error, octetsLibres: Machine.octetsLibres(.homeDirectory))
            ApplicationRefusee.main()
        }
    }
}

private struct ApplicationOuverte: App {
    private let application = Lancement.application!
    @NSApplicationDelegateAdaptor private var delegue: Delegue

    var body: some Scene {
        Fenetres(contexte: application.contexte)
        MenuBarExtra { MenuDeBarre(application.contexte) } label: { IconeDeBarre(application.contexte) }
    }
}

/// Pour les essais. Cacher l'icône ne suffit pas : macOS l'inscrit quand même dans les préférences de la personne.
private struct ApplicationSansIcone: App {
    private let application = Lancement.application!
    @NSApplicationDelegateAdaptor private var delegue: Delegue

    var body: some Scene { Fenetres(contexte: application.contexte) }
}

private struct ApplicationRefusee: App {
    private let refus = Lancement.refus!
    @NSApplicationDelegateAdaptor private var delegue: DelegueDuRefus

    var body: some Scene {
        Window(Emplacements.nomAffiche, id: "refus") { PageDeRefus(refus: refus) }
            .windowResizability(.contentSize)
            .restorationBehavior(.disabled)
            .commands { MenusDuRefus() }
    }
}

/// Fermer la fenêtre quitte : il n'y a rien d'autre à faire ici.
@MainActor private final class DelegueDuRefus: NSObject, NSApplicationDelegate {
    private let menus = MenusPropres()

    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.activate() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Le cycle de vie de l'application ouverte.
@MainActor final class Delegue: NSObject, NSApplicationDelegate {
    private let application = Lancement.application!
    private var panneaux: PanneauxDeSeance?
    private let menus = MenusPropres()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let contexte = application.contexte
        application.purger()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(reveil), name: NSWorkspace.didWakeNotification, object: nil)
        panneaux = PanneauxDeSeance(contexte)
        let avecLaSession = NSAppleEventManager.shared().currentAppleEvent?.ouvreAvecLaSession ?? false
        if PremierLancement.estAFaire(contexte) {
            contexte.aiguillage.ouvrirMiseEnPlace()
        } else if !avecLaSession || application.attendUneReponse {
            contexte.aiguillage.ouvrirFenetre()
        }
    }

    @objc private func reveil() { application.purgerSiBesoin() }

    /// Clic sur l'icône du Dock. Les panneaux d'un enregistrement ne comptent pas comme une fenêtre ouverte.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !sender.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { application.contexte.aiguillage.ouvrirFenetre() }
        return false
    }

    /// Une visio peut commencer et la préparation continue : seule « Quitter » arrête l'application.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let parLeMac = NSAppleEventManager.shared().currentAppleEvent?.fermeLeMac ?? false
        if !parLeMac, let question = application.questionDeSortie {
            sender.activate()
            guard question.fenetre.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        // Hors du fil principal : c'est peut-être lui qui ne répond plus. Le son déjà écrit reste lisible.
        DispatchQueue.global().asyncAfter(deadline: .now() + application.delaiDeSortie) { _exit(0) }
        Task {
            await application.arreter()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
