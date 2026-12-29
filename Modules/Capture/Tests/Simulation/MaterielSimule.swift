import Accelerate
import CAnneau
import Capture
import CoreAudio
import Foundation
import Noyau
import Synchronization

/// Envoie un bloc au vrai rappel audio. `leurre` ajoute devant un tampon de bruit fort, comme le micro d'un casque.
package func rappeler(_ branchement: Branchement, _ son: UnsafeBufferPointer<Float>, voies: Int, heure: Double, leurre: Bool = false) {
    var bruit = [Float](repeating: 0.9, count: leurre ? son.count / voies : 0)
    bruit.withUnsafeMutableBytes { faux in
        let liste = AudioBufferList.allocate(maximumBuffers: leurre ? 2 : 1)
        if leurre { liste[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(faux.count), mData: faux.baseAddress) }
        liste[leurre ? 1 : 0] = AudioBuffer(
            mNumberChannels: UInt32(voies), mDataByteSize: UInt32(son.count * MemoryLayout<Float>.size),
            mData: UnsafeMutableRawPointer(mutating: son.baseAddress))
        var h = AudioTimeStamp(), sortie = AudioBufferList()
        h.mHostTime = Horloge.tops(heure)
        h.mFlags = .hostTimeValid
        _ = prise_rappel(0, &h, liste.unsafePointer, &h, &sortie, &h, UnsafeMutableRawPointer(branchement.prise))
        free(liste.unsafeMutablePointer)
    }
}

extension Signature {
    package static func simulee(_ uid: String, cadence: UInt32 = 16_000, _ liaison: Liaison = .autre) -> Signature {
        Signature(appareil: 0, uid: uid, nom: uid, cadence: cadence, voies: 1, liaison: liaison)
    }
}

/// Un Mac imaginaire : ses appareils livrent un son de synthèse au vrai rappel audio, 440 Hz au micro et 880 Hz pour les autres.
/// Le temps est celui du Mac, ou avance à la demande si une horloge est donnée.
package final class MaterielSimule: Materiel {
    package enum Blocage: Hashable, Sendable { case ouvrir(Piste), rendre(Piste) }

    package struct Etat: Sendable {
        package var autorise = true
        package var micros = [Signature.simulee("interne", .integre), .simulee("casque", .bluetooth)]
        package var microParDefaut: String? = "interne"
        /// Le micro que prennent les applications de `usages`.
        package var microDeLaVisio: String?
        package var sortie: Signature? = .simulee("haut-parleurs")
        package var usages: [Usage] = []
        /// Crête du son livré. 0 : des zéros exacts, comme un accès refusé.
        package var cretes: [Piste: Float] = [.moi: 0.5, .autres: 0.5]
        /// Un autre son que la note, à 16 kHz.
        package var sons: [Piste: [Float]] = [:]
        /// Appareils ouverts qui ne livrent plus rien.
        package var figes: Set<Piste> = []
        package var refus: Set<Piste> = []
        package var blocages: Set<Blocage> = []
        package var horloge: Horloge?
        /// Dans l'ordre : piste et appareil.
        package fileprivate(set) var ouvertures: [String] = []
        fileprivate var ouvertes: [OuvertureSimulee] = []
    }

    private let etat: Mutex<Etat>

    package init(horloge: Horloge? = nil) { etat = Mutex(Etat(horloge: horloge)) }

    package func changer(_ action: (inout Etat) -> Void) { etat.withLock { action(&$0) } }
    package var actuel: Etat { etat.withLock { $0 } }
    package func ouvertes(_ piste: Piste) -> Int { actuel.ouvertes.count { $0.piste == piste } }

    /// Fait livrer du son à tous les appareils ouverts, puis avance l'horloge d'autant.
    package func livrer(_ secondes: Double) {
        for ouverture in actuel.ouvertes { ouverture.livrer(horloge().son, secondes) }
        changer { $0.horloge?.son += secondes; $0.horloge?.reelle += secondes }
    }

    /// Une application connue prend ce micro, ou plus aucune n'en tient un.
    package func tenir(_ micro: String?, par application: String = "us.zoom.xos") {
        changer {
            $0.microDeLaVisio = micro
            $0.usages = micro == nil ? [] : [Usage(application: application, nom: nil, micro: true, sortie: true)]
        }
    }

    // MARK: Materiel

    package func microAutorise() async -> Bool { actuel.autorise }
    package func micros() -> [Signature] { actuel.micros }
    package func micro(uid: String) -> Signature? { actuel.micros.first { $0.uid == uid } }
    package func parDefaut(entree: Bool) -> Signature? { entree ? actuel.microParDefaut.flatMap(micro) : actuel.sortie }
    package func usages() -> [Usage] { actuel.usages }
    package func micro(de usage: Usage) -> Signature? { actuel.microDeLaVisio.flatMap(micro) }

    package func horloge() -> Horloge {
        actuel.horloge ?? Horloge(son: ProcessInfo.processInfo.systemUptime, reelle: ProcessInfo.processInfo.systemUptime)
    }

    package func ouvrir(_ piste: Piste, _ s: Signature, vers anneau: Anneau) throws -> any Ouverture {
        attendre(.ouvrir(piste))
        changer { $0.ouvertures.append("\(piste.rawValue) \(s.uid)") }
        guard !actuel.refus.contains(piste) else { throw ErreurReunions.capture(appel: "ouvrir", code: 42) }
        let ouverture = OuvertureSimulee(piste, s, try Branchement(anneau, cadence: s.cadence, dernierTampon: piste == .autres), self)
        changer { $0.ouvertes.append(ouverture) }
        if actuel.horloge == nil { ouverture.lancer() }
        return ouverture
    }

    fileprivate func rendre(_ ouverture: OuvertureSimulee) {
        attendre(.rendre(ouverture.piste))
        changer { $0.ouvertes.removeAll { $0 === ouverture } }
    }

    private func attendre(_ blocage: Blocage) { while actuel.blocages.contains(blocage) { usleep(5000) } }
}

