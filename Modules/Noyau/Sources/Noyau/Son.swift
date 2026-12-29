import Foundation

/// Pendant l'enregistrement : CAF, mono, 16 kHz, nombres flottants de 32 bits.
/// La taille annoncée vaut -1, « jusqu'à la fin du fichier » : il reste lisible même si l'application est tuée.
public enum FormatSon {
    public static let cadence = 16_000
    /// Pour une piste.
    public static let octetsParSeconde = 4 * cadence

    /// À écrire au début du fichier. Les échantillons suivent, petit-boutistes.
    public static let enTete: Data = {
        var e = Data("caff".utf8)
        func ajouter(_ v: some FixedWidthInteger) { withUnsafeBytes(of: v.bigEndian) { e.append(contentsOf: $0) } }
        ajouter(UInt16(1)); ajouter(UInt16(0))
        e.append(contentsOf: "desc".utf8); ajouter(Int64(32))
        ajouter(Double(cadence).bitPattern)
        e.append(contentsOf: "lpcm".utf8)
        // Flottant petit-boutiste, puis octets par paquet, trames par paquet, voies, bits.
        for v: UInt32 in [3, 4, 1, 1, 32] { ajouter(v) }
        e.append(contentsOf: "data".utf8); ajouter(Int64(-1)); ajouter(UInt32(0))
        return e
    }()

    /// Durée d'une prise, même coupée.
    public static func duree(caf url: URL) -> Double {
        let taille = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Double(max(0, taille - enTete.count)) / Double(octetsParSeconde)
    }

    /// Minutes de réunion possibles, préparation comprise : les deux pistes, plus leurs copies en 16 bits, moitié moins lourdes.
    public static func minutes(octets: Int64) -> Int { Int(octets / Int64(3 * octetsParSeconde * 60)) }

    /// Octets à garder réservés dans le fichier d'une piste, au-delà de ce qui est écrit : dix minutes de plus, puis la copie
    /// préparée de l'ensemble. Sans elle, un enregistrement arrêté par un disque plein ne pourrait plus être transcrit.
    public static func reserve(ecrits: Int) -> Int {
        let suite = Seuils.minutesReservees * 60 * octetsParSeconde
        return suite + (ecrits + suite) / 2
    }
}

/// Pendant la préparation : WAV mono 16 kHz de 16 bits, le seul format que FluidAudio lit sur place.
/// Lu par passages : une piste d'une heure ne prend jamais 230 Mo de mémoire.
public struct SonWav: Sendable {
    private let donnees: Data
    private let depart: Int
    public let echantillons: Int

    public init(_ url: URL) throws {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count >= 12 else {
            throw ErreurReunions.moteur(.sonIllisible)
        }
        func entier(_ place: Int, _ octets: Int) -> Int { (0..<octets).reduce(0) { $0 | Int(d[place + $1]) << (8 * $1) } }
        func nom(_ place: Int) -> String { String(decoding: d[place..<place + 4], as: UTF8.self) }
        var place = 12, format: [Int] = [], son: Range<Int>?
        if nom(0) == "RIFF", nom(8) == "WAVE" {
            while son == nil, place + 8 <= d.count {
                let taille = entier(place + 4, 4), contenu = place + 8
                if nom(place) == "fmt ", contenu + 16 <= d.count {
                    format = [entier(contenu, 2), entier(contenu + 2, 2), entier(contenu + 4, 4), entier(contenu + 14, 2)]
                }
                if nom(place) == "data" { son = contenu..<min(d.count, contenu + taille) }
                place = contenu + taille + taille % 2
            }
        }
        // PCM, une voie, 16 kHz, 16 bits.
        guard let son, format == [1, 1, FormatSon.cadence, 16] else { throw ErreurReunions.moteur(.sonIllisible) }
        donnees = d
        depart = son.lowerBound
        echantillons = son.count / 2
    }

    public var duree: Double { Double(echantillons) / Double(FormatSon.cadence) }

    /// Échantillons d'un passage, entre -1 et 1. Ce qui dépasse du fichier est ignoré.
    public func passage(_ i: Intervalle) -> [Float] {
        octets(i).withUnsafeBytes { octets in
            (0..<(octets.count / 2)).map {
                Float(Int16(littleEndian: octets.loadUnaligned(fromByteOffset: 2 * $0, as: Int16.self))) / 32768
            }
        }
    }

    /// Recopie un passage tel quel dans un autre fichier.
    public func extraire(_ i: Intervalle, vers url: URL) throws {
        let octets = octets(i)
        try Disque.ecrire(Self.enTete(echantillons: octets.count / 2) + octets, url)
    }

    private func octets(_ i: Intervalle) -> Data {
        let a = min(max(0, Int(i.debut * Double(FormatSon.cadence))), echantillons)
        let b = min(max(a, Int(i.fin * Double(FormatSon.cadence))), echantillons)
        return donnees[(depart + 2 * a)..<(depart + 2 * b)]
    }

    /// Les 44 octets à écrire avant les échantillons.
    public static func enTete(echantillons: Int) -> Data {
        var e = Data("RIFF".utf8)
        func ajouter(_ v: some FixedWidthInteger) { withUnsafeBytes(of: v.littleEndian) { e.append(contentsOf: $0) } }
        ajouter(UInt32(36 + 2 * echantillons))
        e.append(contentsOf: "WAVEfmt ".utf8)
        ajouter(UInt32(16)); ajouter(UInt16(1)); ajouter(UInt16(1))
        ajouter(UInt32(FormatSon.cadence)); ajouter(UInt32(2 * FormatSon.cadence))
        ajouter(UInt16(2)); ajouter(UInt16(16))
        e.append(contentsOf: "data".utf8)
        ajouter(UInt32(2 * echantillons))
        return e
    }
}
