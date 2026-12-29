import Foundation
import Noyau

/// Dates et nombres tels que la fiche les écrit.
enum Phrases {
    private static let francais = Locale(identifier: "fr_FR")

    /// « Mardi 10 novembre 2026, 14:05, 8 min », comme sur les autres pages de la fenêtre principale.
    static func enTete(_ r: Reunion) -> String {
        let semaine = r.debut.formatted(.dateTime.weekday(.wide).locale(francais))
        return "\(semaine.prefix(1).uppercased())\(semaine.dropFirst()) \(Horaire.jour(r.debut)), \(Horaire.heure(r.debut))"
            + (r.duree > 0 ? ", \(duree(r.duree))" : "")
    }

    /// « 8 min », puis « 1 h 02 » au-delà d'une heure.
    static func duree(_ secondes: Double) -> String {
        let minutes = Int((secondes / 60).rounded())
        if secondes < 60 { return "moins d'une minute" }
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
    }

    /// Le bandeau de la fenêtre principale dit pourquoi et propose de réessayer. Ici, seulement ce que risque ce texte.
    static func enAttente(_ quoi: String) -> String {
        "Vos dernières \(quoi) ne sont pas encore enregistrées. Laissez l'application ouverte."
    }

    static let ecouteADistance = "Une réunion à distance est en cours : ses participants pourraient l'entendre."

    /// « 1 tâche relevée », « 6 tâches relevées ». En français, zéro s'accorde au singulier.
    static func compter(_ n: Int, _ singulier: String, _ pluriel: String) -> String { "\(n) \(n < 2 ? singulier : pluriel)" }

    /// « Personne 1, Personne 2 et Personne 3 »
    static func liste(_ noms: [String]) -> String {
        noms.count < 2 ? noms.first ?? "" : noms.dropLast().joined(separator: ", ") + " et " + noms[noms.count - 1]
    }
}
