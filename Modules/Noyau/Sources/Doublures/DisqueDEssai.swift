import Foundation
import Noyau

/// Une petite image disque, montée sans fenêtre et loin du bureau. Elle part avec `demonter`, ou seule quand l'essai échoue ou
/// s'interrompt.
public struct DisqueDEssai: Sendable {
    public enum Format: String, Sendable {
        case apfs = "APFS"
        /// APFS rend de la place après coup, et un disque plein ne le resterait pas.
        case hfs = "HFS+"
    }

    public enum Echec: Error {
        case montage, demontage
    }

    /// Un programme à part monte l'image, attend que `porte` se ferme, puis démonte. macOS ferme `porte` même quand l'essai est tué,
    /// et ce programme n'est plus son enfant : il n'est pas tué avec lui. Il écrit un octet après chaque étape réussie.
    /// Sans `trap`, répondre à un essai disparu l'arrêterait avant le démontage. Un volume encore occupé se redemande.
    private static let gardien = """
        trap '' PIPE
        {
            hdiutil create -size "$2m" -fs "$3" -volname essai -quiet "$1/image.dmg" \\
                && hdiutil attach -nobrowse -noautoopen -quiet -mountpoint "$1/volume" "$1/image.dmg" \\
                || { rm -rf "$1"; exit; }
            echo 2>/dev/null
            cat
            for essai in 1 2 3 4 5 6 7 8 9 10; do
                hdiutil detach -force -quiet "$1/volume" && rm -rf "$1" && { echo 2>/dev/null; exit; }
                sleep 1
            done
        } <&0 &
        """

    private let dossier = URL.temporaryDirectory.appending(path: "disque-d-essai-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let porte: FileHandle
    private let reponses: FileHandle
    public var racine: URL { dossier.appending(path: "volume", directoryHint: .isDirectory) }
    private var bouchon: URL { racine.appending(path: "bouchon") }

    public init(megaoctets: Int, _ format: Format = .hfs) async throws {
        let entree = Pipe(), sortie = Pipe()
        (porte, reponses) = (entree.fileHandleForWriting, sortie.fileHandleForReading)
        try Disque.creerDossier(racine)
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        p.arguments = ["-c", Self.gardien, "sh", dossier.path, "\(megaoctets)", format.rawValue]
        // Les bouts utiles seulement : `p` garderait la porte ouverte.
        (p.standardInput, p.standardOutput) = (entree.fileHandleForReading, sortie.fileHandleForWriting)
        try p.run()
        try sortie.fileHandleForWriting.close()
        guard try await reussi() else { throw Echec.montage }
    }

    /// Écrit jusqu'à ce que macOS refuse le moindre octet.
    public func remplir() {
        let fd = open(bouchon.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        for taille in [1 << 20, 1 << 12, 1] {
            let bloc = [UInt8](repeating: 1, count: taille)
            while write(fd, bloc, taille) == taille {}
        }
        fsync(fd)
        close(fd)
    }

    public func liberer() throws { try FileManager.default.removeItem(at: bouchon) }

    public func demonter() async throws {
        try porte.close()
        guard try await reussi() else { throw Echec.demontage }
    }

    private func reussi() async throws -> Bool { try await reponses.bytes.first { _ in true } != nil }
}
