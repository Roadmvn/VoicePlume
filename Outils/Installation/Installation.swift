// Programme d’installation séparé. Seul le modèle de rédaction est récupéré en ligne.
// L’application VoicePlume et ses moteurs conservent leurs droits hors ligne.
import CryptoKit
import Foundation

struct Installation: Decodable, Sendable {
    let source: URL
    let fichier: String
    let octets: Int64
    let sha256: String

    struct Echec: LocalizedError {
        let raison: String
        var errorDescription: String? { raison }
        init(_ raison: String) { self.raison = raison }
    }

    private func executer(_ outil: String, _ arguments: [String], _ erreur: String) throws {
        let processus = Process()
        processus.executableURL = URL(fileURLWithPath: outil)
        processus.arguments = arguments
        try processus.run()
        processus.waitUntilExit()
        guard processus.terminationStatus == 0 else { throw Echec(erreur) }
    }

    private func verifier(_ url: URL) throws {
        let flux = try FileHandle(forReadingFrom: url)
        defer { try? flux.close() }
        guard try flux.seekToEnd() == UInt64(octets) else {
            throw Echec("Le modèle est incomplet. Vérifiez la connexion puis réessayez.")
        }
        try flux.seek(toOffset: 0)
        var empreinte = SHA256()
        while let bloc = try flux.read(upToCount: 1024 * 1024), !bloc.isEmpty {
            try Task.checkCancellation()
            empreinte.update(data: bloc)
        }
        guard empreinte.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw Echec("Le fichier reçu diffère du modèle attendu. Installation interrompue.")
        }
    }

    static func installer(ressources: URL, dans dossier: URL,
                          progression: @escaping @Sendable (String, Double?) -> Void) async throws -> URL {
        let donnees = try Data(contentsOf: ressources.appendingPathComponent("modele.json"))
        let modele = try JSONDecoder().decode(Self.self, from: donnees)
        guard modele.source.scheme == "https", modele.source.host == "huggingface.co",
              !modele.fichier.isEmpty, !modele.fichier.contains("/"), modele.fichier.hasSuffix(".gguf"),
              modele.octets > 0 else { throw Echec("Informations du modèle invalides.") }

        let fichiers = FileManager.default
        let destination = dossier.appendingPathComponent("VoicePlume.app")
        guard !fichiers.fileExists(atPath: destination.path) else {
            throw Echec("VoicePlume existe déjà ici. Choisissez un autre dossier ou déplacez l’ancienne version.")
        }
        let travail = try fichiers.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                       appropriateFor: destination, create: true)
        defer { try? fichiers.removeItem(at: travail) }
        let copie = travail.appendingPathComponent("VoicePlume.app")
        progression("Préparation de VoicePlume…", nil)
        try modele.executer("/usr/bin/ditto", ["-x", "-k", ressources.appendingPathComponent("VoicePlume.zip").path,
                                               travail.path], "Impossible de décompresser VoicePlume.")
        try Task.checkCancellation()
        let cible = copie.appendingPathComponent("Contents/Resources/Modeles/redaction").appendingPathComponent(modele.fichier)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let suivi = Suivi(octets: modele.octets, progression: progression)
        progression("Téléchargement du modèle de rédaction…", 0)
        let (temporaire, reponse) = try await session.download(from: modele.source, delegate: suivi)
        defer { try? fichiers.removeItem(at: temporaire) }
        guard let http = reponse as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https" else {
            throw Echec("Modèle indisponible sur Hugging Face. Réessayez plus tard.")
        }
        try Task.checkCancellation()
        progression("Vérification du modèle et de l’application…", nil)
        try modele.verifier(temporaire)
        try fichiers.moveItem(at: temporaire, to: cible)
        try modele.executer("/usr/bin/codesign", ["--verify", "--strict", "--deep", copie.path],
                            "La signature de VoicePlume est invalide. Téléchargez de nouveau le DMG.")
        try Task.checkCancellation()
        try fichiers.moveItem(at: copie, to: destination)
        return destination
    }
}

private final class Suivi: NSObject, URLSessionDownloadDelegate {
    let octets: Int64
    let progression: @Sendable (String, Double?) -> Void
    init(octets: Int64, progression: @escaping @Sendable (String, Double?) -> Void) {
        self.octets = octets
        self.progression = progression
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData ajout: Int64,
                    totalBytesWritten total: Int64, totalBytesExpectedToWrite _: Int64) {
        guard total <= octets else { downloadTask.cancel(); return }
        let pourcentage = total * 100 / octets
        if pourcentage > (total - ajout) * 100 / octets {
            progression("Téléchargement du modèle de rédaction · \(pourcentage) %", Double(total) / Double(octets))
        }
    }
}
