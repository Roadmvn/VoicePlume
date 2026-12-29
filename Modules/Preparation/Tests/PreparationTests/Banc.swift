import Doublures
import Foundation
import IOKit.pwr_mgt
import Noyau
@testable import Preparation
import Soutien
import Synchronization
import Testing

/// En série : ces tests lancent, comptent et tuent de vrais programmes.
@Suite(.serialized) enum Preparations {}

private final class Repere {}

/// Une visio que le test commence et termine.
final class EcoutePilotee: EcouteVisio {
    private let etat = Mutex((enCours: false, suites: [AsyncStream<EvenementVisio>.Continuation]()))

    var enCours: Bool { etat.withLock { $0.enCours } }

    func evenements() -> AsyncStream<EvenementVisio> {
        AsyncStream { suite in etat.withLock { $0.suites.append(suite) } }
    }

    func visio(_ enCours: Bool) {
        etat.withLock {
            $0.enCours = enCours
            for suite in $0.suites { suite.yield(enCours ? .commencee(application: "com.microsoft.teams2") : .terminee) }
        }
    }
}

/// Rend le passage d'exemple tant que sa réunion existe sur le disque avec son texte.
struct RechercheSurDisque: Recherche {
    let reunions: URL

    func chercher(_ texte: String) async throws -> [Trouvaille] { [] }

    func passages(pour question: String, limite: Int) async throws -> [Passage] {
        guard DossierReunion(racine: reunions, id: Exemples.prete.id).existe(.transcription) else { return [] }
        return try await FausseRecherche().passages(pour: question, limite: limite)
    }
}

/// Un moteur sans programme : fait le travail d'exemple, échoue ou reste en marche, selon ce que le test décide.
final class LanceurPilote: LanceurDeMoteur {
    enum Conduite { case travailler, rester, echouer(CodeEchec), mentir }
    typealias Suite = AsyncStream<MessageMoteur>.Continuation

    private struct Etat {
        var demandes: [DemandeMoteur] = []
        var enCours = 0
        var maximum = 0
        var retenu: (DemandeMoteur, Suite)?
        var conduite: @Sendable (DemandeMoteur) -> Conduite = { _ in .travailler }
        var controle = Exemples.controle
    }
    private let etat = Mutex(Etat())

    /// Ce qui a été lancé, dans l'ordre, sans les préparations du Mac.
    var etapes: [DemandeMoteur] { etat.withLock { $0.demandes.filter { if case .chauffer = $0 { false } else { true } } } }
    var chauffes: [Programme] { etat.withLock { $0.demandes.compactMap { if case .chauffer(let p) = $0 { p } else { nil } } } }
    var enCours: Int { etat.withLock { $0.enCours } }
    var maximum: Int { etat.withLock { $0.maximum } }

    func conduire(_ conduite: @escaping @Sendable (DemandeMoteur) -> Conduite) { etat.withLock { $0.conduite = conduite } }
    func rendre(_ controle: Controle) { etat.withLock { $0.controle = controle } }

    func lancer(_ demande: DemandeMoteur) -> AsyncStream<MessageMoteur> {
        AsyncStream { suite in
            let conduite = etat.withLock {
                $0.demandes.append(demande)
                $0.enCours += 1
                $0.maximum = max($0.maximum, $0.enCours)
                return $0.conduite(demande)
            }
            suite.onTermination = { [self] _ in etat.withLock { $0.enCours -= 1 } }
            suite.yield(.avancement(0.5))
            switch conduite {
            case .travailler: travailler(demande, suite)
            case .rester: etat.withLock { $0.retenu = (demande, suite) }
            case .echouer(let code): finir(suite, .echec(code))
            case .mentir: finir(suite, Self.fini)
            }
        }
    }

    /// Le moteur resté en marche finit son travail.
    func laisserFinir() {
        guard let (demande, suite) = etat.withLock({ $0.retenu }) else { return }
        travailler(demande, suite)
    }

    /// Le moteur resté en marche s'arrête sur un échec.
    func faireEchouer() {
        guard let (_, suite) = etat.withLock({ $0.retenu }) else { return }
        finir(suite, .echec(.interne))
    }

    /// Durée comme en rend un moteur coupé par une nuit de veille : elle ne doit servir à rien.
    private static let fini = MessageMoteur.fini(Mesure(secondes: 30_000, picMo: 1, picNeuralMo: 0))

