import Foundation
import Noyau
import Synchronization

/// Derniers signes du moteur. `SuspendingClock` s'arrête pendant la veille du Mac, comme le moteur : une nuit n'est pas un silence.
private final class Suivi: Sendable {
    private let vus = Mutex((message: SuspendingClock.now, avance: SuspendingClock.now))

    func noter(_ m: MessageMoteur) {
        vus.withLock {
            $0.message = .now
            if m != .vivant { $0.avance = .now }
        }
    }

    func estPerdu(muet: Double, bloque: Double) -> Bool {
        let (message, avance) = vus.withLock { $0 }
        return message.duration(to: .now) > .seconds(muet) || avance.duration(to: .now) > .seconds(bloque)
    }
}

/// Lance un vrai programme, suit ses messages, le tue s'il se tait, s'il n'avance plus ou si le flux est abandonné.
/// Abandonner le flux ne rend la main qu'une fois le programme disparu : ses fichiers peuvent alors être supprimés.
public struct MoteurEnfant: LanceurDeMoteur {
    private let programmes: URL
    private let modeles: URL
    private let manifeste: ManifesteModeles
    private let muet: Double
    private let bloque: Double

    /// `programmes` : `nil` = à côté du programme de l'application.
    public init(
        programmes: URL? = nil, modeles: URL, manifeste: ManifesteModeles, muet: Double = Seuils.moteurMuet, bloque: Double = Seuils.moteurBloque
    ) {
        self.programmes = programmes ?? Bundle.main.executableURL!.deletingLastPathComponent()
        (self.modeles, self.manifeste, self.muet, self.bloque) = (modeles, manifeste, muet, bloque)
    }

    public func lancer(_ demande: DemandeMoteur) -> AsyncStream<MessageMoteur> {
        AsyncStream { suite in
            let p = Process(), entree = Pipe(), sortie = Pipe()
            p.executableURL = programmes.appending(path: demande.programme.rawValue)
            p.environment = ServiceMoteur.environnement
            (p.standardInput, p.standardOutput, p.standardError) = (entree, sortie, FileHandle.nullDevice)
            p.qualityOfService = .utility
            let disparu = DispatchSemaphore(value: 0)
            p.terminationHandler = { _ in disparu.signal() }
            do { try p.run() } catch {
                suite.yield(.echec(.interrompu))
                suite.finish()
                return
            }
            let pid = p.processIdentifier, appel = AppelMoteur(modeles: modeles, manifeste: manifeste, demande: demande)
            let suivi = Suivi()
            let garde = Task.detached { [muet, bloque] in
                while !suivi.estPerdu(muet: muet, bloque: bloque) {
                    try await Task.sleep(for: .seconds(min(muet, bloque, 5) / 2), clock: .suspending)
                }
                kill(pid, SIGKILL)
            }
            let lecture = Task.detached {
                var fini = false
                do {
                    try LigneJSON.envoyer(appel, vers: entree.fileHandleForWriting)
                    for try await ligne in LigneJSON.lignes(sortie.fileHandleForReading) {
                        guard let m = try? LigneJSON.lire(MessageMoteur.self, ligne) else { continue }
                        suivi.noter(m)
                        switch m {
                        case .vivant: continue
                        case .fini, .echec: fini = true
                        default: break
                        }
                        suite.yield(m)
                    }
                } catch {}
                garde.cancel()
                if !fini { suite.yield(.echec(.interrompu)) }
                suite.finish()
                withExtendedLifetime((p, entree)) {}
            }
            suite.onTermination = { raison in
                guard case .cancelled = raison else { return }
                kill(pid, SIGKILL)
                // `kill` rend la main avant la mort du programme, qui peut encore finir de créer un fichier.
                // Mesuré avec le faux moteur : une milliseconde. La borne ne sert que si macOS n'annonce jamais la fin.
                _ = disparu.wait(timeout: .now() + 1)
                garde.cancel()
                lecture.cancel()
            }
        }
    }
}
