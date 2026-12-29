import AppKit
import Noyau

/// Les deux seuls gestes faits sur le presse-papiers du Mac. Un essai lit ici l'option donnée : macOS ne la rend pas.
@MainActor public protocol PressePapiers {
    @discardableResult func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int
    @discardableResult func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool
}

extension NSPasteboard: PressePapiers {}

@MainActor public final class ExportateurMac: Exportateur {
    private let pressePapiers: any PressePapiers

    public init(pressePapiers: any PressePapiers = NSPasteboard.general) { self.pressePapiers = pressePapiers }

    public func word(_ document: DocumentReunion, _ contenu: Contenu) throws -> Data {
        let texte = Mise(document, contenu).texte
        return try texte.data(
            from: NSRange(location: 0, length: texte.length),
            documentAttributes: [
                .documentType: NSAttributedString.DocumentType.officeOpenXML,
                .title: document.reunion.titre,
                .keywords: contenu == .notes ? [] : TextesConformite.motsCles,
                // Sans cela, macOS peut y mettre le nom du compte.
                .author: "",
            ])
    }

    /// Sans l'extension. Aucun caractère refusé par macOS, Windows ou un dossier partagé.
    public func nomDeFichier(_ reunion: Reunion) -> String {
        let jour = reunion.debut.formatted(
            Date.VerbatimFormatStyle(
                format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        var titre = reunion.titre.replacing(/(\d):(\d)/) { "\($0.output.1)h\($0.output.2)" }
            .replacing(/[\/\\:|]/, with: "-").replacing(/[*?"<>\p{Cc}]/, with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // macOS refuse un nom de plus de 255 octets, date et extension comprises.
        while titre.utf8.count > 200 { titre.removeLast() }
        titre = titre.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return "\(jour) \(titre.isEmpty ? "Réunion" : titre)"
    }

    public func copier(_ document: DocumentReunion, _ contenu: Contenu) { copier(Mise(document, contenu).texte) }

    public func copier(texte: String) { copier(texte as NSString) }

    private func copier(_ objet: any NSPasteboardWriting) {
        // Sans cette option, la copie partirait aussi vers l'iPhone et les autres Mac de la personne.
        pressePapiers.prepareForNewContents(with: .currentHostOnly)
        pressePapiers.writeObjects([objet])
    }

    public func sortDuMac(_ dossier: URL) -> Bool {
        // « OneDrive - Société » est un raccourci vers Library/CloudStorage.
        let vrai = dossier.resolvingSymlinksInPath()
        let parties = vrai.pathComponents
        return zip(parties, parties.dropFirst()).contains { $0 == "Library" && ["Mobile Documents", "CloudStorage"].contains($1) }
            // Bureau et Documents gardent leur chemin habituel quand iCloud les copie.
            || FileManager.default.isUbiquitousItem(at: vrai) || Self.estAilleurs(vrai)
    }

    /// Partage réseau, clé, disque externe ou image disque : macOS ne dit « interne » que d'un disque du Mac.
    private static func estAilleurs(_ dossier: URL) -> Bool {
        guard let volume = try? dossier.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey]) else { return false }
        return volume.volumeIsLocal != true || volume.volumeIsInternal != true
    }
}
