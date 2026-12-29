import AVFoundation
import CoreAudio
import Foundation
import Noyau

/// Un appareil ouvert, qui dépose son son dans un anneau.
package protocol Ouverture: AnyObject, Sendable {
    /// Immédiat, sans CoreAudio. Faux si un rappel n'a pas fini à temps : à refaire avant d'ouvrir un autre appareil.
    func couper() -> Bool
    /// Rend l'appareil au Mac. Peut bloquer.
    func rendre()
}

/// Tout ce que ce module demande au Mac. Les tests le remplacent : ils n'ouvrent ni micro ni son.
package protocol Materiel: Sendable {
    func microAutorise() async -> Bool
    func micros() -> [Signature]
    func micro(uid: String) -> Signature?
    func parDefaut(entree: Bool) -> Signature?
    /// Applications qui utilisent le micro ou jouent du son en ce moment, sauf la nôtre.
    func usages() -> [Usage]
    /// Le micro qu'une application utilise vraiment, souvent différent de celui du Mac.
    func micro(de usage: Usage) -> Signature?
    /// Peut bloquer, et affiche les demandes de macOS la première fois.
    func ouvrir(_ piste: Piste, _ s: Signature, vers anneau: Anneau) throws -> any Ouverture
    func horloge() -> Horloge
}

struct MaterielMac: Materiel {
    /// Demande l'accès si macOS ne l'a encore jamais fait, sinon répond tout de suite.
    func microAutorise() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
    func micros() -> [Signature] { HAL.micros() }
    func micro(uid: String) -> Signature? { HAL.appareil(uid: uid).flatMap { Signature($0, entree: true) } }
    func parDefaut(entree: Bool) -> Signature? { .parDefaut(entree: entree) }

    func usages() -> [Usage] { Usage.duMac() }

    func micro(de usage: Usage) -> Signature? {
        HAL.liste(usage.objet, kAudioProcessPropertyDevices, portee: kAudioObjectPropertyScopeInput).lazy
            .filter { !HAL.estAgrege($0) }
            .compactMap { Signature($0, entree: true) }.first
    }

    func ouvrir(_ piste: Piste, _ s: Signature, vers anneau: Anneau) throws -> any Ouverture {
        switch piste {
        case .moi: try Appareil.micro(s, vers: anneau)
        case .autres: try Appareil.sonDuMac(sortie: s, vers: anneau)
        }
    }

    func horloge() -> Horloge { .maintenant }
}
