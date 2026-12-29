import Accelerate
import Noyau

/// Dit si quelqu'un a pu parler. L'enregistrement s'arrête seul sur ce qu'elle dit : dans le doute, c'est oui. Prendre une voix
/// pour du silence couperait une réunion. Réglée sur des sons fabriqués, voir `OreilleTests`.
struct Oreille {
    /// La moyenne de 8 échantillons moins celle des 8 suivants : garde les environs de 700 Hz, où une voix est forte. Les graves
    /// (ventilation, circulation, ronflement électrique) et le souffle aigu s'effacent.
    private static let bande = [Float](repeating: 1 / 8, count: 8) + [Float](repeating: -1 / 8, count: 8)
    /// 10 ms de son filtré.
    private static let tranche = 20
    /// Trois secondes de voix en tout, en trois minutes : une phrase courte par minute suffit, même dite de loin. Trois portes, deux
    /// notifications ou une ventilation qui démarre en donnent moins.
    private static let assez = 12
    private static let fenetre = 180.0
    /// Environ -49 dB dans la bande : une voix lointaine s'entend encore à peine. Un fond plus fort la couvrirait.
    private static let fondCouvrant: Float = 0.0035
    private var fond: Float = 1
    /// Heures des derniers passages où une voix sort du fond, ou pourrait s'y cacher.
    private var entendus: [Double] = []

    /// `son` : un passage à 16 kHz, fini à cette heure en secondes.
    mutating func entend(_ son: [Float], a heure: Double) -> Bool {
        // Trop court pour être jugé.
        guard son.count >= FormatSon.cadence / 10 else { return false }
        let filtre = vDSP.downsample(son, decimationFactor: 8, filter: Self.bande)
        let niveaux = stride(from: 0, through: filtre.count - Self.tranche, by: Self.tranche)
            .map { vDSP.rootMeanSquare(filtre[$0..<$0 + Self.tranche]) }.sorted()
        // Dépassé pendant les deux tiers du passage : une voix tient, une frappe au clavier ne dure que quelques millisecondes.
        let niveau = niveaux[niveaux.count / 3]
        let sortDuFond = niveau > 1.5 * fond
        // Le fond suit tout de suite une baisse, et monte de 30 % au plus par passage : une voix en sort d'un coup, une voiture qui
        // approche l'entraîne avec elle. Parti du plancher, il rattrape une ventilation en neuf passages.
        fond = max(min(niveau, fond * 1.3), 0.0002)
        guard sortDuFond || fond > Self.fondCouvrant else { return false }
        entendus = entendus.suffix(Self.assez - 1) + [heure]
        return entendus.count == Self.assez && heure - entendus[0] < Self.fenetre
    }
}
