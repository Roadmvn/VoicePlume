import Foundation

/// Le profil est choisi à la construction. Un fichier manquant ne change jamais le type de livraison.
public enum ProfilLivraison: Sendable, Equatable {
    case essai
    case personnel
    case organisation(Conformite)

    public var conformite: Conformite? {
        if case .organisation(let c) = self { return c }
        return nil
    }

    public static func livre(_ paquet: Bundle = .main) -> ProfilLivraison? {
        let regles = paquet.url(forResource: "conformite", withExtension: "json")
        let notice = paquet.url(forResource: "Notice", withExtension: "txt")
        let mode = paquet.object(forInfoDictionaryKey: "VoicePlumeUsage") as? String
        // Une ressource présente mais illisible est invalide, même si les deux lectures échouent.
        do {
            return try lire(mode, regles: regles.map { try Data(contentsOf: $0) }, notice: notice.map { try Data(contentsOf: $0) })
        } catch { return nil }
    }

    static func lire(_ mode: String?, regles: Data?, notice: Data?) -> ProfilLivraison? {
        switch mode {
        case "personnel" where regles == nil && notice == nil: return .personnel
        case "essai" where regles == nil && notice == nil: return .essai
        case "organisation":
            guard let regles, let c = Conformite.lire(regles), let notice,
                let texte = String(data: notice, encoding: .utf8), !texte.contains("\0"),
                texte.contains(where: { !$0.isWhitespace && !$0.isNewline && $0 != "\u{FEFF}" })
            else { return nil }
            return .organisation(c)
        default: return nil
        }
    }
}

/// Règles d’une organisation, livrées avec sa notice et signées avec l’application.
public struct Conformite: Codable, Sendable, Equatable {
    /// Par exemple « 2027-01-15 ». Affichée dans « À propos ».
    public let version: String
    /// La société qui répond de ces enregistrements.
    public let responsable: String
    /// À qui écrire pour lire ou faire supprimer ses données.
    public let contact: String
    /// Adresse de la notice, pour les participants. Affichée et copiée, jamais ouverte par l'application.
    public let notice: String
    public let joursTranscription: Int
    /// Compte rendu, titre, participants et notes : la réunion entière.
    public let joursReunion: Int

    public init(version: String, responsable: String, contact: String, notice: String, joursTranscription: Int, joursReunion: Int) {
        self.version = version
        self.responsable = responsable
        self.contact = contact
        self.notice = notice
        self.joursTranscription = joursTranscription
        self.joursReunion = joursReunion
    }

    /// Mêmes règles que `Outils/construire.sh`. Le texte part avec la réunion, jamais après elle.
    static func lire(_ donnees: Data) -> Conformite? {
        guard let c = try? JSONDecoder().decode(Conformite.self, from: donnees),
            [c.version, c.responsable, c.contact, c.notice].allSatisfy({
                !$0.allSatisfy(\.isWhitespace) && $0.rangeOfCharacter(from: .controlCharacters) == nil
            }),
            !c.notice.contains(where: \.isWhitespace), let adresse = URLComponents(string: c.notice),
            adresse.scheme?.lowercased() == "https", adresse.host?.isEmpty == false,
            adresse.user == nil, adresse.password == nil,
            1 <= c.joursTranscription, c.joursTranscription <= c.joursReunion, c.joursReunion <= 36_500
        else { return nil }
        return c
    }
}
