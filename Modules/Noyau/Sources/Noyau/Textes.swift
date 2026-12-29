import Foundation

/// Textes à faire valider par la conformité, au même endroit. Les durées viennent du code qui supprime.
public enum TextesConformite {
    /// À lire à voix haute ou à envoyer. Collé dans une discussion en ligne, il sert aussi aux personnes qui arrivent ensuite.
    public static func messageAuxParticipants(_ c: Conformite?) -> String {
        var phrases = [
            "Cette réunion est enregistrée puis transcrite pour rédiger le compte rendu.",
            "Tout se fait sur mon ordinateur, sans service en ligne.",
            "Le son est supprimé une fois le texte contrôlé, sauf un court extrait par voix, gardé le temps de noter les noms.",
            "Le son et ces extraits sont supprimés au plus tard \(Seuils.joursSon) jours après la réunion. Si l'application qui les a "
                + "enregistrés est fermée ce jour-là, ils le sont à sa prochaine ouverture.",
        ]
        if let c {
            phrases += [
                "Le texte est gardé \(c.joursTranscription) jours et le compte rendu \(c.joursReunion) jours.",
                "Responsable : \(c.responsable). Pour vos droits : \(c.contact).",
            ]
        }
        if c == nil { phrases.append("Je conserve la transcription et le compte rendu jusqu’à leur suppression manuelle.") }
        phrases.append("Vous pouvez refuser maintenant ou à tout moment : dites-le.")
        // En dernier : un point ou un mot collé à l'adresse la rendrait fausse dans une discussion en ligne.
        if let c { phrases.append("Notice : \(c.notice)") }
        return phrases.joined(separator: " ")
    }

    public static let reunionsExclues = [
        "Comité social et économique (CSE)",
        "Entretien RH ou disciplinaire",
        "Échange avec un avocat",
        "Discussion pouvant mener à un ordre ou à une transaction",
    ]
    /// Les mêmes en une phrase, pour le rappel.
    public static let nEnregistrezPas =
        "N'enregistrez pas : " + reunionsExclues.map { $0.prefix(1).lowercased() + $0.dropFirst() }.joined(separator: ", ") + "."

    /// Ce que l'application garantit. Ne pas écrire « rien ne sort de ce Mac » : une copie ou un export peut en sortir.
    public static let promesse = "Tout se fait sur ce Mac. L'application n'a pas accès au réseau."
    public static let limite = "Un document copié ou exporté peut, lui, quitter ce Mac."
    /// Aucune suppression ne passe quand rien ne tourne : à dire partout où une date limite est promise.
    public static let applicationFermee = "Si l'application reste fermée, les suppressions attendent sa prochaine ouverture."
    /// Pour une page qui n'a pas encore dit ce qui est supprimé.
    public static let sansOuverture = "Le son d'une réunion est supprimé au plus tard après \(Seuils.joursSon) jours. \(applicationFermee)"
    public static let miseAuPoint = "Version d’essai. Utilisez uniquement des réunions fictives."
    public static let personnel = "Usage personnel sur ce Mac"
    public static let conservationLocale = "La transcription, le compte rendu et les notes restent sur ce Mac jusqu’à leur suppression manuelle."

    public static let compteRenduDepasse =
        "La transcription a changé. Vérifiez le compte rendu et les tâches avant de les partager."

    /// Mention portée par tout document qui contient le compte rendu ou ses tâches.
    public static func mention(reluLe: Date?, par nom: String) -> String {
        guard let reluLe else { return "Brouillon non relu. Rédigé avec une IA sur l'ordinateur de l'organisateur." }
        return "Compte rendu rédigé avec une IA sur l'ordinateur de l'organisateur, relu par \(nom) le \(Horaire.jour(reluLe))."
    }

    /// Mention portée par toute transcription : relire le compte rendu ne la contrôle pas.
    public static let mentionDeTranscription =
        "Transcription faite par une IA sur l'ordinateur de l'organisateur. Des erreurs sont possibles."

