import AppKit
import CoreAudio
import Foundation
import Noyau

/// Une application qui utilise le son du Mac en ce moment.
package struct Usage: Sendable {
    let objet: AudioObjectID
    /// Identifiant de l'application que la personne connaît, pas celui du programme caché qui joue le son pour elle.
    let application: String
    /// `nil` pour un programme de macOS, qui ne dirait rien à la personne.
    let nom: String?
    let micro: Bool
    let sortie: Bool

    package init(objet: AudioObjectID = 0, application: String, nom: String?, micro: Bool, sortie: Bool) {
        self.objet = objet
        self.application = application
        self.nom = nom
        self.micro = micro
        self.sortie = sortie
    }

    static func duMac() -> [Usage] {
        HAL.liste(HAL.systeme, kAudioHardwarePropertyProcessObjectList).compactMap { objet in
            // Une seule question pour les programmes au repos, qui sont presque tous dans ce cas : cette lecture revient sans cesse.
            guard HAL.valeur(objet, kAudioProcessPropertyIsRunning, UInt32(0)) == 1 else { return nil }
            let micro = HAL.valeur(objet, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1
            let sortie = HAL.valeur(objet, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1
            guard micro || sortie, let pid = HAL.valeur(objet, kAudioProcessPropertyPID, pid_t(0)), pid != getpid() else { return nil }
            let programme = HAL.texte(objet, kAudioProcessPropertyBundleID) ?? ""
            let application = application(pid)
            return Usage(
                objet: objet, application: application?.bundleIdentifier ?? programme,
                nom: programme == Visio.webDeSafari ? "Safari" : application?.localizedName, micro: micro, sortie: sortie)
        }
    }

    /// L'application qui contient ce programme : un navigateur joue le son depuis un programme rangé dans son .app.
    private static func application(_ pid: pid_t) -> NSRunningApplication? {
        guard let programme = NSRunningApplication(processIdentifier: pid), let adresse = programme.bundleURL else { return nil }
        let morceaux = adresse.pathComponents
        guard let place = morceaux.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        let racine = NSString.path(withComponents: Array(morceaux[...place]))
        return racine == adresse.path ? programme : NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == racine }
    }
}

extension Visio {
    /// `suivie` garde la place tant qu'elle tient le micro : une seconde application ouverte à côté ne la remplace pas.
    static func enCours(_ usages: [Usage], suivie: String? = nil) -> Usage? {
        let visios = usages.filter { $0.micro && famille($0.application) != nil }
        return visios.first { u in suivie.map { famille($0) == famille(u.application) } ?? false } ?? visios.first
    }

    /// Applications qui jouent du son sans être la visio. Une application qui tient aussi le micro est en appel, même inconnue.
    static func autresSons(_ usages: [Usage], visio: String?) -> [String] {
        let enAppel = usages.filter(\.micro).map(\.application) + [visio].compactMap(\.self)
        return usages.filter { u in u.sortie && !enAppel.contains { estLaMeme($0, u.application) } }.compactMap(\.nom)
    }
}

/// Début après 6 s de micro, fin après 16 s sans : une dictée courte ou un changement de casque ne déclenche rien.
/// Une autre application qui a pris le micro entre-temps donne un second `commencee`, sans `terminee` : deux réunions s'enchaînent.
struct DetecteurVisio {
    private(set) var suivie: String?
    private var depuis: Double?

    /// `maintenant` en secondes.
    mutating func observer(_ application: String?, _ maintenant: Double) -> EvenementVisio? {
        guard !Visio.estLaMeme(application, suivie) else { depuis = nil; return nil }
        let debut = depuis ?? maintenant
        depuis = debut
        guard maintenant - debut >= (suivie == nil ? Seuils.visioDetectee : Seuils.visioFinie) else { return nil }
        (suivie, depuis) = (application, nil)
        return application.map { .commencee(application: $0) } ?? .terminee
    }
}

public struct EcouteVisioMac: EcouteVisio {
    private let materiel: any Materiel
    private let pause: Duration

    public init() { self.init(MaterielMac(), pause: .seconds(Seuils.visioEcoute)) }

    package init(_ materiel: any Materiel, pause: Duration) {
        self.materiel = materiel
        self.pause = pause
    }

    public func evenements() -> AsyncStream<EvenementVisio> {
        AsyncStream { suite in
            let lecture = Task(priority: .utility) { [materiel, pause] in
                var detecteur = DetecteurVisio()
                while !Task.isCancelled {
                    let application = Visio.enCours(materiel.usages(), suivie: detecteur.suivie)?.application
                    if let e = detecteur.observer(application, materiel.horloge().son) { suite.yield(e) }
                    try? await Task.sleep(for: pause)
                }
            }
            suite.onTermination = { _ in lecture.cancel() }
        }
    }

    public var enCours: Bool { Visio.enCours(materiel.usages()) != nil }
}
