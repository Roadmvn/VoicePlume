import Foundation
import Noyau
import Observation

/// Mise en place : où en est la personne, et les deux essais qui prouvent que le son arrive. Seul le micro est obligatoire.
@MainActor @Observable
package final class Accueil {
    package enum Page: Int, CaseIterable {
        case bienvenue = 1, regles, micro, visio, pret
    }

    package enum Essai: Equatable {
        case aFaire, enCours, recu, nonRecu
    }

    /// Une case de la barre sur huit : au-dessus du bruit d'une pièce calme.
    private static let niveauEntendu: Float = 0.125

    package private(set) var page: Page
    package private(set) var etatMicro: EtatMicro
    package private(set) var demandeEnCours = false
    /// Dernière vérification du micro qui n'a rien changé.
    package private(set) var verifieLe: Date?
    package private(set) var niveau: Float = 0
    package private(set) var entendu = false
    package private(set) var rienEntendu = false
    package private(set) var essai: Essai
    /// L'essai avait réussi avec une version plus ancienne de l'application ou de macOS.
    package let accesPerdu: Bool
    /// Montre l'état réel du Mac, jamais une intention.
    package var ouvrirALaSession: Bool
    package private(set) var ouvertureRefusee = false

    private let contexte: Contexte
    private let patience: Duration

    /// `patience` : temps laissé à la personne pour parler avant de lui proposer un autre micro.
    package init(_ contexte: Contexte, patience: Duration = .seconds(8)) {
        self.contexte = contexte
        self.patience = patience
        let suivante = Page(rawValue: max(0, contexte.catalogue.reglages.accueil) + 1) ?? .pret
        // Au-delà, l'accès au micro a pu se perdre depuis.
        page = suivante.rawValue > Page.micro.rawValue && Self.microAAutoriser(contexte) ? .micro : suivante
        etatMicro = contexte.autorisations.micro()
        essai = contexte.catalogue.sonDuMacRecu ? .recu : .aFaire
        ouvrirALaSession = contexte.gestes.ouvreALaSession
        accesPerdu = contexte.catalogue.reglages.essaiVisio.map { $0.recu && !$0.aJour } ?? false
    }

    // MARK: Autorisations

    /// Seule autorisation sans laquelle rien ne s'enregistre. Un micro absent n'en est pas une : le rappel le dit lui-même.
    package static func microAAutoriser(_ contexte: Contexte) -> Bool {
        switch contexte.autorisations.micro() {
        case .jamaisDemande, .refuse: true
        case .autorise, .absent: false
        }
    }

    // MARK: Pages

    /// Sinon, l'action à faire est dans la page : aucun bouton « Continuer ».
    package func finie(_ page: Page) -> Bool {
        switch page {
        case .bienvenue, .regles: true
        case .micro: etatMicro == .autorise && entendu
        case .visio: essai == .recu
        case .pret: contexte.atelier.mac == .pret
        }
    }

    package func avancer() {
        contexte.catalogue.regler { $0.accueil = max($0.accueil, page.rawValue) }
        if let suivante = Page(rawValue: page.rawValue + 1) { page = suivante }
    }

    package func reculer() {
        if let precedente = Page(rawValue: page.rawValue - 1) { page = precedente }
    }

    /// « Ouvrir mes réunions ». Faux si le Mac a refusé l'ouverture automatique : la case reprend l'état réel, et le clic suivant termine.
    package func terminer() -> Bool {
        do {
            if ouvrirALaSession != contexte.gestes.ouvreALaSession { try contexte.gestes.ouvrirALaSession(ouvrirALaSession) }
        } catch {
            (ouvrirALaSession, ouvertureRefusee) = (contexte.gestes.ouvreALaSession, true)
            return false
        }
        avancer()
        return true
    }

    // MARK: Micro

    package func demanderLeMicro() async {
        demandeEnCours = true
        etatMicro = await contexte.autorisations.demanderMicro()
        demandeEnCours = false
    }

    package func verifierLeMicro() {
        let avant = etatMicro
        etatMicro = contexte.autorisations.micro()
        verifieLe = etatMicro == avant ? .now : nil
    }

    /// Suit le niveau tant que la page est ouverte. Rien n'est écrit.
    package func ecouterLeMicro() async {
        (niveau, entendu, rienEntendu) = (0, false, false)
        let minuterie = Task { [patience] in
            try await Task.sleep(for: patience)
            rienEntendu = !entendu
        }
        defer { minuterie.cancel() }
        for await n in contexte.autorisations.ecouter(contexte.catalogue.reglages.micro) {
            niveau = n
            if n >= Self.niveauEntendu { (entendu, rienEntendu) = (true, false) }
        }
    }

    // MARK: Son du Mac

    package func essayerLaVisio() async {
        guard essai != .enCours else { return }
        (essai, niveau) = (.enCours, 0)
        let recu = await contexte.autorisations.essayerVisio { n in Task { @MainActor [weak self] in self?.niveau = n } }
        contexte.catalogue.noterLEssai(recu: recu)
        essai = recu ? .recu : .nonRecu
    }
}
