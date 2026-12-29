import Foundation
import Noyau

/// Place libre sur le disque, comptée en minutes de réunion.
package struct Place: Equatable {
    let octets: Int64

    package init(octets: Int64) { self.octets = octets }

    private var minutes: Int { FormatSon.minutes(octets: octets) }
    var insuffisante: Bool { minutes < Seuils.minutesPourDemarrer }

    /// `nil` quand il n'y a rien à dire.
    var phrase: String? {
        if insuffisante {
            return "Il n'y a plus assez de place pour enregistrer. Libérez au moins \(Self.ecrit(manque)), puis réessayez."
        }
        guard minutes < Seuils.minutesConseillees else { return nil }
        return "Il reste \(Self.ecrit(octets)), soit environ \(minutes / 10 * 10) minutes d'enregistrement."
    }

    /// Arrondi au-dessus, par centaines de Mo : la personne ne revient pas pour quelques Mo.
    private var manque: Int64 {
        let parMinute = Int64(3 * FormatSon.octetsParSeconde * 60), centaine: Int64 = 100_000_000
        return (Int64(Seuils.minutesPourDemarrer) * parMinute - octets) / centaine * centaine + centaine
    }

    private static func ecrit(_ octets: Int64) -> String {
        octets.formatted(.byteCount(style: .file).locale(Locale(identifier: "fr_FR")))
    }
}
