import Foundation
import Noyau
import Synchronization
import Testing
@testable import Paroles

/// Dossier des modèles. Sans cette variable, ces essais sont passés : ils ouvrent les vrais modèles pendant deux minutes.
private let modeles = ProcessInfo.processInfo.environment["MODELES_REUNIONS"].map { URL(filePath: $0) }

@Suite(.serialized, .enabled(if: modeles != nil, "MODELES_REUNIONS absent"))
struct AvecModelesTests {
    let manifeste: ManifesteModeles
    let dossier = DossierReunion(racine: .temporaryDirectory.appending(path: "paroles-modeles-\(UUID().uuidString)"), id: UUID())
    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }

    static let projet = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    static let equipe = projet.appending(path: "Essais/sons/equipe"), table = projet.appending(path: "Essais/sons/table")

    init() throws { manifeste = try .lire(Self.projet.appending(path: "Ressources/manifeste.json")) }

    struct Verite: Decodable {
        struct Phrase: Decodable { let piste: Piste, debut: Double, fin: Double, texte: String }
        let repliques: [Phrase]
        static func lire(_ reunion: URL = equipe) throws -> [Phrase] {
            try JSONDecoder().decode(Verite.self, from: Data(contentsOf: reunion.appending(path: "verite.json"))).repliques
        }
    }

    /// Passe par le chemin réel : CAF de l'enregistrement, puis WAV préparé.
    func preparer(_ sons: [Float], _ piste: Piste = .autres) throws -> URL {
        let caf = dossier.url(.son(piste, prise: 1)), wav = dossier.url(.prepare(piste))
        try Disque.ecrire(FormatSon.enTete + sons.withUnsafeBytes { Data($0) }, caf)
        _ = try PreparateurWav().preparer(dossier.prises(piste), vers: wav)
        return wav
    }

    func son(_ piste: Piste, _ reunion: URL = equipe) throws -> SonWav { try SonWav(reunion.appending(path: "\(piste.rawValue).wav")) }

    func restes(_ wav: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: wav.deletingLastPathComponent().path).sorted()
    }

    func enMots(_ texte: String) -> [Substring] {
        let chiffres: [Substring: Substring] = [
            "zéro": "0", "un": "1", "une": "1", "deux": "2", "trois": "3", "six": "6", "quinze": "15", "vingt": "20",
        ]
        return texte.lowercased().split { !$0.isLetter && !$0.isNumber }.map { chiffres[$0] ?? $0 }
    }

    /// Mots à ajouter, retirer ou changer pour passer d'un texte à l'autre.
    func erreurs(_ attendu: [Substring], _ lu: [Substring]) -> Int {
        var ligne = Array(0...lu.count)
        for (i, mot) in attendu.enumerated() {
            var diagonale = ligne[0]
            ligne[0] = i + 1
            for j in lu.indices {
                let remplacer = diagonale + (mot == lu[j] ? 0 : 1)
                diagonale = ligne[j + 1]
                ligne[j + 1] = min(remplacer, ligne[j] + 1, ligne[j + 1] + 1)
            }
        }
        return ligne[lu.count]
    }

    @Test(arguments: [(0.0, 52), (-53.0, 60)])
    func leTexteResteJuste(_ baisse: Double, _ permises: Int) async throws {
        defer { nettoyer() }
        let sons = try son(.autres).passage(Intervalle(0, 1000)).map { $0 * Float(pow(10, baisse / 20)) }
        let avancements = Mutex<[Double]>([])
        let piste = try await TranscripteurParakeet(modeles: #require(modeles), manifeste)
            .transcrire(preparer(sons)) { a in avancements.withLock { $0.append(a) } }
        let attendu = enMots(try Verite.lire().filter { $0.piste == .autres }.map(\.texte).joined(separator: " "))
        let faux = erreurs(attendu, enMots(piste.mots.map(\.texte).joined(separator: " ")))
        #expect(attendu.count == 826)
        #expect(faux <= permises, "\(faux) mots faux")
        #expect(zip(piste.mots, piste.mots.dropFirst()).allSatisfy { $0.debut <= $1.debut })
        // La parole est cherchée 5 minutes à la fois : la suite de la piste doit garder sa vraie place.
        #expect(zip(piste.paroles, piste.paroles.dropFirst()).allSatisfy { $0.fin <= $1.debut })
        #expect(avancements.withLock { $0.allSatisfy { (0...1).contains($0) } && $0.count > 4 })
    }

    /// Quatre personnes autour d'un Mac, la plus loin à 12 dB sous la plus proche. Sans relecture : 99 mots faux, et ces phrases
    /// en anglais.
    @Test func unePersonneLoinDuMicroResteEnFrancais() async throws {
        defer { nettoyer() }
        let wav = try preparer(son(.moi, Self.table).passage(Intervalle(0, 1000)), .moi), avancements = Mutex<[Double]>([])
        let piste = try await TranscripteurParakeet(modeles: #require(modeles), manifeste)
            .transcrire(wav) { a in avancements.withLock { $0.append(a) } }
        let phrases = try Verite.lire(Self.table)
        let faux = erreurs(enMots(phrases.map(\.texte).joined(separator: " ")), enMots(piste.mots.map(\.texte).joined(separator: " ")))
        #expect(faux <= 60, "\(faux) mots faux")
        // Chaque mot relu tombe là où il est dit.
        for (dite, lue) in [("On dit ça tous les ans.", "On dit ça tous les ans."), ("L'année dernière, c'était", "c'était la rallonge électrique.")] {
            let p = try #require(phrases.first { $0.texte.hasPrefix(dite) })
            let dits = piste.mots.filter { p.debut - 0.3 <= $0.debut && $0.debut <= p.fin }.map(\.texte).joined(separator: " ")
            #expect(dits.contains(lue), "\(dits)")
        }
        #expect(zip(piste.mots, piste.mots.dropFirst()).allSatisfy { $0.debut <= $1.debut })
        #expect(avancements.withLock { zip($0, $0.dropFirst()).allSatisfy { $0 <= $1 } && $0.last == 1 })
        // Aucun passage relu ne reste sur le disque.
        #expect(try restes(wav) == ["1-moi.caf", "moi.wav"])
    }

    /// Plus de place, ou un dossier devenu illisible : le premier texte reste. Un arrêt, lui, ne laisse pas la relecture finir.
    @Test func uneRelectureImpossibleNeFaitPasEchouerLaReunion() async throws {
        defer { nettoyer() }
        let wav = try preparer(son(.moi, Self.table).passage(Intervalle(0, 1000)), .moi), dossierDuSon = wav.deletingLastPathComponent().path
        let transcripteur = try TranscripteurParakeet(modeles: #require(modeles), manifeste)
        let relu = try await transcripteur.transcrire(wav) { _ in }
        let lecture = Mutex<Task<PisteTranscrite, any Error>?>(nil)
        lecture.withLock { l in
            l = Task { try await transcripteur.transcrire(wav) { a in if a > 0.9 { lecture.withLock { $0?.cancel() } } } }
        }
        await #expect(throws: CancellationError.self) { try await lecture.withLock { $0 }!.value }
        #expect(try restes(wav) == ["1-moi.caf", "moi.wav"])
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dossierDuSon)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dossierDuSon) }
        let premier = try await transcripteur.transcrire(wav) { _ in }
        #expect(premier.paroles == relu.paroles && !premier.mots.isEmpty && premier.mots != relu.mots)
    }

    /// Micro resté fermé, visio non captée, piste absente, ou un seul mot dans toute la réunion.
    @Test func unePisteSansParoleDonneUnResultatVide() async throws {
        defer { nettoyer() }
        let absente = dossier.url(.prepare(.moi))
        _ = try PreparateurWav().preparer([], vers: absente)
        let souffle = (0..<480_000).map { _ in Float.random(in: -0.001...0.001) }
        for wav in [absente, try preparer([Float](repeating: 0, count: 480_000)), try preparer(souffle)] {
            let piste = try await TranscripteurParakeet(modeles: #require(modeles), manifeste).transcrire(wav) { _ in }
            #expect(piste == .vide)
            let voix = try await SeparateurPyannote(modeles: #require(modeles), manifeste)
                .separer(wav, sans: []) { _ in }
            #expect(voix == .vide)
        }
    }

    @Test func unSonIllisibleEstDit() async throws {
        let separateur = try SeparateurPyannote(modeles: #require(modeles), manifeste)
        await #expect(throws: ErreurReunions.moteur(.sonIllisible)) { try await separateur.separer(dossier.url(.prepare(.moi)), sans: []) { _ in } }
    }

    @Test func deuxLecturesEnsembleNeSeGenentPas() async throws {
        defer { nettoyer() }
        let moi = try preparer(try son(.moi).passage(Intervalle(0, 45)), .moi), autres = try preparer(try son(.autres).passage(Intervalle(0, 45)))
        let t = try TranscripteurParakeet(modeles: #require(modeles), manifeste)
        let seules = (try await t.transcrire(moi) { _ in }, try await t.transcrire(autres) { _ in })
        async let a = t.transcrire(moi) { _ in }
        async let b = t.transcrire(autres) { _ in }
        let ensemble = (try await a, try await b)
        #expect(!seules.0.mots.isEmpty && !seules.1.mots.isEmpty)
        #expect(ensemble == seules)
    }

    /// Pris au plus fort d'une phrase : ailleurs, aucune parole n'est repérée et le son n'est pas lu.
    @Test(arguments: [0.16, 0.2, 0.29, 0.3, 0.6, 2])
    func unSonTresCourtNeFaitPasEchouer(_ duree: Double) async throws {
        defer { nettoyer() }
        let phrase = try #require(try Verite.lire().first { $0.piste == .autres && $0.fin - $0.debut > 4 })
        let sons = try son(.autres).passage(Intervalle(phrase.debut, phrase.fin)), n = Int(duree * 16_000)
        func force(_ debut: Int) -> Float { sons[debut..<debut + n].reduce(0) { $0 + $1 * $1 } }
        let debut = try #require(stride(from: 0, to: sons.count - n, by: 800).max { force($0) < force($1) })
        let wav = try preparer(Array(sons[debut..<debut + n]))
        let piste = try await TranscripteurParakeet(modeles: #require(modeles), manifeste).transcrire(wav) { _ in }
        #expect(duree >= 0.3 || piste == .vide)
        _ = try await SeparateurPyannote(modeles: #require(modeles), manifeste)
            .separer(wav, sans: []) { _ in }
    }

    /// Douze phrases du propriétaire du Mac posées sur douze phrases des autres, puis les mêmes l'une après l'autre.
    @Test(arguments: [true, false])
    func lesVoixMeleesSontToutesVues(_ ensemble: Bool) async throws {
        defer { nettoyer() }
        func phrases(_ piste: Piste) throws -> [[Float]] {
            let son = try son(piste)
            return try Verite.lire().filter { $0.piste == piste && $0.fin - $0.debut > 4 }.prefix(12).map { son.passage(Intervalle($0.debut, $0.fin)) }
        }
        var sons: [Float] = [], passages: [Intervalle] = []
        for (a, b) in zip(try phrases(.moi), try phrases(.autres)) {
            let debut = sons.count, decalage = ensemble ? 16_000 : a.count + 8_000
            var bloc = [Float](repeating: 0, count: max(a.count, decalage + b.count))
            for (i, x) in a.enumerated() { bloc[i] += x }
            for (i, x) in b.enumerated() { bloc[decalage + i] += x }
            sons += bloc + [Float](repeating: 0, count: 12_000)
            passages.append(Intervalle(Double(debut) / 16_000, Double(debut + bloc.count) / 16_000))
        }
        let s = try await SeparateurPyannote(modeles: #require(modeles), manifeste)
            .separer(preparer(sons), sans: []) { _ in }
        let vus = passages.filter { p in s.superpositions.contains { $0.debut < p.fin && p.debut < $0.fin } }
        #expect(passages.count == 12)
        #expect(vus.count == (ensemble ? 12 : 0))
    }

    @Test func chaqueVoixAUnExtraitEtRienNEstEcrit() async throws {
        defer { nettoyer() }
        let wav = try preparer(son(.autres).passage(Intervalle(0, 1000)))
        let s = try await SeparateurPyannote(modeles: #require(modeles), manifeste).separer(wav, sans: []) { _ in }
        #expect(s.variantes.map(\.nombreDeVoix) == [3, 4, 5])
        for v in s.variantes {
            #expect(Set(v.extraits.keys) == Set(v.tours.map(\.voix)))
            #expect(v.extraits.values.allSatisfy { $0.duree <= Seuils.extrait })
        }
        let ecrits = FileManager.default.enumerator(at: dossier.url, includingPropertiesForKeys: nil)?
            .compactMap { ($0 as? URL)?.pathExtension }.filter { !$0.isEmpty } ?? []
        #expect(ecrits.sorted() == ["caf", "wav"])
    }

    /// Le modèle lit tout le son : retirer des passages des extraits ne change pas les voix.
    @Test func aucunExtraitNeFaitEntendreUnPassageRetire() async throws {
        defer { nettoyer() }
        let wav = try preparer(son(.autres).passage(Intervalle(0, 120)))
        let separateur = try SeparateurPyannote(modeles: #require(modeles), manifeste)
        let tout = try await separateur.separer(wav, sans: []) { _ in }
        let retires = Set(tout.variantes.flatMap(\.extraits.values)).sorted { $0.debut < $1.debut }
        let reste = try await separateur.separer(wav, sans: retires) { _ in }
        #expect(!retires.isEmpty && reste.variantes.map(\.tours) == tout.variantes.map(\.tours))
        for e in reste.variantes.flatMap(\.extraits.values) { #expect(!retires.contains { $0.debut < e.fin && e.debut < $0.fin }) }
    }
}
