import CryptoKit
import Foundation
import Noyau
import Testing
@testable import Paroles

/// Des modèles factices : leurs empreintes sont justes, mais Core ML ne peut pas les ouvrir.
struct ModelesTests {
    let base = URL.temporaryDirectory.appending(path: "paroles-factices-\(UUID().uuidString)", directoryHint: .isDirectory)

    static let transcription = [
        "parakeet-v3/Encoder.mlmodelc/weights/weight.bin", "parakeet-v3/parakeet_vocab.json",
        "voix/silero-vad-unified-256ms-v6.2.1.mlmodelc/model.mil",
    ]
    static let voix = ["voix/Segmentation.mlmodelc/weights/weight.bin", "voix/plda-parameters.json"]

    /// `valeurs` : combien en contient le tableau psi. Il en faut 128.
    func plda(_ valeurs: Int) -> Data {
        Data(#"{"tensors":{"psi":{"data_base64":"\#(Data(count: 4 * valeurs).base64EncodedString())"}}}"#.utf8)
    }

    /// Écrit les fichiers, puis le manifeste qui leur correspond.
    func installer(plda valeurs: Int = 128) throws -> ManifesteModeles {
        let fichiers = try (Self.transcription + Self.voix).map { chemin in
            let contenu = chemin.hasSuffix("plda-parameters.json") ? plda(valeurs) : Data(chemin.utf8)
            try Disque.ecrire(contenu, base.appending(path: chemin))
            let empreinte = SHA256.hash(data: contenu).map { String(format: "%02x", $0) }.joined()
            return ManifesteModeles.Fichier(chemin: chemin, octets: Int64(contenu.count), sha256: empreinte)
        }
        return ManifesteModeles(version: "essai", transcription: "parakeet-v3", voix: "voix", redactions: [], fichiers: fichiers)
    }

    func ouvrir(_ chemin: String, _ manifeste: ManifesteModeles) throws {
        if Self.transcription.contains(chemin) {
            _ = try TranscripteurParakeet(modeles: base, manifeste)
        } else {
            _ = try SeparateurPyannote(modeles: base, manifeste)
        }
    }

    func nettoyer() { try? FileManager.default.removeItem(at: base) }

    /// Même taille, un seul octet changé : Core ML ouvrirait ce modèle sans erreur, et rendrait n'importe quoi.
    @Test(arguments: transcription + voix) func unModeleAbimeEstNomme(_ chemin: String) throws {
        defer { nettoyer() }
        let manifeste = try installer(), fichier = base.appending(path: chemin)
        var contenu = try Data(contentsOf: fichier)
        contenu[contenu.count / 2] ^= 1
        try contenu.write(to: fichier)
        #expect(throws: ErreurReunions.moteur(.modeleAbime)) { try ouvrir(chemin, manifeste) }
    }

    @Test(arguments: transcription + voix) func unModeleAbsentEstNomme(_ chemin: String) throws {
        defer { nettoyer() }
        let manifeste = try installer()
        try FileManager.default.removeItem(at: base.appending(path: chemin))
        #expect(throws: ErreurReunions.moteur(.modeleAbsent)) { try ouvrir(chemin, manifeste) }
    }

    /// Les empreintes sont justes : la faute n'est pas aux modèles, et les réinstaller ne servirait à rien.
    @Test(arguments: [transcription[0], voix[0]]) func unePanneNEstPasUnModeleAbime(_ chemin: String) throws {
        defer { nettoyer() }
        let manifeste = try installer()
        let erreur = #expect(throws: (any Error).self) { try ouvrir(chemin, manifeste) }
        #expect(!(erreur is ErreurReunions))
    }

    /// Avec trop peu de valeurs, les voix se séparaient mal sans aucune erreur.
    @Test(arguments: [0, 64, 127, 129]) func desReglagesDeVoixIncompletsSontRefuses(_ valeurs: Int) throws {
        defer { nettoyer() }
        let manifeste = try installer(plda: valeurs)
        #expect(throws: ErreurReunions.moteur(.modeleAbime)) { try ouvrir(Self.voix[1], manifeste) }
    }
}
