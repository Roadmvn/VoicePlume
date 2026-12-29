import Assemblage
import Doublures
import Foundation
@testable import moteur_son
import Noyau
import Paroles
import Synchronization
import Testing

/// Rend les mots donnés si la piste contient du son.
private struct FauxTranscripteur: Transcripteur {
    var mots = Exemples.mots

    func transcrire(_ wav: URL, _ avancement: @escaping Avancement) async throws -> PisteTranscrite {
        avancement(1)
        guard try SonWav(wav).passage(Intervalle(0, 60)).contains(where: { abs($0) > 0.01 }) else { return .vide }
        return mots[wav.piste]
    }
}

/// Rend les voix données et note ce qu'on lui demande.
private final class FauxSeparateur: SeparateurDeVoix {
    let demandes = Mutex<[Piste: [Intervalle]]>([:])
    private let voix: [Piste: VoixSeparees]

    init(micro: [Variante] = [une], distance: [Variante] = Exemples.separation.variantes) {
        voix = [.moi: VoixSeparees(variantes: micro), .autres: VoixSeparees(variantes: distance)]
    }

    /// Une seule personne au micro, à identifier.
    static let une = Variante(tours: [Tour(voix: 1, 34, 41)], extraits: [1: Intervalle(34, 41)])

    func separer(_ wav: URL, sans passages: [Intervalle], _ avancement: @escaping Avancement) async throws -> VoixSeparees {
        demandes.withLock { $0[wav.piste] = passages }
        for part in [0.5, 1] { avancement(part) }
        return voix[wav.piste]!
    }
}

private extension URL {
    var piste: Piste { Piste(rawValue: deletingPathExtension().lastPathComponent)! }
}

/// Le vrai préparateur et le vrai assembleur, sans aucun modèle.
struct EtapesTests {
    let dossier = DossierReunion(.temporaryDirectory.appending(path: "moteur-son-\(UUID().uuidString)", directoryHint: .isDirectory))

    /// 60 s de son, ou de silence. Le volume change au hasard, autrement sur chaque piste : sinon le micro passerait pour un écho.
    func enregistrer(_ piste: Piste, muette: Bool = false, echo: Bool = false) throws {
        let pas = piste == .moi && !echo ? 7919 : 104_729
        let sons = (0..<60 * FormatSon.cadence).map { n in
            muette ? 0 : Float(0.3 * sin(Double(n) / 10) * Double(n / 160 * pas % 97) / 97)
        }
        try Disque.ecrire(FormatSon.enTete + sons.withUnsafeBytes { Data($0) }, dossier.url(.son(piste, prise: 1)))
    }

    private func toutFaire(
        _ mots: MotsTranscrits = Exemples.mots, _ separateur: FauxSeparateur = FauxSeparateur(), _ avancement: @escaping Avancement = { _ in }
    ) async throws {
        try preparer(dossier, PreparateurWav())
        try await transcrire(dossier, FauxTranscripteur(mots: mots)) { _ in }
        try await separer(dossier, separateur, AssembleurStandard(), [], avancement)
    }

