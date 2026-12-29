import Foundation
import Noyau
import Preparation
import Synchronization

/// Ce qu'a coûté un moteur, de son lancement à sa disparition.
struct Releve: Sendable {
    let nom: String
    var secondes = 0.0
    /// `nil` : le moteur a échoué ou a été tué.
    var mesure: Mesure?
    var avancements = 0
    /// Mémoire que tout le Mac a verrouillée en plus. Le modèle de rédaction ne se voit que là : son programme en déclare six fois moins.
    var verrouilleMo = 0
    /// Part de mémoire libre la plus basse.
    var libre = 1.0
}

private final class Compteur: Sendable {
    private let debut = ContinuousClock.now
    private let verrouilleeAvant = Compteur.verrouillee()
    private let releve: Mutex<Releve>

    init(_ nom: String) { releve = Mutex(Releve(nom: nom)) }

    func noter(_ m: MessageMoteur) {
        releve.withLock {
            switch m {
            case .avancement: $0.avancements += 1
            case .fini(let mesure): $0.mesure = mesure
            default: break
            }
        }
    }

    func relever() {
        releve.withLock {
            $0.verrouilleMo = max($0.verrouilleMo, Self.verrouillee() - verrouilleeAvant)
            $0.libre = min($0.libre, Machine.partLibre)
        }
    }

    func fin() -> Releve {
        releve.withLock {
            $0.secondes = debut.duration(to: .now) / .seconds(1)
            return $0
        }
    }

    /// En Mo, pour tout le Mac : la ligne « wired » de `vm_stat`.
    private static func verrouillee() -> Int {
        var s = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let etat = withUnsafeMutablePointer(to: &s) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) }
        }
        return etat == KERN_SUCCESS ? Int(s.wire_count) * Int(getpagesize()) / 1_048_576 : 0
    }
}

/// Le lanceur de l'application, écouté au passage. `tuer` permet d'arrêter net un moteur, comme s'il avait planté.
struct LanceurReleve: LanceurDeMoteur {
    final class Journal: Sendable {
        private let contenu = Mutex<[Releve]>([])
        var releves: [Releve] { contenu.withLock { $0 } }
        fileprivate func ajouter(_ r: Releve) { contenu.withLock { $0.append(r) } }
    }

    let moteur: MoteurEnfant
    let journal = Journal()
    let tuer: @Sendable (DemandeMoteur, Double) -> Bool

    func lancer(_ demande: DemandeMoteur) -> AsyncStream<MessageMoteur> {
        let compteur = Compteur(demande.nom), flux = moteur.lancer(demande)
        let sonde = Task.detached {
            while !Task.isCancelled {
                compteur.relever()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        return AsyncStream { suite in
            let lu = DispatchSemaphore(value: 0)
            let lecture = Task.detached {
                for await m in flux {
                    compteur.noter(m)
                    if case .avancement(let part) = m, tuer(demande, part) { for pid in Self.enfants() { kill(pid, SIGKILL) } }
                    suite.yield(m)
                }
                sonde.cancel()
                journal.ajouter(compteur.fin())
                suite.finish()
                lu.signal()
            }
            // Même promesse que `MoteurEnfant` : au retour, le programme a disparu.
            suite.onTermination = { raison in
                guard case .cancelled = raison else { return }
                lecture.cancel()
                _ = lu.wait(timeout: .now() + 2)
            }
        }
    }

    private static func enfants() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 64)
        let octets = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(getpid()), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(octets) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
    }
}

extension DemandeMoteur {
    var nom: String {
        switch self {
        case .chauffer(let p): "préparer \(p.rawValue)"
        case .transcrire: "écrire ce qui a été dit"
        case .separer: "séparer les voix"
        case .rediger: "rédiger"
        case .repondre: "répondre"
        }
    }
}
