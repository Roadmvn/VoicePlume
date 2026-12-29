import Doublures
import Foundation
import Noyau
import Synchronization

/// Note ce qu'on lui demande et ne signale que ce qu'on lui dicte. N'ouvre aucun appareil.
package final class EnregistreurTemoin: Enregistreur {
    package struct Demarrage: Equatable, Sendable {
        package let prise: Int
        package let micro: Micro?
        package let visio: String?
        package let sonDuMac: Bool

        package init(prise: Int, micro: Micro?, visio: String?, sonDuMac: Bool = true) {
            self.prise = prise
            self.micro = micro
            self.visio = visio
            self.sonDuMac = sonDuMac
        }
    }

    private struct Etat {
        var suite: AsyncStream<EvenementCapture>.Continuation?
        var demarrages: [Demarrage] = []
        var arrets = 0
        var relances: [Piste] = []
        var niveaux = Niveaux(moi: 0.6, autres: 0.4, duree: 3734)
        var branches = [Micro(id: "interne", nom: "Micro du MacBook Air"), Micro(id: "casque", nom: "Casque")]
        var erreur: ErreurReunions?
        var laisseUnFichier = false
        var arretRetenu = false
        var retenue: CheckedContinuation<Void, Never>?
    }

    private let etat = Mutex(Etat())

    package init() {}

    package var demarrages: [Demarrage] { etat.withLock { $0.demarrages } }
    package var arrets: Int { etat.withLock { $0.arrets } }
    package var relances: [Piste] { etat.withLock { $0.relances } }
    package func signaler(_ evenement: EvenementCapture) { etat.withLock { _ = $0.suite?.yield(evenement) } }
    package func regler(_ niveaux: Niveaux) { etat.withLock { $0.niveaux = niveaux } }
    package func brancher(_ micros: [Micro]) { etat.withLock { $0.branches = micros } }
    package func refuserDeDemarrer(_ erreur: ErreurReunions?) { etat.withLock { $0.erreur = erreur } }
    package func laisserUnFichier() { etat.withLock { $0.laisseUnFichier = true } }
    /// Le flux s'arrête sans prévenir, comme si l'enregistreur était mort.
    package func disparaitre() { etat.withLock { $0.suite?.finish() } }

    /// L'arrêt ne rend la main qu'après `lacher()`.
    package func retenirLArret() { etat.withLock { $0.arretRetenu = true } }

    package func lacher() {
        etat.withLock { e in
            e.arretRetenu = false
            e.retenue?.resume()
            e.retenue = nil
        }
    }

    package func micros() -> [Micro] { etat.withLock { $0.branches } }

    package func demarrer(
        dans dossier: DossierReunion, prise: Int, micro: Micro?, visio: String?, sonDuMac: Bool
    ) async throws -> AsyncStream<EvenementCapture> {
        let (flux, suite) = AsyncStream<EvenementCapture>.makeStream()
        let (erreur, fichier) = etat.withLock { e in
            e.demarrages.append(Demarrage(prise: prise, micro: micro, visio: visio, sonDuMac: sonDuMac))
            e.suite = suite
            return (e.erreur, e.laisseUnFichier)
        }
        if fichier { try Disque.ecrire(FormatSon.enTete, dossier.url(.son(.moi, prise: prise))) }
        if let erreur { throw erreur }
        return flux
    }

    package func choisir(_ micro: Micro?) async { signaler(.micro(micro ?? micros()[0])) }
    package func relancer(_ piste: Piste) async { etat.withLock { $0.relances.append(piste) } }

    /// Rien ne vient du son du Mac tant qu'il n'est pas ouvert.
    package var niveaux: Niveaux {
        etat.withLock { e in
            var n = e.niveaux
            if e.demarrages.last?.sonDuMac == false, !e.relances.contains(.autres) { n.autres = 0 }
            return n
        }
    }

    package func arreter() async -> Double {
        // D'un seul geste : lâché entre la question et l'attente, il ne finirait jamais.
        await withCheckedContinuation { c in
            etat.withLock { e in if e.arretRetenu { e.retenue = c } else { c.resume() } }
        }
        return etat.withLock { e in
            e.arrets += 1
            e.suite?.finish()
            return e.niveaux.duree
        }
    }
}

package final class EcouteTemoin: EcouteVisio {
    private let suites = Mutex<[AsyncStream<EvenementVisio>.Continuation]>([])
    private let derniere = Mutex(false)
    private let vue = Mutex(false)

    package init() {}

    package func evenements() -> AsyncStream<EvenementVisio> {
        let (flux, suite) = AsyncStream<EvenementVisio>.makeStream()
        suites.withLock { $0.append(suite) }
        return flux
    }

    package var enCours: Bool { derniere.withLock { $0 } }
    /// Une application a pris le micro au moins une fois.
    package var dejaVue: Bool { vue.withLock { $0 } }

    package func signaler(_ evenement: EvenementVisio) {
        derniere.withLock { $0 = evenement != .terminee }
        vue.withLock { $0 = true }
        suites.withLock { $0.forEach { $0.yield(evenement) } }
    }
}
