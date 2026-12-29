import FluidAudio
import Foundation
import Noyau
import Synchronization
import Testing
@testable import Paroles

@Suite struct TexteTests {
    func morceau(_ t: String, _ debut: Double, _ fin: Double, _ confiance: Float = 1) -> TokenTiming {
        TokenTiming(token: t, startTime: debut, endTime: fin, confidence: confiance)
    }

    @Test func lesMorceauxDeviennentDesMots() {
        let mots = TranscripteurParakeet.mots(
            [morceau(" bon", 0, 0.2, 0.9), morceau("jour", 0.2, 0.5, 0.7), morceau("▁tous", 0.6, 0.9, 0.8), morceau(".", 0.9, 1)],
            [Intervalle(0, 2)])
        #expect(mots == [Mot("bonjour", 0, 0.5, confiance: 0.7), Mot("tous.", 0.6, 1, confiance: 0.8)])
    }

    @Test func uneEspaceSeuleNEstPasUnMot() {
        let mots = TranscripteurParakeet.mots([morceau(" oui", 0, 0.2), morceau("▁", 0.3, 0.4), morceau(" non", 0.5, 0.8)], [Intervalle(0, 2)])
        #expect(mots.map(\.texte) == ["oui", "non"])
    }

    @Test func laFinDUnMotNeDepassePasLaParole() {
        let mots = TranscripteurParakeet.mots(
            [morceau(" oui", 1, 23), morceau(" non", 30, 52), morceau(" si", 60, 60)], [Intervalle(0, 2), Intervalle(59, 61)])
        #expect(mots.map(\.fin) == [2, 31, 60.05])
    }

    let passages = [Intervalle(0, 5), Intervalle(6, 10), Intervalle(20, 25)]
    func phrase(_ texte: String, _ confiances: [Float]) -> [Mot] {
        zip([1.0, 7, 21], confiances).map { Mot(texte, $0, $0 + 0.5, confiance: $1) }
    }

    @Test func chaquePassageGardeLaLectureLaPlusSure() {
        let choisis = TranscripteurParakeet.choisir(phrase("fr", [0.95, 0.6, 0.9]), phrase("en", [0.7, 0.95, 0.5]), passages)
        #expect(choisis.map(\.texte) == ["fr", "en", "fr"])
        #expect(choisis.map(\.debut) == [1, 7, 21])
    }

    @Test func leFrancaisLEmporteQuandLesDeuxSeValent() {
        let choisis = TranscripteurParakeet.choisir(phrase("fr", [0.876, 0.9, 0.8]), phrase("en", [0.898, 0.961, 0.8]), passages)
        #expect(choisis.map(\.texte) == ["fr", "en", "fr"])
    }

    @Test func unPassageLuUneSeuleFoisEstGarde() {
        let tout = phrase("fr", [0.9, 0.9, 0.9])
        #expect(TranscripteurParakeet.choisir([tout[0]], [tout[2]], passages) == [tout[0], tout[2]])
        #expect(TranscripteurParakeet.choisir(tout, [], passages) == tout)
    }

    /// Un mot tombe parfois entre deux passages de parole : il ne doit pas disparaître.
    @Test func unMotEntreDeuxPassagesResteAvecLePlusProche() {
        let mots = [Mot("un", 5.2, 5.4), Mot("deux", 5.9, 6.2), Mot("trois", 12, 12.3), Mot("quatre", 19, 19.5), Mot("cinq", 26, 27)]
        #expect(TranscripteurParakeet.choisir(mots, [], passages) == mots)
    }

    @Test func unPassageTresPeuSurEstReluSeul() async throws {
        let seul = phrase("fr", [1, 0.73, 0.83])
        var relus: [Intervalle] = []
        let mots = try await TranscripteurParakeet.relire(phrase("en", [0.76, 0.6, 0.74]), passages) { _ in } lireSeul: { p in
            relus.append(p)
            return seul.filter(p.contient)
        }
        #expect(relus == [passages[1], passages[2]])
        // Un peu plus sûre, la troisième relecture ne prouve rien.
        #expect(mots.map(\.texte) == ["en", "fr", "en"])
    }