    /// À écrire dans les propriétés du document Word, pour qu'un logiciel reconnaisse aussi un texte rédigé par une IA.
    public static let motsCles = ["contenu généré par IA", "ai-generated"]
}

public enum Horaire {
    private static let francais = Locale(identifier: "fr_FR")

    /// « 03:12 », puis « 1:02:14 » au-delà d'une heure.
    public static func instant(_ secondes: Double) -> String {
        let s = Int(max(0, secondes))
        return s < 3600
            ? String(format: "%02d:%02d", s / 60, s % 60)
            : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    /// « 3 minutes 12 secondes », « 1 heure 2 minutes 14 secondes ». VoiceOver lirait « 03:12 » chiffre par chiffre.
    public static func dit(_ secondes: Double) -> String {
        let s = Int(max(0, secondes))
        let parts = [(s / 3600, "heure"), (s / 60 % 60, "minute"), (s % 60, "seconde")].filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)\($0.0 > 1 ? "s" : "")" }
        return parts.isEmpty ? "0 seconde" : parts.joined(separator: " ")
    }

    /// « 26 décembre », « 1er décembre »
    public static func jourEtMois(_ date: Date) -> String {
        let jour = Calendar(identifier: .gregorian).component(.day, from: date)
        return "\(jour == 1 ? "1er" : "\(jour)") \(date.formatted(.dateTime.month(.wide).locale(francais)))"
    }

    /// « 26 décembre 2026 »
    public static func jour(_ date: Date) -> String {
        "\(jourEtMois(date)) \(Calendar(identifier: .gregorian).component(.year, from: date))"
    }

    /// « 14:05 »
    public static func heure(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(francais))
    }

    /// « 26 décembre à 15:20 »
    public static func moment(_ date: Date) -> String { "\(jourEtMois(date)) à \(heure(date))" }

    /// « Vérifié à 14:05 : rien n'a changé. »
    public static func rienNAChange(_ date: Date) -> String { "Vérifié à \(heure(date)) : rien n'a changé." }

    /// « Les 32 premières minutes sont gardées. »
    public static func minutesGardees(_ secondes: Double) -> String {
        switch Int(secondes / 60) {
        case 0: "Moins d'une minute a été gardée."
        case 1: "La première minute est gardée."
        case let minutes: "Les \(minutes) premières minutes sont gardées."
        }
    }

    /// « Réunion du 26 décembre, 14:05 »
    public static func titreParDefaut(_ date: Date) -> String {
        "Réunion du \(jourEtMois(date)), \(heure(date))"
    }
}

extension Reunion {
    /// Ce que devient le son, dit de la même façon sur toutes les pages. `redige` : un compte rendu est écrit ou attendu.
    /// `nil` : rien à dire, ou un son qui résiste, annoncé par le bandeau de la fenêtre.
    public func sonEnMots(_ presence: Presence, redige: Bool) -> String? {
        let limite = Horaire.jourEtMois(sonAuPlusTard)
        if presence.son {
            guard sonInutileLe == nil else { return nil }
            return redige
                ? "Le son est gardé jusqu'à votre relecture, au plus tard le \(limite)."
                : "Le son est gardé jusqu'au \(limite) au plus tard. Vous pouvez le supprimer dès que la transcription vous convient."
        }
        guard let sonSupprimeLe else { return nil }
        return "Le son a été supprimé le \(Horaire.moment(sonSupprimeLe))."
            + (presence.extraits ? " Un court extrait par voix est gardé pour noter les noms, au plus tard jusqu'au \(limite)." : "")
    }

    /// Le son est parti avant d'être transcrit : la date limite est passée, ou il ne se lisait pas. `nil` : ce n'est pas le cas.
    /// Le contrôle distingue une transcription supprimée ensuite : il reste dans la fiche.
    public func sonPerdu(_ presence: Presence) -> String? {
        guard let sonSupprimeLe, controle == nil, !presence.son, !presence.transcription, presence.versions.isEmpty else { return nil }
        return "Le son a été supprimé le \(Horaire.moment(sonSupprimeLe)), avant d'être transcrit. Vos notes privées sont gardées."
    }
}
