import Capture
import Foundation
import Noyau
import Synchronization

/// N'ouvre aucun appareil, mais écrit de vrais fichiers son au format de l'enregistrement : une note tenue sur chaque piste.
public final class EnregistreurDEssai: Enregistreur {
    private struct Prise {
        let dossier: DossierReunion
        let numero: Int
        /// La même que celle du vrai enregistreur : sur un disque plein, la fiche s'écrit dans cette place.
        let place: PlaceReservee
        let suite: AsyncStream<EvenementCapture>.Continuation
    }

    private let enCours = Mutex<Prise?>(nil)
    private let ecoulees = Mutex(0.0)
    private let macOuvert = Mutex(false)
    private let sansParole = Mutex(0.0)
    /// Son déjà écrit dès le démarrage, pour ne pas attendre une vraie minute.
    private static let depart = 90

    public init() {}

    public func micros() -> [Micro] { [Micro(id: "interne", nom: "Micro du MacBook Air")] }

    public func demarrer(
        dans dossier: DossierReunion, prise: Int, micro: Micro?, visio: String?, sonDuMac: Bool
    ) async throws -> AsyncStream<EvenementCapture> {
        let (flux, suite) = AsyncStream<EvenementCapture>.makeStream()
        for piste in Piste.allCases {
            guard !dossier.existe(.son(piste, prise: prise)) else { throw ErreurReunions.ecritureImpossible }
            try Disque.ecrire(FormatSon.enTete, dossier.url(.son(piste, prise: prise)))
        }
        enCours.withLock { $0 = Prise(dossier: dossier, numero: prise, place: PlaceReservee(dossier), suite: suite) }
        ecoulees.withLock { $0 = 0 }
        macOuvert.withLock { $0 = sonDuMac }
        do { try ecrire(Self.depart) } catch {
            // Comme le vrai : un démarrage raté ne garde ni le micro ni un fichier.
            _ = await arreter()
            for piste in Piste.allCases { try? FileManager.default.removeItem(at: dossier.url(.son(piste, prise: prise))) }
            throw ErreurReunions.disquePlein
        }
        // Comme le vrai : le son du Mac s'annonce seulement une fois ouvert.
        suite.yield(.ecoute(.microSeul))
        if sonDuMac { suite.yield(.ecoute(.toutLeMac)) }
        suite.yield(.micro(micro ?? micros()[0]))
        suite.yield(.demarre)
        return flux
    }

    /// Une seconde de chaque note. Répétée, elle se suit sans coupure.
    private static let notes = [(Piste.moi, 220.0), (.autres, 330.0)].map { piste, hauteur in
        let cadence = Double(FormatSon.cadence)
        let son = (0..<FormatSon.cadence).map { Float(0.2 * sin(2 * .pi * hauteur * Double($0) / cadence)) }
        return (piste: piste, son: son.withUnsafeBytes { Data($0) })
    }

    private static let silence = Data(count: FormatSon.octetsParSeconde)

    /// Ajoute du son aux deux pistes de la prise en cours. Celle du Mac reste silencieuse tant qu'il n'est pas ouvert.
    public func ecrire(_ secondes: Int) throws {
        guard let prise = enCours.withLock({ $0 }) else { return }
        for note in Self.notes {
            let son = note.piste == .moi || sonDuMacOuvert ? note.son : Self.silence
            let fichier = try FileHandle(forWritingTo: prise.dossier.url(.son(note.piste, prise: prise.numero)))
            try fichier.seekToEnd()
            for _ in 0..<secondes { try fichier.write(contentsOf: son) }
            try fichier.close()
        }
        ecoulees.withLock { $0 += Double(secondes) }
    }

    /// Des heures passent, sans leur son : il ne tiendrait pas sur ce Mac.
    public func sauter(_ secondes: Double) { ecoulees.withLock { $0 += secondes } }

    /// Du son peut s'écrire.
    public var actif: Bool { enCours.withLock { $0 != nil } }
    public var sonDuMacOuvert: Bool { macOuvert.withLock { $0 } }
    /// Secondes depuis la dernière parole.
    public var silence: Double {
        get { sansParole.withLock { $0 } }
        set { sansParole.withLock { $0 = newValue } }
    }
    public func signaler(_ evenement: EvenementCapture) { enCours.withLock { _ = $0?.suite.yield(evenement) } }
    public func choisir(_ micro: Micro?) async { signaler(.micro(micro ?? micros()[0])) }

    public func relancer(_ piste: Piste) async {
        let ouverte = piste == .moi || macOuvert.withLock { ouvert in
            defer { ouvert = true }
            return ouvert
        }
        signaler(ouverte ? .pisteRetablie(piste) : .ecoute(.toutLeMac))
    }

    public var niveaux: Niveaux {
        Niveaux(moi: 0.6, autres: sonDuMacOuvert ? 0.4 : 0, duree: ecoulees.withLock { $0 }, silence: silence)
    }

    public func arreter() async -> Double {
        guard let prise = enCours.withLock({ p in
            defer { p = nil }
            return p
        }) else { return 0 }
        prise.suite.finish()
        prise.place.rendre()
        return prise.dossier.duree(prise: prise.numero)
    }
}

/// Une visio que l'essai commence et termine. Qui se met à l'écoute au milieu l'apprend aussi, comme sur un vrai Mac.
public final class EcouteDEssai: EcouteVisio {
    private let etat = Mutex((application: String?.none, suites: [AsyncStream<EvenementVisio>.Continuation]()))

    public init() {}

    public var enCours: Bool { etat.withLock { $0.application != nil } }

    public func evenements() -> AsyncStream<EvenementVisio> {
        AsyncStream { suite in
            etat.withLock {
                if let application = $0.application { suite.yield(.commencee(application: application)) }
                $0.suites.append(suite)
            }
        }
    }

    public func visio(_ enCours: Bool, _ application: String = "com.microsoft.teams2") {
        etat.withLock {
            $0.application = enCours ? application : nil
            for suite in $0.suites { suite.yield(enCours ? .commencee(application: application) : .terminee) }
        }
    }
}
