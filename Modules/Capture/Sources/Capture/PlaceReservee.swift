import Foundation
import Noyau
import Synchronization

/// Un mégaoctet gardé jusqu'à la fin de l'enregistrement. Mesuré : sur un disque rempli par un autre programme, macOS refuse de
/// rendre la place réservée des fichiers son et d'écrire la moindre fiche. Supprimer ce fichier d'abord débloque tout.
public final class PlaceReservee: Sendable {
    /// Tenu ouvert : le dossier des réunions a pu être déplacé quand vient le moment de le supprimer.
    private let fichier: Mutex<Int32>

    public init(_ dossier: DossierReunion) {
        let url = Self.url(dossier)
        try? Disque.ecrire(Data(repeating: 1, count: 1 << 20), url)
        fichier = Mutex(open(url.path, O_RDONLY | O_CLOEXEC))
    }

    public func rendre() {
        let fd = fichier.withLock { f in
            defer { f = -1 }
            return f
        }
        var chemin = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fd >= 0 else { return }
        let connu = fcntl(fd, F_GETPATH, &chemin) != -1
        // Fermer d'abord : supprimé encore ouvert, il ne rendrait pas sa place tout de suite.
        close(fd)
        if connu { unlink(chemin) }
    }

    /// Celui qu'un arrêt forcé a laissé.
    static func effacer(_ dossier: DossierReunion) { try? FileManager.default.removeItem(at: url(dossier)) }

    private static func url(_ dossier: DossierReunion) -> URL { dossier.url(.son).appending(path: ".place") }
}
