import Noyau
import Synchronization

/// Au plus un message par pour cent, jamais en arrière : le modèle avance à chaque mot, et chaque message redessine l'écran.
func parPourCent(_ avancement: @escaping Avancement) -> Avancement {
    let dernier = Mutex(0)
    return { part in
        let pourCent = Int(part * 100)
        let nouveau = dernier.withLock { dit in
            defer { dit = max(dit, pourCent) }
            return pourCent > dit
        }
        if nouveau { avancement(part) }
    }
}
