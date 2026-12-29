import Accelerate
import Doublures
import EcranInvisible
import Foundation
import Noyau
import SwiftUI
import Synchronization
import Testing

@testable import Capture
@testable import Coquille
@testable import EcransSeance
@testable import Simulation

/// La vraie prise de son, sur un Mac imaginaire dont l'heure n'avance qu'à la demande.
final class PriseSimulee: Enregistreur {
    /// Ajouté derrière ce que dit la prise. Quand la séance redemande la suite, elle a tout traité.
    private static let repere = EvenementCapture.disquePresquePlein(minutes: -1)

    let mac = MaterielSimule(horloge: Horloge(son: 1000, reelle: 5000))
    private let enCours = Mutex<Enregistrement?>(nil)
    private let traites = AsyncStream<Void>.makeStream()

    private var prise: Enregistrement? { enCours.withLock { $0 } }
    /// Secondes annoncées sans les jouer : huit heures de son ne tiendraient pas sur ce Mac.
    let sautees = Mutex(0.0)
    var niveaux: Niveaux {
        var n = prise?.partage.etat.withLock(\.niveaux) ?? Niveaux()
        n.duree += sautees.withLock { $0 }
        return n
    }

    func micros() -> [Micro] { mac.micros().map(\.micro) }

    func demarrer(
        dans dossier: DossierReunion, prise numero: Int, micro: Micro?, visio: String?, sonDuMac: Bool
    ) async throws -> AsyncStream<EvenementCapture> {
        let e = try Enregistrement(dossier, prise: numero, micro: micro, visio: visio, sonDuMac: sonDuMac, mac)
        enCours.withLock { $0 = e }
        await surveiller(e)
        mac.livrer(0.25)
        await e.ecrivain.ecrire()
        return AsyncStream { [traites] in
            for await evenement in e.evenements {
                guard evenement == Self.repere else { return evenement }
                traites.continuation.yield()
            }
            return nil
        }
    }

    private func surveiller(_ e: Enregistrement) async {
        await e.moi.surveiller()
        await e.autres.surveiller()
    }

    func choisir(_ micro: Micro?) async { prise?.choisir(micro) }
    func relancer(_ piste: Piste) async { await prise?.relancer(piste) }

    func arreter() async -> Double {
        guard let e = prise else { return 0 }
        enCours.withLock { $0 = nil }
        let duree = await e.arreter()
        await surveiller(e)
        return duree
    }

    /// Une seconde de son. `avant` : ce qui s'entend pendant chaque quart de seconde. Rend faux quand la prise vient de s'arrêter seule.
    @MainActor func passerUneSeconde(_ avant: @MainActor (Int) -> Void) async -> Bool {
        guard let e = prise else {
            mac.livrer(1)
            return true
        }
        for quart in 0..<4 {
            avant(quart)
            mac.livrer(0.25)
            await e.ecrivain.ecrire()
        }
        await surveiller(e)
        guard case .enqueued = e.partage.evenements.yield(Self.repere) else { return false }
        for await _ in traites.stream { break }
        return true
    }
}

/// Toute l'application autour de cette prise de son. Une réunion d'une heure s'y joue en quelques secondes.
@MainActor final class Scene {
    /// Ce qui se voit à l'écran, à la durée près.
    private struct Vue: Equatable {
        let panneau: Panneau?, signaux: Signaux, alerte: Alerte?
    }

    /// Place annoncée à la séance. Un vrai disque d'essai serait refusé dès le clic.
    final class Libre { var octets: Int64 = 100_000_000_000 }

    let banc: Banc
    let prise = PriseSimulee()
    let libre = Libre()
    private(set) var a: Application
    private var detecteur = DetecteurVisio()
    private var vue: Vue?

    // Ce qui se passe dans la pièce.
    /// Autour de la table, on parle.
    var salle = true
    /// À distance, on parle.
    var distance = false
    /// macOS livre le son du Mac. Refusé, il livre des zéros.
    var autorise = true
    /// Un casque resté dans un sac n'entend qu'un souffle.
    var casquePorte = false

    /// Depuis l'ouverture de l'application.
    private(set) var secondes = 0
    /// Depuis le dernier clic : les panneaux, puis les phrases, dans l'ordre où l'écran les a montrés.
    private(set) var panneaux: [Panneau] = []
    private(set) var phrases: [String] = []
    /// Ce qui est écrit en ce moment, sans le mot « Enregistrement » ni la durée.
    private(set) var ecran: [String] = []
    private(set) var boutons: [String] = []

