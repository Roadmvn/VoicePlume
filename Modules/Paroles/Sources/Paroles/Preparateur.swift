import Foundation
import Noyau

public struct PreparateurWav: PreparateurDeSon {
    public init() {}

    private static let bloc = 30 * FormatSon.cadence
    private static let fenetre = FormatSon.cadence / 10

    public func preparer(_ prises: [PriseSurDisque], vers wav: URL) throws -> Float {
        let gain = Self.gain(try prises.flatMap { Self.parole(try Self.niveaux($0.fichier)) })
        let partiel = wav.deletingLastPathComponent().appending(path: ".\(wav.lastPathComponent).partiel")
        do {
            try Disque.creerDossier(wav.deletingLastPathComponent())
            try Data().write(to: partiel)
            let sortie = try FileHandle(forWritingTo: partiel)
            defer { try? sortie.close() }
            var ecrits = 0
            func ecrire(_ sons: [Int16]) throws {
                try sortie.write(contentsOf: sons.withUnsafeBytes { Data($0) })
                ecrits += sons.count
            }
            // La vraie longueur n'est connue qu'à la fin.
            try sortie.write(contentsOf: SonWav.enTete(echantillons: 0))
            for prise in prises {
                var silence = Int(prise.debut * Double(FormatSon.cadence)) - ecrits
                while silence > 0 {
                    let n = min(silence, Self.bloc)
                    try ecrire([Int16](repeating: 0, count: n))
                    silence -= n
                }
                try Self.parBlocs(prise.fichier) { try ecrire($0.map { $0 * gain }.en16Bits) }
            }
            try sortie.seek(toOffset: 0)
            try sortie.write(contentsOf: SonWav.enTete(echantillons: ecrits))
            try sortie.synchronize()
            guard rename(partiel.path, wav.path) == 0, try SonWav(wav).echantillons == ecrits else {
                throw ErreurReunions.ecritureImpossible
            }
        } catch {
            try? FileManager.default.removeItem(at: partiel)
            throw error as? ErreurReunions ?? (Disque.estPlein(error) ? .disquePlein : .ecritureImpossible)
        }
        return 20 * log10(gain)
    }

    /// Lit les échantillons qui suivent l'en-tête du CAF, 30 s à la fois.
    private static func parBlocs(_ caf: URL, _ action: ([Float]) throws -> Void) throws {
        guard let fichier = try? FileHandle(forReadingFrom: caf) else { throw ErreurReunions.moteur(.sonIllisible) }
        defer { try? fichier.close() }
        try fichier.seek(toOffset: UInt64(FormatSon.enTete.count))
        var reste = true
        while reste {
            try autoreleasepool {
                // Un enregistrement coupé peut finir au milieu d'un échantillon.
                guard let d = try fichier.read(upToCount: 4 * bloc), d.count >= 4 else { return reste = false }
                try action(d.withUnsafeBytes { octets in
                    (0..<d.count / 4).map { Float(bitPattern: UInt32(littleEndian: octets.loadUnaligned(fromByteOffset: 4 * $0, as: UInt32.self))) }
                })
            }
        }
    }

    /// Niveau moyen de chaque dixième de seconde.
    private static func niveaux(_ caf: URL) throws -> [Float] {
        var sortie: [Float] = []
        try parBlocs(caf) { son in
            for debut in stride(from: 0, through: son.count - fenetre, by: fenetre) {
                let n = (son[debut..<debut + fenetre].reduce(0) { $0 + $1 * $1 } / Float(fenetre)).squareRoot()
                sortie.append(n.isFinite ? n : 0)
            }
        }
        return sortie
    }

    /// Ne garde que la parole : au moins deux fois le bruit de fond, pendant 0,3 s ou plus. Un clic de clavier est plus court.
    static func parole(_ niveaux: [Float]) -> [Float] {
        // Un micro coupé donne des zéros exacts, qui ne disent rien du bruit de la pièce.
        let audibles = niveaux.filter { $0 > 1e-6 }.sorted()
        guard !audibles.isEmpty else { return [] }
        let fond = audibles[audibles.count / 10]
        return niveaux.split { $0 <= 2 * fond }.filter { $0.count >= 3 }.flatMap(\.self)
    }

    /// Réglé sur la personne la plus forte, même si elle parle peu : sinon l'écho des autres, plus faible et bien plus long,
    /// ferait saturer sa voix. Trois secondes au moins, pour ne pas suivre un bruit isolé.
    static func gain(_ parole: [Float]) -> Float {
        guard !parole.isEmpty else { return 1 }
        let fort = parole.sorted(by: >)[min(parole.count / 2, max(parole.count / 50, 30))]
        return fort < 0.075 ? min(0.15 / fort, 1000) : 1
    }
}

extension [Float] {
    /// Un échantillon abîmé devient du silence.
    var en16Bits: [Int16] { map { $0.isFinite ? Int16(Swift.max(-1, Swift.min(1, $0)) * 32767) : 0 } }
}
