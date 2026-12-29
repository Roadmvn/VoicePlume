import Foundation
import Noyau

private final class Repere {}

/// Le vrai programme, lancé à la main : le lanceur de l'application ne montre ni le code de fin ni le numéro du programme.
final class Lancement: Sendable {
    private let processus = Process()
    private let entree = Pipe()
    private let sortie = Pipe()
    private let fins: AsyncStream<Void>

    init(_ appel: AppelMoteur? = nil) throws {
        let (fins, suite) = AsyncStream<Void>.makeStream()
        self.fins = fins
        processus.executableURL = Bundle(for: Repere.self).bundleURL.deletingLastPathComponent().appending(path: Programme.texte.rawValue)
        processus.environment = ServiceMoteur.environnement
        (processus.standardInput, processus.standardOutput, processus.standardError) = (entree, sortie, FileHandle.nullDevice)
        processus.terminationHandler = { _ in suite.finish() }
        try processus.run()
        if let appel { try LigneJSON.envoyer(appel, vers: entree.fileHandleForWriting) }
    }

    /// Comme si l'application s'arrêtait net.
    func abandonner() throws { try entree.fileHandleForWriting.close() }

    /// Jusqu'à la fin du programme, ou tant que `suite` répond vrai. Sans les signes de vie.
    func ecouter(_ suite: (MessageMoteur) throws -> Bool) async throws {
        for try await ligne in LigneJSON.lignes(sortie.fileHandleForReading) {
            let m = try LigneJSON.lire(MessageMoteur.self, ligne)
            if m != .vivant, try !suite(m) { return }
        }
    }

    /// `nil` si le programme a planté ou a été tué.
    func code() async -> Int32? {
        for await _ in fins {}
        return processus.terminationReason == .exit ? processus.terminationStatus : nil
    }

    /// Vrai une fois que le programme garde ce dossier ouvert.
    func tient(_ dossier: URL) -> Bool {
        (0..<Int32(64)).contains { fd in
            var infos = vnode_fdinfowithpath()
            let taille = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(processus.processIdentifier, fd, PROC_PIDFDVNODEPATHINFO, &infos, taille) == taille else { return false }
            let chemin = withUnsafeBytes(of: infos.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return chemin.hasSuffix(dossier.lastPathComponent)
        }
    }

    /// Temps de calcul que macOS compte à ce programme sur la puce graphique, en secondes.
    func puceGraphique() throws -> Double {
        let releve = Process(), sortie = Pipe()
        releve.executableURL = URL(filePath: "/usr/sbin/ioreg")
        releve.arguments = ["-a", "-r", "-c", "AGXDeviceUserClient"]
        releve.standardOutput = sortie
        try releve.run()
        let donnees = try sortie.fileHandleForReading.readToEnd() ?? Data()
        let clients = try PropertyListSerialization.propertyList(from: donnees, format: nil) as? [[String: Any]] ?? []
        return clients.filter { ($0["IOUserClientCreator"] as? String)?.hasPrefix("pid \(processus.processIdentifier),") == true }
            .flatMap { $0["AppUsage"] as? [[String: Any]] ?? [] }
            .reduce(0) { $0 + ($1["accumulatedGPUTime"] as? Double ?? 0) / 1e9 }
    }
}
