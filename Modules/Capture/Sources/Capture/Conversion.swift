@preconcurrency import AVFoundation
import Foundation
import Noyau

/// Mesure la fréquence réellement livrée : l'étiquette de l'appareil peut mentir après un changement de profil Bluetooth.
struct MesureCadence {
    private static let connues = [8000, 16000, 22050, 24000, 32000, 44100, 48000, 88200, 96000]
    private var debut: Double?, derniere = 0.0, trames = 0, ecartMax = 0.0, blocs = 0, candidate: Int?

    /// Rend une nouvelle fréquence quand deux fenêtres d'une seconde de suite sont d'accord.
    mutating func observer(trames n: Int, heure: Double, actuelle: Int) -> Int? {
        guard let d = debut, heure > derniere, heure - derniere < 0.5 else {
            (debut, derniere, trames, ecartMax, blocs) = (heure, heure, n, 0, 0)
            return nil
        }
        ecartMax = max(ecartMax, heure - derniere)
        blocs += 1
        derniere = heure
        let duree = heure - d
        guard duree >= 1 else { trames += n; return nil }
        // Un bloc perdu fausse le compte : la fenêtre ne vaut que si les blocs sont réguliers.
        let reguliere = ecartMax < 1.5 * duree / Double(blocs)
        let mesuree = Double(trames) / duree
        (debut, trames, ecartMax, blocs) = (heure, n, 0, 0)
        let proche = Self.connues.first { abs(mesuree / Double($0) - 1) < 0.01 }
        guard reguliere, let proche, proche != actuelle else { candidate = nil; return nil }
        guard candidate == proche else { candidate = proche; return nil }
        candidate = nil
        return proche
    }
}

/// Vers 16 kHz mono, sans perdre la continuité d'un bloc à l'autre.
final class Reechantillonneur {
    private let sortie = AVAudioFormat(standardFormatWithSampleRate: Double(FormatSon.cadence), channels: 1)!
    private var convertisseur: AVAudioConverter?
    private var cadence = 0

    func convertir(_ son: [Float], cadence nouvelle: Int) -> [Float] {
        if nouvelle != cadence {
            cadence = nouvelle
            convertisseur = AVAudioFormat(standardFormatWithSampleRate: Double(nouvelle), channels: 1)
                .flatMap { AVAudioConverter(from: $0, to: sortie) }
        }
        let capacite = AVAudioFrameCount(Double(son.count) * Double(FormatSon.cadence) / Double(max(1, nouvelle))) + 32
        guard let convertisseur,
            let entree = AVAudioPCMBuffer(pcmFormat: convertisseur.inputFormat, frameCapacity: AVAudioFrameCount(son.count)),
            let resultat = AVAudioPCMBuffer(pcmFormat: sortie, frameCapacity: capacite)
        else { return [] }
        entree.frameLength = AVAudioFrameCount(son.count)
        son.withUnsafeBufferPointer { entree.floatChannelData![0].update(from: $0.baseAddress!, count: son.count) }
        nonisolated(unsafe) var donne = false
        nonisolated(unsafe) let source = entree
        convertisseur.convert(to: resultat, error: nil) { _, etat in
            etat.pointee = donne ? .noDataNow : .haveData
            defer { donne = true }
            return donne ? nil : source
        }
        return Array(UnsafeBufferPointer(start: resultat.floatChannelData![0], count: Int(resultat.frameLength)))
    }
}
