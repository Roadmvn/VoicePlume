import Foundation
import Noyau
import Synchronization

/// Ce que l'écriture et les deux voies se disent. Le verrou n'est jamais tenu pendant un appel à CoreAudio ou au disque :
/// c'est ce qui permet d'arrêter même quand CoreAudio ne répond plus.
final class Partage: Sendable {
    struct Etat {
        var arrete = false
        var ouvertures: [Piste: any Ouverture] = [:]
        /// Dernier refus d'ouvrir, par piste.
        var refus: [Piste: ErreurReunions] = [:]
        /// Faux : seul le micro est ouvert, et macOS ne demande rien.
        var sonDuMacVoulu: Bool
        /// Le son du Mac s'est ouvert au moins une fois, et la personne le sait.
        var sonDuMacAnnonce = false
        /// Le premier essai du micro a eu lieu, réussi ou non.
        var microEssaye = false
        var microChoisi: Micro?
        var microAttendu = true
        /// Une application tient le micro et la sortie : la seule preuve d'un appel, même dans une application inconnue.
        var autresAttendus = false
        /// Secondes de zéros exacts sur le son du Mac pendant un appel.
        var autresMuets = 0.0
        var niveaux = Niveaux()

        /// Une piste est ouverte, et l'autre aussi, ou refusée, ou pas voulue.
        var demarrageJoue: Bool {
            let voulues: [Piste] = sonDuMacVoulu ? [.moi, .autres] : [.moi]
            return !ouvertures.isEmpty && voulues.allSatisfy { ouvertures[$0] != nil || refus[$0] != nil }
        }
    }

    let etat: Mutex<Etat>
    let evenements: AsyncStream<EvenementCapture>.Continuation

    init(micro: Micro?, sonDuMac: Bool, _ evenements: AsyncStream<EvenementCapture>.Continuation) {
        etat = Mutex(Etat(sonDuMacVoulu: sonDuMac, microChoisi: micro))
        self.evenements = evenements
    }

    var arrete: Bool { etat.withLock { $0.arrete } }

    /// Plus rien n'entre dans les anneaux au retour. N'attend pas CoreAudio.
    func arreter() {
        let ouvertures = etat.withLock { e in
            e.arrete = true
            return Array(e.ouvertures.values)
        }
        ouvertures.forEach { _ = $0.couper() }
    }

    /// Aucune piste ouverte et le micro refusé : le démarrage a échoué, l'enregistrement est arrêté.
    func echecAuDepart() -> ErreurReunions? {
        etat.withLock { e in
            guard !e.arrete, e.ouvertures.isEmpty, let refus = e.refus[.moi] else { return nil }
            e.arrete = true
            return refus
        }
    }

    /// Recommence jusqu'à l'arrêt, avec un passage de plus après lui : c'est ce dernier qui rend les appareils.
    func repeter(chaque pause: Duration, _ action: @escaping @Sendable () async -> Void) {
        Task(priority: .userInitiated) {
            while !arrete {
                await action()
                try? await Task.sleep(for: pause)
            }
            await action()
        }
    }
}
