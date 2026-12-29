import Dispatch
import Foundation
import Noyau

/// Arrête le programme si le dossier de la réunion est supprimé ou mis à la corbeille à la main. `Disque.ecrire` recrée les dossiers
/// qui manquent : des extraits de voix reviendraient dans un dossier que l'application ne connaît plus.
/// L'application, elle, arrête le moteur avant de supprimer.
func surveiller(_ dossier: DossierReunion, _ dire: @escaping ServiceMoteur.Dire) throws -> any DispatchSourceFileSystemObject {
    let fd = open(dossier.url.path, O_EVTONLY)
    guard fd >= 0 else { throw ErreurReunions.moteur(.interne) }
    let garde = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.delete, .rename], queue: .global())
    garde.setEventHandler {
        dire(.echec(.interrompu))
        _exit(1)
    }
    garde.activate()
    return garde
}
