import AppKit

/// Les vraies fenêtres existent et se dessinent, sans jamais arriver à l'écran : tout appel qui en montrerait une est seulement noté.
/// À installer avant de lancer l'application.
@MainActor public enum FenetresInvisibles {
    /// Celles que l'application croit à l'écran, dans l'ordre où elle les a montrées.
    public private(set) static var ouvertes: [NSWindow] = []

    public static func installer() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        for (macOS, note) in [
            (#selector(NSWindow.makeKeyAndOrderFront(_:)), #selector(NSWindow.noterAuPremierPlan(_:))),
            (#selector(NSWindow.orderFront(_:)), #selector(NSWindow.noterAuPremierPlan(_:))),
            (#selector(NSWindow.orderFrontRegardless), #selector(NSWindow.noterSansCondition)),
            (#selector(NSWindow.order(_:relativeTo:)), #selector(NSWindow.noter(_:relativeTo:))),
            (#selector(getter: NSWindow.isVisible), #selector(getter: NSWindow.estNotee)),
            // Une fenêtre au premier plan : sinon macOS grise les boutons et les champs.
            (#selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.estNotee)),
            (#selector(getter: NSWindow.isMainWindow), #selector(getter: NSWindow.estNotee)),
        ] {
            guard let ancien = class_getInstanceMethod(NSWindow.self, macOS), let nouveau = class_getInstanceMethod(NSWindow.self, note)
            else { fatalError("fenêtre inconnue de cette version de macOS") }
            method_setImplementation(ancien, method_getImplementation(nouveau))
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { n in
            let fermee = n.object as? NSWindow
            MainActor.assumeIsolated { ouvertes.removeAll { $0 === fermee } }
        }
    }

    /// Ce que le système de fenêtres du Mac montre vraiment. Toujours vide.
    public static var aLEcran: [[String: Any]] {
        let toutes = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return toutes.filter { $0[kCGWindowOwnerPID as String] as? pid_t == getpid() }
    }

    fileprivate static func montrer(_ f: NSWindow) {
        ouvertes.removeAll { $0 === f }
        ouvertes.append(f)
    }

    fileprivate static func cacher(_ f: NSWindow) { ouvertes.removeAll { $0 === f } }
}

extension NSWindow {
    @objc fileprivate func noterAuPremierPlan(_ sender: Any?) { FenetresInvisibles.montrer(self) }
    @objc fileprivate func noterSansCondition() { FenetresInvisibles.montrer(self) }
    @objc fileprivate func noter(_ place: OrderingMode, relativeTo autre: Int) {
        if place == .out { FenetresInvisibles.cacher(self) } else { FenetresInvisibles.montrer(self) }
    }
    @objc fileprivate var estNotee: Bool { FenetresInvisibles.ouvertes.contains { $0 === self } }
}