    /// Le modèle qui saute la voix la plus faible est plus sûr de ce qui reste. Des mots perdus ici et là se rattrapent, pas une phrase.
    @Test(arguments: [([0, 2, 4, 6], "b"), ([0, 1, 2, 3, 4, 5], "b"), ([0, 1, 2, 3, 4], "a"), ([3, 4, 5, 6, 7], "a"), ([0, 1, 5, 6, 7], "a")])
    func uneRelectureQuiPerdUnePhraseNEstPasGardee(_ lus: [Int], _ garde: String) async throws {
        let avant = (0..<8).map { Mot("a", Double($0) / 2, Double($0) / 2 + 0.4, confiance: 0.7) }
        let mots = try await TranscripteurParakeet.relire(avant, passages) { _ in } lireSeul: { _ in
            lus.map { Mot("b", avant[$0].debut, avant[$0].fin) }
        }
        #expect(Set(mots.map(\.texte)) == [garde])
    }

    @Test func laRelectureNePerdAucunMotEtNEnInventePas() async throws {
        let mots = [Mot("un", 5.2, 5.4), Mot("deux", 5.9, 6.2), Mot("trois", 12, 12.3), Mot("quatre", 19, 19.5), Mot("cinq", 26, 27)]
            .map { Mot($0.texte, $0.debut, $0.fin, confiance: 0.2) }
        #expect(try await TranscripteurParakeet.relire(mots, passages) { _ in } lireSeul: { _ in [] } == mots)
        // Un passage sans texte n'est pas relu.
        #expect(try await TranscripteurParakeet.relire([], passages) { _ in } lireSeul: { [Mot("Thank you.", $0.debut, $0.fin)] }.isEmpty)
    }

    /// « On finit. Très bien. » : le repérage range « Très » dans le premier passage. Un seul des deux est relu.
    @Test(arguments: [[Float(1), 1, 1, 0.5], [0.5, 0.5, 0.5, 1]]) func leMotQuiOuvreUnePhraseResteAvecElle(_ confiances: [Float]) async throws {
        let passages = [Intervalle(0, 10), Intervalle(10.1, 20)]
        let avant = zip([("On", 8.0), ("finit.", 8.3), ("Très", 9.8), ("bien.", 10.2)], confiances).map { Mot($0.0, $0.1, $0.1 + 0.2, confiance: $1) }
        let mots = try await TranscripteurParakeet.relire(avant, passages) { _ in } lireSeul: { p in
            p == passages[0] ? [Mot("On", 8, 8.2), Mot("finit.", 8.3, 8.5)] : [Mot("Très", 10.1, 10.2), Mot("bien.", 10.2, 10.4)]
        }
        #expect(mots.map(\.texte) == ["On", "finit.", "Très", "bien."])
    }

    /// Le dernier mot reste dans son passage quand la phrase continue, qu'il est loin du bord, ou que la suite vient après une pause.
    @Test(arguments: [("finit", 9.8, 10.1), ("finit.", 9.4, 10.1), ("finit.", 9.8, 10.8)])
    func leMotQuiNOuvrePasUnePhraseResteASaPlace(_ precedent: String, _ debut: Double, _ suite: Double) async throws {
        let passages = [Intervalle(0, 10), Intervalle(suite, 20)]
        let avant = [Mot("On", 8, 8.2), Mot(precedent, 8.3, 8.5), Mot("tard", debut, debut + 0.2), Mot("bien.", 11, 11.2, confiance: 0.5)]
        let mots = try await TranscripteurParakeet.relire(avant, passages) { _ in } lireSeul: { _ in [Mot("Bien.", 11, 11.2)] }
        #expect(mots.map(\.texte) == ["On", precedent, "tard", "Bien."])
    }

    /// L'extrait commence 0,15 s avant le passage et finit 0,15 s après : le début du mot suivant s'y entend, et le modèle l'étire.
    @Test func unPassageReluGardeSesHeures() {
        let extrait = [
            morceau(" Bon", 0.05, 0.25), morceau(" on", 0.65, 0.85), morceau(" dit", 1.65, 1.85), morceau(" tout.", 4.1, 9), morceau(" Et", 4.3, 9),
        ]
        let mots = TranscripteurParakeet.situer(extrait, depuis: 599.85, dans: Intervalle(600, 604))
        #expect(mots.map(\.texte) == ["Bon", "on", "dit", "tout.", "Et"])
        #expect(zip(mots.map(\.debut), [600, 600.5, 601.5, 603.95, 604]).allSatisfy { abs($0 - $1) < 0.001 })
        #expect(zip(mots.map(\.fin), [600.1, 600.7, 601.7, 604, 604.05]).allSatisfy { abs($0 - $1) < 0.001 })
    }

