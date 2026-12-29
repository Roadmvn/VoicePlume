import CAnneau
import CoreAudio
import Foundation
import Noyau

/// Un appareil ouvert en lecture : le micro, ou le son du Mac pris dans un appareil agrégé privé.
/// Ouvert et rendu sur la file de sa voie, jamais sur la file principale : ces appels peuvent bloquer
/// (demande d'autorisation, casque qui disparaît). Seul `couper` vient d'ailleurs, et il ne touche qu'au branchement.
final class Appareil: Ouverture, @unchecked Sendable {
    private let lecteur: AudioObjectID
    private let branchement: Branchement
    private var rappel: AudioDeviceIOProcID?
    private var prelevement: AudioObjectID?

    static func micro(_ s: Signature, vers anneau: Anneau) throws -> Appareil {
        try Appareil(s.appareil, Branchement(anneau, cadence: s.cadence, dernierTampon: false), prelevement: nil)
    }

    /// Tout ce que joue le Mac, sauf notre application.
    static func sonDuMac(sortie s: Signature, vers anneau: Anneau) throws -> Appareil {
        let nous = HAL.processus(pid: getpid()).map { [$0] } ?? []
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: nous)
        description.uuid = UUID()
        description.name = "capture-reunion"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var prelevement = AudioObjectID(kAudioObjectUnknown)
        try verifier(AudioHardwareCreateProcessTap(description, &prelevement), "AudioHardwareCreateProcessTap")
        let agrege: [String: Any] = [
            kAudioAggregateDeviceNameKey: "capture-reunion",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: s.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            // Faux : sinon l'appareil attend le premier son et ressemble à une panne.
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: s.uid]],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
        ]
        var lecteur = AudioObjectID(kAudioObjectUnknown)
        do {
            try verifier(AudioHardwareCreateAggregateDevice(agrege as CFDictionary, &lecteur), "AudioHardwareCreateAggregateDevice")
        } catch {
            AudioHardwareDestroyProcessTap(prelevement)
            throw error
        }
        // La fréquence se lit sur l'agrégé : celle du prélèvement peut être fausse.
        let lue = HAL.valeur(lecteur, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? 0
        let branchement: Branchement
        do {
            branchement = try Branchement(anneau, cadence: lue > 0 ? UInt32(lue) : s.cadence, dernierTampon: true)
        } catch {
            detruire(lecteur, prelevement)
            throw error
        }
        return try Appareil(lecteur, branchement, prelevement: prelevement)
    }

    private init(_ lecteur: AudioObjectID, _ branchement: Branchement, prelevement: AudioObjectID?) throws {
        self.lecteur = lecteur
        self.branchement = branchement
        self.prelevement = prelevement
        do {
            try verifier(
                AudioDeviceCreateIOProcID(lecteur, prise_rappel, UnsafeMutableRawPointer(branchement.prise), &rappel),
                "AudioDeviceCreateIOProcID")
            // Affiche la demande d'autorisation la première fois.
            try verifier(AudioDeviceStart(lecteur, rappel), "AudioDeviceStart")
        } catch {
            rendre()
            throw error
        }
    }

    func couper() -> Bool { branchement.couper() }

    /// L'ordre compte : arrêter, retirer le rappel, puis détruire l'agrégé avant le prélèvement.
    func rendre() {
        if let rappel {
            AudioDeviceStop(lecteur, rappel)
            AudioDeviceDestroyIOProcID(lecteur, rappel)
        }
        rappel = nil
        if let prelevement { Self.detruire(lecteur, prelevement) }
        prelevement = nil
    }

    private static func detruire(_ agrege: AudioObjectID, _ prelevement: AudioObjectID) {
        AudioHardwareDestroyAggregateDevice(agrege)
        AudioHardwareDestroyProcessTap(prelevement)
    }
}