final class OuvertureSimulee: Ouverture {
    let piste: Piste
    private let signature: Signature
    private let branchement: Branchement
    private let mac: MaterielSimule
    /// Une seconde de note.
    private let onde: [Float]

    init(_ piste: Piste, _ s: Signature, _ branchement: Branchement, _ mac: MaterielSimule) {
        self.piste = piste
        signature = s
        self.branchement = branchement
        self.mac = mac
        let hauteur = piste == .moi ? 440.0 : 880.0
        onde = (0..<Int(s.cadence)).map { Float(sin(2 * .pi * hauteur * Double($0) / Double(s.cadence))) }
    }

    /// Un appareil débranché ne livre plus rien.
    private var livre: Bool {
        let e = mac.actuel
        let present = piste == .moi ? e.micros.contains { $0.uid == signature.uid } : e.sortie?.uid == signature.uid
        return present && !e.figes.contains(piste)
    }

    func livrer(_ heure: Double, _ secondes: Double) {
        guard livre else { return }
        let cadence = Double(signature.cadence), etat = mac.actuel
        let son = (etat.sons[piste] ?? onde).boucle(depuis: Int((heure * cadence).rounded()), Int((secondes * cadence).rounded()))
        vDSP.multiply(etat.cretes[piste] ?? 0, son).withUnsafeBufferPointer { rappeler(branchement, $0, voies: 1, heure: heure) }
    }

    /// Un bloc toutes les 10 ms sur un fil à part, comme CoreAudio, tant que l'appareil n'est pas rendu.
    func lancer() {
        Thread.detachNewThread { [self] in
            var heure = mac.horloge().son
            while mac.actuel.ouvertes.contains(where: { $0 === self }) {
                while heure + 0.01 < mac.horloge().son {
                    livrer(heure, 0.01)
                    heure += 0.01
                }
                usleep(5000)
            }
        }
    }

    func couper() -> Bool { branchement.couper() }
    func rendre() { mac.rendre(self) }
}
