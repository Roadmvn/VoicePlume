import Foundation
import Noyau

struct ErreurEssai: Error { let raison: String }

struct Options {
    static let usage = """
        essai chaine <réunion d'essai> --modeles <dossier> --manifeste <fichier> --programmes <dossier> --sortie <dossier> [--garder]
        essai coupures <réunion d'essai> (mêmes options)
        essai questions <fichier de questions> (mêmes options) [--sons <dossier>]
          --programmes   essai et les moteurs, posés par Modules/Essai/preparer.sh. Sans moteur-texte : arrêt à la transcription.
          --reference    résultats à ne pas dégrader, Modules/Essai/reference.json par défaut
          --garder       ce résultat devient la référence de cette réunion
          --noter        programme de notation, Essais/noter.py par défaut
        """

    let sujet: URL
    let modeles: URL
    let programmes: URL
    let sortie: URL
    let sons: URL
    let noter: URL
    let reference: URL
    let garder: Bool
    /// Sans modèle de rédaction quand moteur-texte n'est pas là, comme une application construite sans lui.
    let manifeste: ManifesteModeles

    init(_ arguments: [String]) throws {
        var valeurs: [String: String] = [:], libres: [String] = [], garder = false
        var reste = arguments[...]
        while let a = reste.popFirst() {
            if a == "--garder" { garder = true; continue }
            guard a.hasPrefix("--") else { libres.append(a); continue }
            guard let valeur = reste.popFirst() else { throw ErreurEssai(raison: "\(a) attend une valeur") }
            valeurs[a] = valeur
        }
        func lire(_ nom: String, _ defaut: String? = nil) throws -> URL {
            guard let chemin = valeurs.removeValue(forKey: nom) ?? defaut else { throw ErreurEssai(raison: "\(nom) manque") }
            return URL(filePath: chemin)
        }
        guard libres.count == 1 else { throw ErreurEssai(raison: Self.usage) }
        sujet = URL(filePath: libres[0])
        (modeles, programmes, sortie) = (try lire("--modeles"), try lire("--programmes"), try lire("--sortie"))
        (sons, noter) = (try lire("--sons", "Essais/sons"), try lire("--noter", "Essais/noter.py"))
        reference = try lire("--reference", "Modules/Essai/reference.json")
        self.garder = garder
        let livre = try ManifesteModeles.lire(try lire("--manifeste"))
        let redige = FileManager.default.fileExists(atPath: programmes.appending(path: Programme.texte.rawValue).path)
        manifeste = ManifesteModeles(
            version: livre.version, transcription: livre.transcription, voix: livre.voix, redactions: redige ? livre.redactions : [],
            fichiers: livre.fichiers)
        if let inconnue = valeurs.keys.first { throw ErreurEssai(raison: "option inconnue : \(inconnue)") }
    }
}
