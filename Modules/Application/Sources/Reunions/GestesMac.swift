import AppKit
import Noyau
import ServiceManagement

/// Seul fichier où l'application demande à macOS d'ouvrir une adresse : deux pages fixes de Réglages Système, sans aucun texte.
@MainActor final class GestesMac: GestesSysteme {
    func ouvrirReglagesDuMac(_ autorisation: Autorisation) {
        let page = switch autorisation {
        case .micro: "Privacy_Microphone"
        case .sonVisio: "Privacy_AudioCapture"
        }
        if let adresse = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(adresse) }
    }

    var ouvreALaSession: Bool { SMAppService.mainApp.status == .enabled }

    func ouvrirALaSession(_ actif: Bool) throws {
        if actif { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        // macOS peut accepter la demande et garder l'ouverture coupée, si la personne l'a refusée dans Réglages Système.
        guard ouvreALaSession == actif else { throw ErreurReunions.ecritureImpossible }
    }
}