    private func finir(_ suite: Suite, _ message: MessageMoteur) {
        suite.yield(message)
        suite.finish()
    }

    private func travailler(_ demande: DemandeMoteur, _ suite: Suite) {
        do {
            switch demande {
            case .chauffer: break
            case .transcrire(let d): try d.ecrire(Exemples.mots, .mots)
            case .separer(let d, _):
                try d.ecrire(etat.withLock { $0.controle }, .controle)
                try d.ecrire(Exemples.transcription, .transcription)
            case .rediger(let d, let r): try d.ecrire(Banc.compteRendu(r), .compteRendu(version: r.version))
            case .repondre(let q): suite.yield(.reponse(q.passages.first.map { .trouvee(texte: $0.texte, preuves: [$0]) } ?? .pasTrouve))
            }
            finir(suite, Self.fini)
        } catch {
            finir(suite, .echec(.interne))
        }
    }
}

/// Un dossier d'essai complet : réunions, modèles, moteurs, et une file prête à démarrer.
@MainActor final class Banc {
    let racine = URL.temporaryDirectory.appending(path: "preparation-\(UUID().uuidString)", directoryHint: .isDirectory)
    let disque: RangementSurDisque
    let catalogue: Catalogue
    let ecoute = EcoutePilotee()
    let pilote = LanceurPilote()
    let atelier: AtelierLocal
    let manifeste: ManifesteModeles

    var modeles: URL { racine.appending(path: "modeles", directoryHint: .isDirectory) }
    var moteurs: URL { racine.appending(path: "moteurs", directoryHint: .isDirectory) }
    var reunions: URL { racine.appending(path: "reunions", directoryHint: .isDirectory) }

    static let redaction = ManifesteModeles.Redaction(
        chemin: "redaction/modele.gguf", macMinimumGo: 1, contexte: 16384, memoireMo: 4200, questions: true)

    nonisolated static func compteRendu(_ d: DemandeDeRedaction) -> CompteRendu {
        CompteRendu(
            version: d.version, modele: d.modele.id, revision: d.revision, creeLe: Exemples.jour, resume: "Résumé \(d.version)", sujets: [],
            decisions: [], questions: [], taches: [])
    }

    /// `vraisMoteurs` : le programme moteur-factice, copié sous le nom des deux moteurs.
    init(
        vraisMoteurs: Bool = false, redactions: [ManifesteModeles.Redaction] = [Banc.redaction], rangement: (any Rangement)? = nil
    ) throws {
        // Empreinte publiée de la chaîne « abc ».
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let chemins = ["parakeet-v3/a.bin", "voix/a.bin"] + redactions.map(\.chemin)
        manifeste = ManifesteModeles(
            version: "1", transcription: "parakeet-v3", voix: "voix", redactions: redactions,
            fichiers: chemins.map { .init(chemin: $0, octets: 3, sha256: abc) })
        let modeles = racine.appending(path: "modeles"), moteurs = racine.appending(path: "moteurs")
        for chemin in chemins { try Disque.ecrire(Data("abc".utf8), modeles.appending(path: chemin)) }
        try Disque.ecrire(LigneJSON.ecrire(manifeste), modeles.appending(path: "manifeste.json"))
        try Disque.creerDossier(moteurs)
        disque = try RangementSurDisque(racine.appending(path: "reunions"))
        catalogue = Catalogue(rangement ?? disque)
        atelier = AtelierLocal(
            catalogue: catalogue, recherche: RechercheSurDisque(reunions: racine.appending(path: "reunions")), ecoute: ecoute,
            lanceur: vraisMoteurs ? MoteurEnfant(programmes: moteurs, modeles: modeles, manifeste: manifeste) : pilote,
            manifeste: manifeste, modeles: modeles)
        // L'état réel du Mac d'essai ne doit pas décider du résultat.
        atelier.aLaPlace = { _ in true }
        atelier.suitLesAlertes = false
        if vraisMoteurs { for p in Programme.allCases { try poser(Self.produit("moteur-factice"), comme: p) } }
    }

    static func produit(_ nom: String) -> URL {
        Bundle(for: Repere.self).bundleURL.deletingLastPathComponent().appending(path: nom)
    }

    func poser(_ programme: URL, comme p: Programme) throws {
        let place = moteurs.appending(path: p.rawValue)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.copyItem(at: programme, to: place)
    }

