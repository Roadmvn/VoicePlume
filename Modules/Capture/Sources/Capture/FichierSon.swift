import Foundation
import Noyau

/// CAF écrit au fil de l'eau, lisible à tout instant même si l'application est tuée.
/// La place des dix minutes suivantes et de la copie préparée est réservée d'avance dans le fichier : personne d'autre ne peut
/// la prendre. Elle est à rendre à la fin, car macOS la laisse au fichier, même fermé, même après un arrêt forcé.
final class FichierSon {
    private let url: URL
    /// Octets des prises précédentes de cette piste : la copie préparée les reprend toutes.
    private let precedents: Int
    private var fd: Int32
    private(set) var echantillons = 0
    /// Octets pris sur le disque pour ce fichier, écrits compris.
    private var reserves = 0

    /// Refuse d'écraser un fichier.
    init(_ url: URL, precedents: Int) throws {
        self.url = url
        self.precedents = precedents
        // O_CLOEXEC : un moteur ne doit pas retenir le fichier, ni la place réservée, après sa suppression.
        fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.erreur }
        do {
            try FormatSon.enTete.withUnsafeBytes(ecrire)
            guard prolonger() else { throw Self.erreur }
        } catch {
            effacer()
            throw error
        }
    }

    deinit { fermer() }

    private static var erreur: ErreurReunions { [ENOSPC, EDQUOT].contains(errno) ? .disquePlein : .ecritureImpossible }

    private var octets: Int { FormatSon.enTete.count + echantillons * MemoryLayout<Float>.size }

    private func ecrire(_ donnees: UnsafeRawBufferPointer) throws {
        var fait = 0
        while fait < donnees.count {
            let n = write(fd, donnees.baseAddress! + fait, donnees.count - fait)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { throw Self.erreur }
            fait += n
        }
    }

    func ajouter(_ son: [Float]) throws {
        try son.withUnsafeBytes(ecrire)
        echantillons += son.count
    }

    /// Faux si le disque ne peut plus donner la place. Ce qui était réservé le reste.
    func prolonger() -> Bool {
        let manque = octets + FormatSon.reserve(ecrits: precedents + octets) - reserves
        guard manque > 0 else { return true }
        var demande = fstore_t(
            fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: off_t(manque), fst_bytesalloc: 0)
        guard fcntl(fd, F_PREALLOCATE, &demande) != -1 else { return false }
        reserves += Int(demande.fst_bytesalloc)
        return true
    }

    /// Secondes encore possibles en laissant la place de la copie préparée, moitié moins lourde que l'original.
    var secondesRestantes: Double { Double((2 * reserves - precedents) / 3 - octets) / Double(FormatSon.octetsParSeconde) }

    /// Une coupure de courant ne perd que quelques secondes.
    func synchroniser() { fsync(fd) }

    /// Rend la place réservée, retire un échantillon coupé par un disque plein et force l'ensemble sur le disque.
    func finir() {
        guard fd >= 0 else { return }
        Self.retailler(fd, octets)
        // Certains disques refusent cette demande plus forte que `fsync`.
        if fcntl(fd, F_FULLFSYNC) == -1 { fsync(fd) }
        fermer()
    }

    /// Rend la place d'un fichier resté tel quel après un arrêt forcé.
    static func rendreLaPlace(_ url: URL) {
        let fd = open(url.path, O_WRONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var s = stat()
        if fstat(fd, &s) == 0 { retailler(fd, Int(s.st_size)) }
    }

    /// Mesuré sur un disque APFS : redonner la même taille ne rend rien, allonger puis raccourcir rend tout.
    private static func retailler(_ fd: Int32, _ octets: Int) {
        ftruncate(fd, off_t(octets + 1))
        ftruncate(fd, off_t(octets))
    }

    /// Pour un démarrage raté : sinon la même prise ne pourrait plus être recommencée.
    func effacer() {
        fermer()
        unlink(url.path)
    }

    private func fermer() {
        if fd >= 0 { close(fd) }
        fd = -1
    }
}