    /// Noms des extraits gardés sur le disque.
    func extraits() -> Set<String> {
        let voix = dossier.url(.extrait(.moi, Intervalle(0, 1))).deletingLastPathComponent()
        return Set((try? FileManager.default.contentsOfDirectory(atPath: voix.path)) ?? [])
    }

    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url) }

    @Test func lesDeuxPistesDonnentUneTranscription() async throws {
        defer { nettoyer() }
        for piste in Piste.allCases { try enregistrer(piste) }
        let parts = Mutex<[Double]>([])
        try preparer(dossier, PreparateurWav())
        try await transcrire(dossier, FauxTranscripteur()) { p in parts.withLock { $0.append(p) } }
        #expect(parts.withLock { $0 } == [0.55, 1])
        #expect(try dossier.lire(MotsTranscrits.self, .mots) == Exemples.mots)
        #expect(!dossier.existe(.transcription))

        parts.withLock { $0 = [] }
        try await separer(dossier, FauxSeparateur(), AssembleurStandard(), []) { p in parts.withLock { $0.append(p) } }
        #expect(parts.withLock { $0 } == [0.225, 0.45, 0.675, 0.9])
        let s = try dossier.lire(Separation.self, .separation)
        #expect(s.variantes.first == Exemples.separation.variantes.first)
        #expect(s.variantes[1].nombreDeVoix == 4 && s.variantes[1].extraits[5] == Intervalle(110, 117))
        let controle = try dossier.lire(Controle.self, .controle)
        #expect(controle.pistesVides.isEmpty && controle.voix == 2)
        #expect(try dossier.lire(Transcription.self, .transcription).voix == [1, 4])
        // Toutes les voix, y compris celle du micro et celle d'un autre découpage.
        #expect(extraits() == ["moi-34000-41000.wav", "37900-45900.wav", "302000-310000.wav", "49900-51400.wav", "110000-117000.wav"])
    }

    /// Trois personnes, 15 s et 30 mots chacune. Le séparateur en entend aussi une quatrième.
    @Test func autourDuneTableChaqueVoixASonExtraitEtLeSonDuMacNEstPasCalcule() async throws {
        defer { nettoyer() }
        try enregistrer(.moi)
        func variante(_ bornes: [Double]) -> Variante {
            let tours = zip(bornes, bornes.dropFirst()).enumerated().map { Tour(voix: $0 + 1, $1.0, $1.1) }
            return Variante(tours: tours, extraits: Dictionary(uniqueKeysWithValues: tours.map { ($0.voix, Intervalle($0.debut, $0.debut + 5)) }))
        }
        let mots = PisteTranscrite(mots: (0..<90).map { Mot("mot", Double($0) / 2, Double($0) / 2 + 0.4) }, paroles: [Intervalle(0, 45)])
        let separateur = FauxSeparateur(micro: [variante([0, 15, 30, 45]), variante([0, 15, 30, 37, 45])]), parts = Mutex<[Double]>([])
        try await toutFaire(MotsTranscrits(moi: mots, autres: .vide), separateur) { p in parts.withLock { $0.append(p) } }
        #expect(separateur.demandes.withLock { $0 } == [.moi: []])
        #expect(parts.withLock { $0 } == [0.45, 0.9])
        #expect(try dossier.lire(Transcription.self, .transcription).repliques.map(\.voix) == [1, 2, 3])
        #expect(try dossier.lire(Controle.self, .controle).voix == 3)
        #expect(extraits() == ["moi-0-5000.wav", "moi-15000-20000.wav", "moi-30000-35000.wav", "moi-37000-42000.wav"])
        #expect(try SonWav(dossier.url(.extrait(.moi, Intervalle(15, 20)))).duree == 5)
    }

    /// Le micro reprend le son du Mac : aucun de ses extraits ne doit faire entendre cette personne.
    @Test func lesRepetitionsSontInterditesAuxExtraitsDuMicroSeulement() async throws {
        defer { nettoyer() }
        try enregistrer(.autres)
        try enregistrer(.moi, echo: true)
        let separateur = FauxSeparateur(), dit = Exemples.mots.autres
        try await toutFaire(MotsTranscrits(moi: dit, autres: dit), separateur)
        let retires = try #require(separateur.demandes.withLock { $0[.moi] })
        #expect(retires.contains { $0.debut == 38.6 && $0.fin == 40.2 })
        #expect(separateur.demandes.withLock { $0[.autres] } == [])
        #expect(try dossier.lire(Separation.self, .separation).repetitions == retires)
        #expect(try dossier.lire(Transcription.self, .transcription).repliques.contains { $0.echo && $0.texte.hasSuffix("presque prêt.") })
    }

    /// Sans cela, l'écran l'afficherait sans pouvoir la garder : elle disparaîtrait avec un nouveau découpage des voix.
    @Test func uneReponseQueSeulLeMicroAEcriteRejointLesMotsDitsADistance() async throws {
        defer { nettoyer() }
        try enregistrer(.autres)
        try enregistrer(.moi, echo: true)
        let dit = Exemples.mots.autres, reponse = Mot("D'accord.", 45, 45.6)
        try await toutFaire(MotsTranscrits(moi: PisteTranscrite(mots: dit.mots + [reponse], paroles: dit.paroles), autres: dit))
        let mots = try dossier.lire(MotsTranscrits.self, .mots)
        #expect(mots.autres.mots == dit.mots + [reponse])
        #expect(try dossier.lire(Transcription.self, .transcription).visibles.last?.texte.hasSuffix("D'accord.") == true)
        // Une préparation reprise après un arrêt n'ajoute rien de plus.
        try await separer(dossier, FauxSeparateur(), AssembleurStandard(), []) { _ in }
        #expect(try dossier.lire(MotsTranscrits.self, .mots) == mots)
    }

    enum Manque: CaseIterable { case visioMuette, visioAbsente, microMuet, microAbsent }

    @Test(arguments: Manque.allCases) func unePisteSansParoleEstSignaleeSansEchec(_ manque: Manque) async throws {
        defer { nettoyer() }
        let vide: Piste = [.visioMuette, .visioAbsente].contains(manque) ? .autres : .moi
        try enregistrer(vide == .moi ? .autres : .moi)
        if [.visioMuette, .microMuet].contains(manque) { try enregistrer(vide, muette: true) }
        try await toutFaire()
        let controle = try dossier.lire(Controle.self, .controle)
        #expect(controle.pistesVides == [vide])
        let repliques = try dossier.lire(Transcription.self, .transcription).repliques
        #expect(!repliques.isEmpty && repliques.allSatisfy { $0.piste != vide })
    }

    /// Un disque plein ou un arrêt avant la fin ne doit jamais laisser croire que l'étape est finie.
    @Test(arguments: [DossierReunion.Fichier.separation, .controle])
    func laTranscriptionNExistePasTantQueLeResteManque(_ refuse: DossierReunion.Fichier) async throws {
        defer { nettoyer() }
        for piste in Piste.allCases { try enregistrer(piste) }
        // Un dossier à la place du fichier : l'écriture échoue.
        try Disque.creerDossier(dossier.url(refuse).appending(path: "occupe"))
        await #expect(throws: ErreurReunions.ecritureImpossible) { try await toutFaire() }
        #expect(!dossier.existe(.transcription))
    }

    @Test func unSonIllisibleEstDit() throws {
        defer { nettoyer() }
        try FileManager.default.createDirectory(at: dossier.url(.son(.moi, prise: 1)), withIntermediateDirectories: true)
        #expect(throws: ErreurReunions.moteur(.sonIllisible)) { try preparer(dossier, PreparateurWav()) }
    }

    /// Sans ce contrôle, il devient du bruit et la réunion paraît transcrite.
    @Test func unSonDUnAutreFormatEstRefuse() throws {
        defer { nettoyer() }
        try enregistrer(.moi)
        try Disque.ecrire(SonWav.enTete(echantillons: 16_000) + Data(repeating: 40, count: 32_000), dossier.url(.son(.autres, prise: 1)))
        #expect(throws: ErreurReunions.moteur(.sonIllisible)) { try preparer(dossier, PreparateurWav()) }
    }

    @Test(arguments: [0, 30, FormatSon.enTete.count]) func unePisteCoupeeDesLeDepartEstVide(_ octets: Int) async throws {
        defer { nettoyer() }
        try enregistrer(.autres)
        try Disque.ecrire(FormatSon.enTete.prefix(octets), dossier.url(.son(.moi, prise: 1)))
        try await toutFaire()
        #expect(try dossier.lire(Controle.self, .controle).pistesVides == [.moi])
    }

    @Test func sansAucunePriseRienNEstEcrit() {
        #expect(throws: ErreurReunions.moteur(.sonIllisible)) { try preparer(dossier, PreparateurWav()) }
        #expect(!FileManager.default.fileExists(atPath: dossier.url.path))
    }
}
