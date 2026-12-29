import Accelerate
import AVFoundation
import Foundation
import Noyau

public struct AutorisationsMac: Autorisations {
    private let materiel: any Materiel
    /// Fait jouer le son d'essai par un autre programme et rend la main à la fin.
    private let jouer: @Sendable () async -> Void

    public init() { self.init(MaterielMac(), jouer: SonDEssai.jouer) }

    package init(_ materiel: any Materiel, jouer: @escaping @Sendable () async -> Void) {
        self.materiel = materiel
        self.jouer = jouer
    }

    public func micro() -> EtatMicro {
        guard !materiel.micros().isEmpty else { return .absent }
        return switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .autorise
        case .notDetermined: .jamaisDemande
        default: .refuse
        }
    }

    public func demanderMicro() async -> EtatMicro {
        _ = await materiel.microAutorise()
        return micro()
    }

    public func ecouter(_ micro: Micro?) -> AsyncStream<Float> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { suite in
            let lecture = Task { [materiel] in
                guard let ecoute = try? EcouteDirecte(.moi, micro, materiel) else { return suite.finish() }
                while !Task.isCancelled {
                    suite.yield(niveau(ecoute.crete()))
                    try? await Task.sleep(for: .milliseconds(100))
                }
                ecoute.arreter()
            }
            suite.onTermination = { _ in lecture.cancel() }
        }
    }

    /// Un accès refusé donne des zéros, sans erreur : seul un son vraiment reçu prouve quelque chose.
    /// Trois essais au plus, car la demande de macOS peut rester affichée pendant tout le premier son.
    public func essayerVisio(_ suivre: @escaping @Sendable (Float) -> Void) async -> Bool {
        for _ in 0..<3 where !Task.isCancelled {
            guard let recu = await entendre(suivre) else { return false }
            if recu { return true }
        }
        return false
    }

    /// `nil` si l'écoute n'a pas pu s'ouvrir : rejouer le son n'y changerait rien.
    private func entendre(_ suivre: @escaping @Sendable (Float) -> Void) async -> Bool? {
        guard let ecoute = try? EcouteDirecte(.autres, nil, materiel) else { return nil }
        defer { ecoute.arreter() }
        // Une minute au plus : l'ouverture peut attendre la réponse de la personne.
        for _ in 0..<600 where ecoute.ouverte == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard ecoute.ouverte == true else { return nil }
        let mesure = Task {
            var maximum: Float = 0
            while !Task.isCancelled {
                let crete = ecoute.crete()
                maximum = max(maximum, crete)
                // Rapporté au son d'essai : à l'échelle ordinaire, il resterait invisible.
                suivre(niveau(crete / SonDEssai.crete))
                try? await Task.sleep(for: .milliseconds(50))
            }
            suivre(0)
            return maximum
        }
        await jouer()
        mesure.cancel()
        return SonDEssai.estRecu(await mesure.value)
    }
}

/// Une piste ouverte seulement pour son niveau. Rien n'est écrit sur le disque.
private final class EcouteDirecte: Sendable {
    private let anneau: Anneau
    private let partage: Partage

    init(_ piste: Piste, _ micro: Micro?, _ materiel: any Materiel) throws {
        anneau = try Anneau()
        partage = Partage(micro: micro, sonDuMac: piste == .autres, AsyncStream<EvenementCapture>.makeStream().continuation)
        let voie = Voie(piste, materiel, partage, anneau, visio: nil)
        partage.repeter(chaque: .seconds(1)) { await voie.surveiller() }
    }

    /// `nil` tant que macOS n'a pas répondu.
    var ouverte: Bool? { partage.etat.withLock { $0.ouvertures.isEmpty ? ($0.refus.isEmpty ? nil : false) : true } }

    func crete() -> Float {
        var crete: Float = 0
        while let son = anneau.prendre() { crete = max(crete, vDSP.maximumMagnitude(son.echantillons)) }
        return crete
    }

    func arreter() { partage.arreter() }
}

/// Une note grave de trois secondes, trop faible pour être entendue. L'écoute lit le son avant le réglage du volume : elle le
/// reçoit même volume coupé. Joué par un programme de macOS : notre propre son est exclu de l'enregistrement.
enum SonDEssai {
    /// Environ -66 dB.
    static let crete: Float = 0.0005

    /// Un accès refusé donne des zéros exacts : tout ce qui dépasse ce seuil est arrivé pour de vrai.
    static func estRecu(_ plusForte: Float) -> Bool { plusForte > crete / 25 }

    static var wav: Data {
        let duree = 3 * FormatSon.cadence
        let echantillons = (0..<duree).map { i in
            let note = sin(2 * .pi * 200 * Double(i) / Double(FormatSon.cadence)), enveloppe = sin(.pi * Double(i) / Double(duree))
            return Int16((32767 * Double(crete) * note * enveloppe).rounded())
        }
        return SonWav.enTete(echantillons: echantillons.count) + echantillons.withUnsafeBytes { Data($0) }
    }

    static func jouer() async {
        let fichier = URL.temporaryDirectory.appending(path: "essai-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: fichier) }
        guard (try? wav.write(to: fichier)) != nil else { return }
        let lecteur = Process()
        lecteur.executableURL = URL(filePath: "/usr/bin/afplay")
        lecteur.arguments = [fichier.path]
        await withCheckedContinuation { suite in
            lecteur.terminationHandler = { _ in suite.resume() }
            do { try lecteur.run() } catch { return suite.resume() }
            // Un son bloqué ne doit pas laisser l'écran attendre sans fin.
            let pid = lecteur.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) { [weak lecteur] in
                if lecteur?.isRunning == true { kill(pid, SIGTERM) }
            }
        }
    }
}
