import Foundation
import Noyau

/// Trois fichiers à la place des modèles, et le manifeste qui les accepte.
public enum ModelesDEssai {
    private static let chemins = ["parakeet-v3/a.bin", "voix/a.bin", "redaction/modele.gguf"]

    public static let manifeste = ManifesteModeles(
        version: "essai", transcription: "parakeet-v3", voix: "voix",
        // Aucune mémoire demandée : celle du Mac qui teste ne doit pas décider du résultat.
        redactions: [.init(chemin: chemins[2], macMinimumGo: 1, contexte: 16384, memoireMo: 0, questions: true)],
        // Empreinte publiée de la chaîne « abc ».
        fichiers: chemins.map {
            .init(chemin: $0, octets: 3, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        })

    public static func poser(dans dossier: URL) throws {
        for c in chemins { try Disque.ecrire(Data("abc".utf8), dossier.appending(path: c)) }
    }
}