    @Test func laRelectureAvanceEtSArreteALaDemande() async throws {
        let parts = Mutex<[Double]>([]), mots = phrase("en", [0.5, 0.95, 0.5]), passages = passages
        _ = try await TranscripteurParakeet.relire(mots, passages) { p in parts.withLock { $0.append(p) } } lireSeul: { _ in [] }
        #expect(parts.withLock { $0 } == [1.0 / 3, 2.0 / 3, 1])
        let relus = Mutex(0)
        let lecture = Task {
            try await TranscripteurParakeet.relire(mots, passages) { _ in } lireSeul: { _ in
                relus.withLock { $0 += 1 }
                withUnsafeCurrentTask { $0?.cancel() }
                return []
            }
        }
        await #expect(throws: CancellationError.self) { try await lecture.value }
        #expect(relus.withLock { $0 } == 1)
    }
}

@Suite struct VoixTests {
    func segment(_ voix: String, _ debut: Float, _ fin: Float) -> TimedSpeakerSegment {
        TimedSpeakerSegment(speakerId: voix, startTimeSeconds: debut, endTimeSeconds: fin)
    }

    @Test func lesVoixSontNumeroteesDansLOrdreDuTemps() {
        let tours = SeparateurPyannote.tours([segment("S4", 5, 6), segment("S9", 0, 4), segment("S4", 8, 9), segment("S9", 6, 7)])
        #expect(tours == [Tour(voix: 1, 0, 4), Tour(voix: 2, 5, 6), Tour(voix: 1, 6, 7), Tour(voix: 2, 8, 9)])
    }

    @Test func seulesDeuxVoixDifferentesSeMelent() {
        let melees = SeparateurPyannote.superpositions([
            segment("A", 0, 10), segment("B", 2, 2.4), segment("A", 3, 5), segment("B", 6, 8), segment("C", 7, 9), segment("B", 20, 22),
        ])
        #expect(melees == [Intervalle(6, 9)])
    }

    @Test func lExtraitEstPrisHorsDesVoixMelees() {
        let tours = [Tour(voix: 1, 0, 30), Tour(voix: 2, 30, 34), Tour(voix: 1, 34, 36), Tour(voix: 2, 40, 41)]
        let extraits = SeparateurPyannote.extraits(tours, hors: [Intervalle(4, 6), Intervalle(20, 21), Intervalle(31, 40.5)])
        // Le long tour de la première voix sert encore, entre deux passages mêlés.
        #expect(extraits == [1: Intervalle(6, 14), 2: Intervalle(30, 31)])
    }

    @Test func uneVoixToujoursMeleeAQuandMemeUnExtrait() {
        let tours = [Tour(voix: 1, 2, 5)]
        #expect(SeparateurPyannote.extraits(tours, hors: [Intervalle(0, 9)]) == [1: Intervalle(2, 5)])
        // Une demi-seconde seule ne suffit pas pour reconnaître quelqu'un.
        #expect(SeparateurPyannote.extraits(tours, hors: [Intervalle(2.5, 9)]) == [1: Intervalle(2, 5)])
    }

    /// Au micro, ce passage ferait entendre une personne à distance.
    @Test func aucunExtraitNeToucheUnPassageRetire() {
        let tours = [Tour(voix: 1, 0, 20), Tour(voix: 2, 20, 30), Tour(voix: 3, 40, 41)]
        let retires = [Intervalle(2, 15), Intervalle(20.6, 30), Intervalle(39, 42)]
        // Mêlée ou trop courte, une voix garde ce qui reste d'elle. Entièrement retirée, elle n'a pas d'extrait.
        #expect(SeparateurPyannote.extraits(tours, hors: [Intervalle(18, 20.6)], sans: retires) == [1: Intervalle(15, 18), 2: Intervalle(20, 20.6)])
    }
}