    /// `sonDuMac` : dernier essai du son du Mac. `nil` : macOS n'a jamais demandé l'accès.
    init(sonDuMac: Bool? = nil, dans dossier: URL? = nil) throws {
        banc = try Banc()
        banc.sonDuMacAutorise = false
        banc.moyens.enregistreur = prise
        banc.moyens.battement = nil
        banc.moyens.octetsLibres = { [libre] in libre.octets }
        a = try banc.ouvrir(dans: dossier)
        if let sonDuMac { a.catalogue.noterLEssai(recu: sonDuMac) }
    }

    var seance: SeanceLocale { a.seance }
    var mac: MaterielSimule { prise.mac }
    /// Pourquoi l'enregistrement s'est arrêté sans un clic.
    var arretSeul: ArretSeul? { if case .arretDeSecours(_, let cause, _) = seance.suite { cause } else { nil } }

    /// « Tout le monde est prévenu, enregistrer ».
    func enregistrer(suiteDe reunion: UUID? = nil) async throws -> UUID {
        (panneaux, phrases, vue) = ([], [], nil)
        let id = try await banc.enregistrer(a, suiteDe: reunion)
        regarder()
        return id
    }

    func passer(_ duree: Int) async {
        for _ in 0..<duree {
            if await !prise.passerUneSeconde(parler) { _ = await banc.attendre { seance.enCours == nil } }
            secondes += 1
            if secondes.isMultiple(of: Int(Seuils.visioEcoute)) { await ecouter() }
            await seance.battre()
            regarder()
        }
    }

    /// Le Mac se ferme, puis se rouvre.
    func dormir(_ duree: Double) { mac.changer { $0.horloge?.reelle += duree } }

    /// L'application disparaît d'un coup, puis se rouvre sur ce que le disque a gardé.
    func disparaitre() async throws {
        let photo = try banc.photographier()
        await a.arreter()
        a = try banc.ouvrir(dans: photo)
    }

    private func parler(_ quart: Int) {
        let souffle: Float = 0.0004
        // Une pause toutes les 1,25 s : elle ne tombe pas toujours au même moment de la seconde.
        let voix: Float = (secondes * 4 + quart) % 5 == 4 ? souffle : 0.2
        let entendue = salle && (mac.actuel.ouvertures.last { $0.hasPrefix("moi ") } == "moi interne" || casquePorte)
        mac.changer {
            // Un son fabriqué a déjà son niveau et ses pauses.
            $0.cretes = [.moi: $0.sons[.moi] != nil ? 1 : entendue ? voix : souffle, .autres: self.autorise && self.distance ? voix : 0]
        }
    }

    private func ecouter() async {
        let application = Visio.enCours(mac.usages(), suivie: detecteur.suivie)?.application
        switch detecteur.observer(application, mac.horloge().son) {
        case .commencee(let application): banc.ecoute.visio(true, application)
        case .terminee: banc.ecoute.visio(false)
        case nil: return
        }
        // Le temps que la séance l'apprenne.
        try? await Task.sleep(for: .milliseconds(20))
    }

    /// Une durée écrite avance sans que rien d'autre ne change.
    func relire() {
        vue = nil
        regarder()
    }

    private func regarder() {
        let nouvelle = Vue(panneau: Panneau(seance), signaux: seance.signaux, alerte: seance.alerte)
        guard nouvelle != vue else { return }
        vue = nouvelle
        (ecran, boutons) = ([], [])
        guard let panneau = nouvelle.panneau else { return }
        if panneaux.last != panneau { panneaux.append(panneau) }
        let dessin = EcranInvisible(VueDePanneau(a.contexte, seance, panneau))
        ecran = dessin.textes.filter { $0 != "Enregistrement" && !$0.hasPrefix("Durée") }
        boutons = dessin.noms(.button)
        for phrase in ecran where phrases.last != phrase { phrases.append(phrase) }
        // Laissée là, la vue se redessinerait à chaque seconde qui passe.
        _ = EcranInvisible(EmptyView())
    }

    /// Le fichier d'une piste, un signe par minute : « # » une voix, « . » un souffle, « 0 » des zéros.
    func minutes(_ id: UUID, _ piste: Piste, prise: Int = 1) throws -> String {
        let fichier = try Data(contentsOf: a.contexte.rangement.dossier(id).url(.son(piste, prise: prise)), options: .alwaysMapped)
        return fichier.withUnsafeBytes { octets in
            let son = UnsafeRawBufferPointer(rebasing: octets.dropFirst(FormatSon.enTete.count)).bindMemory(to: Float.self)
            let minute = 60 * FormatSon.cadence
            // Moins d'une seconde de plus ne fait pas une minute.
            return stride(from: 0, to: son.count - FormatSon.cadence, by: minute).reduce(into: "") { signes, debut in
                let crete = vDSP.maximumMagnitude(son[debut..<min(debut + minute, son.count)])
                signes += crete > 0.05 ? "#" : crete > 0 ? "." : "0"
            }
        }
    }
}