    /// Consigne lue par moteur-factice à chaque lancement.
    func consigne(_ texte: String) throws { try Disque.ecrire(Data(texte.utf8), modeles.appending(path: "factice.txt")) }

    /// Une seconde file sur les mêmes fichiers, comme après une fermeture.
    func rouvrir(lanceur: (any LanceurDeMoteur)? = nil, manifeste autre: ManifesteModeles? = nil) -> (atelier: AtelierLocal, catalogue: Catalogue) {
        let c = Catalogue(disque)
        let a = AtelierLocal(
            catalogue: c, recherche: RechercheSurDisque(reunions: reunions), ecoute: ecoute, lanceur: lanceur ?? pilote,
            manifeste: autre ?? manifeste, modeles: modeles)
        a.aLaPlace = { _ in true }
        a.suitLesAlertes = false
        return (a, c)
    }

    /// Réunion acceptée, avec son. `faites` : étapes dont le résultat est déjà sur le disque.
    @discardableResult
    func ajouter(
        ilYA heures: Double = 1, minutes: Double = 10, faites: [EtapePreparation] = [], id: UUID = UUID(),
        _ changer: (inout Reunion) -> Void = { _ in }
    ) throws -> UUID {
        let debut = Date.now - heures * 3600
        var r = Reunion(
            id: id, titre: "Essai", debut: debut, statut: .acceptee,
            prises: [PriseDeSon(numero: 1, debut: debut, prevenusLe: debut, duree: minutes * 60)], noms: [0: "Antoine"])
        changer(&r)
        let d = disque.dossier(r.id)
        for piste in Piste.allCases { try Disque.ecrire(Data("son".utf8), d.url(.son(piste, prise: 1))) }
        if faites.contains(.transcrire) { try d.ecrire(Exemples.mots, .mots) }
        if faites.contains(.separer) {
            try d.ecrire(Exemples.separation, .separation)
            try d.ecrire(Exemples.controle, .controle)
            try d.ecrire(Exemples.transcription, .transcription)
        }
        catalogue.ajouter(r)
        catalogue.relire(r.id)
        return r.id
    }

    func activite(_ id: UUID) -> EtatPreparation.Activite? { atelier.etats[id]?.activite }

    func fermer() async {
        await atelier.arreter()
        try? FileManager.default.removeItem(at: racine)
    }
}

/// Attend un fait, sans deviner un délai. Échoue au bout de 20 s.
@MainActor func attendre(_ quoi: Comment, ligne: SourceLocation = #_sourceLocation, _ vrai: () throws -> Bool) async throws {
    let fin = ContinuousClock.now + .seconds(20)
    while try !vrai() {
        guard ContinuousClock.now < fin else {
            Issue.record("jamais vu : \(quoi)", sourceLocation: ligne)
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(3))
    }
}

/// Une question posée sans l'attendre : un défaut doit faire échouer le test, pas le bloquer.
@MainActor final class QuestionEnCours {
    private var resultat: Result<Reponse, any Error>?
    private var tache: Task<Void, Never>?

    init(_ atelier: AtelierLocal) {
        tache = Task {
            do { resultat = .success(try await atelier.demander("Quel budget ?")) } catch { resultat = .failure(error) }
        }
    }

    func abandonner() { tache?.cancel() }

    func reponse() async throws -> Reponse {
        try await attendre("une réponse") { resultat != nil }
        return try resultat!.get()
    }
}

/// Laisse à la file le temps de lancer ce qu'elle ne devrait pas lancer.
@MainActor func laisserPasser() async throws { try await Task.sleep(for: .milliseconds(60)) }

/// Ce programme retient-il la veille automatique du Mac ? Même source que `pmset -g assertions`.
func macTenuEveille() -> Bool {
    var parProgramme: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsByProcess(&parProgramme) == kIOReturnSuccess,
        let toutes = parProgramme?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
    else { return false }
    return toutes[NSNumber(value: getpid())]?.contains { $0[kIOPMAssertionTypeKey] as? String == kIOPMAssertPreventUserIdleSystemSleep } ?? false
}

/// Programmes lancés par ce programme de test, encore vivants.
func enfants(de parent: pid_t = getpid()) -> [pid_t] {
    var pids = [pid_t](repeating: 0, count: 256)
    let octets = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(parent), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    return pids.prefix(Int(octets) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
}
