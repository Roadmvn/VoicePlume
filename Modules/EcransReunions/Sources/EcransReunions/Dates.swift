import Foundation
import Noyau

/// Dates et durées telles que la liste et les messages les écrivent.
enum Dates {
    private static let francais = Locale(identifier: "fr_FR")
    private static var calendrier: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = francais
        c.firstWeekday = 2
        return c
    }

    /// « Samedi 26 décembre 2026 », comme dans la fiche.
    static func entiere(_ date: Date) -> String {
        let semaine = date.formatted(.dateTime.weekday(.wide).locale(francais))
        return "\(semaine.prefix(1).uppercased())\(semaine.dropFirst()) \(Horaire.jour(date))"
    }

    /// « 48 min », « 1 h 02 ». Mêmes mots et même arrondi que dans la fiche : les deux se lisent côte à côte.
    static func duree(_ secondes: Double) -> String {
        if secondes < 60 { return "moins d'une minute" }
        let minutes = Int((secondes / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
    }

    /// Titre du groupe : « Aujourd'hui », « Hier », « Cette semaine », puis « Novembre 2026 ».
    static func groupe(_ date: Date, maintenant: Date) -> String {
        let c = calendrier
        if c.isDate(date, inSameDayAs: maintenant) { return "Aujourd'hui" }
        if let hier = c.date(byAdding: .day, value: -1, to: maintenant), c.isDate(date, inSameDayAs: hier) { return "Hier" }
        if c.isDate(date, equalTo: maintenant, toGranularity: .weekOfYear) { return "Cette semaine" }
        let mois = date.formatted(.dateTime.month(.wide).year().locale(francais))
        return mois.prefix(1).uppercased() + mois.dropFirst()
    }

    /// Une minute commencée compte entière : mieux vaut finir plus tôt qu'annoncé.
    static func reste(_ secondes: Double) -> String {
        let minutes = Int((secondes / 60).rounded(.up))
        return minutes > 1 ? "Encore \(minutes) minutes environ" : "Encore moins d'une minute"
    }
}
