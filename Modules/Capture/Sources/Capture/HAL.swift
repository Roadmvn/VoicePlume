import CoreAudio
import Foundation
import Noyau

func verifier(_ code: OSStatus, _ appel: String) throws {
    guard code == noErr else { throw ErreurReunions.capture(appel: appel, code: code) }
}

/// Lectures de propriétés CoreAudio. Aucune ne demande d'autorisation ni n'ouvre d'appareil.
enum HAL {
    static let systeme = AudioObjectID(kAudioObjectSystemObject)

    private static func adresse(
        _ s: AudioObjectPropertySelector, _ portee: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: portee, mElement: kAudioObjectPropertyElementMain)
    }

    static func valeur<T: BitwiseCopyable>(
        _ objet: AudioObjectID, _ s: AudioObjectPropertySelector, _ initiale: T,
        portee: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> T? {
        var a = adresse(s, portee), v = initiale, taille = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(objet, &a, 0, nil, &taille, &v) == noErr ? v : nil
    }

    static func texte(_ objet: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
        var a = adresse(s), v: Unmanaged<CFString>?, taille = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(objet, &a, 0, nil, &taille, &v) == noErr else { return nil }
        return v?.takeRetainedValue() as String?
    }

    static func liste(
        _ objet: AudioObjectID, _ s: AudioObjectPropertySelector,
        portee: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var a = adresse(s, portee), taille: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(objet, &a, 0, nil, &taille) == noErr, taille > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(taille) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(objet, &a, 0, nil, &taille, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(taille) / MemoryLayout<AudioObjectID>.size))
    }

    static func appareilParDefaut(entree: Bool) -> AudioObjectID? {
        let id = valeur(
            systeme, entree ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            AudioObjectID(kAudioObjectUnknown))
        return id == kAudioObjectUnknown ? nil : id
    }

    static func appareil(uid: String) -> AudioObjectID? {
        var a = adresse(kAudioHardwarePropertyTranslateUIDToDevice), nom = uid as CFString
        var id = AudioObjectID(kAudioObjectUnknown), taille = UInt32(MemoryLayout<AudioObjectID>.size)
        let code = withUnsafePointer(to: &nom) {
            AudioObjectGetPropertyData(systeme, &a, UInt32(MemoryLayout<CFString>.size), $0, &taille, &id)
        }
        return code == noErr && id != kAudioObjectUnknown ? id : nil
    }

    static func processus(pid: pid_t) -> AudioObjectID? {
        var a = adresse(kAudioHardwarePropertyTranslatePIDToProcessObject), p = pid
        var id = AudioObjectID(kAudioObjectUnknown), taille = UInt32(MemoryLayout<AudioObjectID>.size)
        let code = AudioObjectGetPropertyData(systeme, &a, UInt32(MemoryLayout<pid_t>.size), &p, &taille, &id)
        return code == noErr && id != kAudioObjectUnknown ? id : nil
    }

    static func estAgrege(_ appareil: AudioObjectID) -> Bool {
        valeur(appareil, kAudioDevicePropertyTransportType, UInt32(0)) == kAudioDeviceTransportTypeAggregate
    }

    /// Micros que la personne peut choisir, comme dans les réglages du Mac.
    static func micros() -> [Signature] {
        liste(systeme, kAudioHardwarePropertyDevices)
            .filter {
                !estAgrege($0) && valeur(
                    $0, kAudioDevicePropertyDeviceCanBeDefaultDevice, UInt32(0), portee: kAudioObjectPropertyScopeInput) == 1
            }
            .compactMap { Signature($0, entree: true) }
    }
}

/// Comment un micro tient au Mac.
package enum Liaison: Sendable {
    case integre, bluetooth, autre

    init(_ transport: UInt32?) {
        self = switch transport {
        case kAudioDeviceTransportTypeBuiltIn: .integre
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
        default: .autre
        }
    }
}

/// Un appareil utilisable, avec tout ce qui oblige à rouvrir une piste quand cela change.
package struct Signature: Equatable, Sendable {
    let appareil: AudioObjectID
    package let uid: String
    let nom: String
    package let cadence: UInt32
    let voies: UInt32
    let liaison: Liaison

    package init(appareil: AudioObjectID, uid: String, nom: String, cadence: UInt32, voies: UInt32, liaison: Liaison) {
        self.appareil = appareil
        self.uid = uid
        self.nom = nom
        self.cadence = cadence
        self.voies = voies
        self.liaison = liaison
    }

    /// `nil` si l'appareil a disparu, n'a aucune voie dans ce sens, ou si c'est un micro que le rappel ne sait pas lire.
    init?(_ appareil: AudioObjectID, entree: Bool) {
        let portee = entree ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        guard HAL.valeur(appareil, kAudioDevicePropertyDeviceIsAlive, UInt32(0)) == 1,
            let uid = HAL.texte(appareil, kAudioDevicePropertyDeviceUID),
            let cadence = HAL.valeur(appareil, kAudioDevicePropertyNominalSampleRate, Float64(0)), cadence > 0,
            let format = HAL.valeur(appareil, kAudioDevicePropertyStreamFormat, AudioStreamBasicDescription(), portee: portee),
            format.mChannelsPerFrame > 0, !entree || Self.lisible(format)
        else { return nil }
        self.init(
            appareil: appareil, uid: uid, nom: HAL.texte(appareil, kAudioObjectPropertyName) ?? "Micro", cadence: UInt32(cadence),
            voies: format.mChannelsPerFrame, liaison: Liaison(HAL.valeur(appareil, kAudioDevicePropertyTransportType, UInt32(0))))
    }

    /// Le rappel copie des nombres flottants de 32 bits. Tout autre format donnerait un bruit fort au lieu de la voix.
    static func lisible(_ f: AudioStreamBasicDescription) -> Bool {
        f.mFormatID == kAudioFormatLinearPCM && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
            && f.mFormatFlags & kAudioFormatFlagIsBigEndian == 0
    }

    static func parDefaut(entree: Bool) -> Signature? {
        HAL.appareilParDefaut(entree: entree).flatMap { Signature($0, entree: entree) }
    }

    var micro: Micro { Micro(id: uid, nom: nom) }
}
