@testable import Assemblage
import Noyau
import Testing

@Suite struct ReponsesTests {
    private let a = AssembleurStandard(PetitDictionnaire(), attente: .zero)
    private let reponse = Intervalle(3.35, 4.45)
    private let piste = PisteTranscrite(
        mots: [Mot("Tu", 1, 1.3), Mot("viens", 1.3, 2.8), Mot("?", 2.8, 3.19),
            Mot("Oui,", 3.2, 3.8), Mot("merci.", 3.8, 4.6), Mot("Très", 4.9, 5.3), Mot("bien.", 5.3, 6)],
        paroles: [Intervalle(1, 2.7), Intervalle(3.35, 4.45), Intervalle(5, 6)])

    private func voix(_ reponses: [Intervalle], superposees: [Intervalle] = [], groupe: Bool = false) -> VoixSeparees {
        let tours = [Tour(voix: 1, 1, 2.7), Tour(voix: 1, 5, 6)]
        let variante = Variante(
            tours: groupe ? [tours[0], Tour(voix: 2, 3.35, 4.45), tours[1]] : tours,
            extraits: [1: Intervalle(1, 2.7)])
        return VoixSeparees(variantes: [variante], superpositions: superposees, reponsesBreves: reponses)
    }

    @Test(arguments: [false, true])
    func reponseEtPonctuation(_ groupe: Bool) {
        let mots = MotsTranscrits(moi: piste, autres: .vide)
        let s = a.reunir(distance: .vide, micro: voix([reponse], groupe: groupe), mots, repetitions: [])
        let t = a.assembler(mots, s, vocabulaire: [])
        #expect(t.visibles.map(\.voix) == [1, 2, 1])
        #expect(t.visibles.map(\.texte) == ["Tu viens ?", "Oui, merci.", "Très bien."])
        #expect(s.micro?.first?.extraits[2] == reponse)
    }

    @Test func nePasConfondreUneAutreInterventionAvecLaReponse() {
        let mots = MotsTranscrits(moi: piste, autres: .vide)
        let v = Variante(tours: [Tour(voix: 1, 1, 4.5), Tour(voix: 2, 5, 6)], extraits: [:])
        let micro = VoixSeparees(variantes: [v], reponsesBreves: [reponse])
        let s = a.reunir(distance: .vide, micro: micro, mots, repetitions: [])
        // Ne pas effacer l'autre découpage, où la dernière phrase est déjà dite par une deuxième personne.
        let autre = s.micro?.last
        #expect(autre?.voix(a: 5.5) != autre?.voix(a: 2))
    }

    @Test func uneVoixADistancePeutAussiRepondre() {
        let mots = MotsTranscrits(moi: .vide, autres: piste)
        let s = a.reunir(distance: voix([reponse]), micro: .vide, mots, repetitions: [])
        #expect(a.assembler(mots, s, vocabulaire: []).visibles.map(\.voix) == [1, 2, 1])
    }

    @Test func lesEchosQuiEncadrentLaReponseNeSontPasUneAutreVoixLocale() {
        // Six mots prononcés sur place pour cinq mots d'écho. La voix locale franchit
        // donc le filtre de majorité et le contrôle des deux voisins est décisif.
        let suite = [Mot("Juste", 0, 0.3), Mot("avant", 0.3, 0.6)] + piste.mots
            + [Mot("et", 6.7, 7), Mot("après.", 7, 7.5)]
        let mots = MotsTranscrits(moi: PisteTranscrite(mots: suite, paroles: []), autres: .vide)
        let echos = [Intervalle(1, 3.19), Intervalle(4.9, 6)]
        let s = a.reunir(distance: .vide, micro: voix([reponse]), mots, repetitions: echos)
        let t = a.assembler(mots, s, vocabulaire: [])
        #expect(t.voix == [1])
        #expect(t.visibles.map(\.texte) == ["Juste avant", "Oui, merci.", "et après."])
    }

    @Test func finDeQuestionEtireeSurLaReponse() {
        let bruts = [Mot("Tu", 0, 0.3), Mot("viens ?", 0.4, 1.8), Mot("Oui,", 0.9, 1.1),
            Mot("merci.", 1.1, 1.25), Mot("Bien.", 1.3, 1.6)]
        let mots = MotsTranscrits(moi: PisteTranscrite(mots: bruts, paroles: []), autres: .vide)
        let v = Variante(tours: [Tour(voix: 1, 0, 1.6)], extraits: [:])
        let micro = VoixSeparees(variantes: [v], reponsesBreves: [Intervalle(0.88, 1.26)])
        let s = a.reunir(distance: .vide, micro: micro, mots, repetitions: [])
        let t = a.assembler(mots, s, vocabulaire: [])
        #expect(t.voix == [1] && t.visibles.map(\.texte) == ["Tu viens ? Oui, merci. Bien."])
    }

    @Test func deuxInterventionsSansPreuveDeLaMemeIdentite() {
        let suite = piste.mots + [Mot("Non.", 6.3, 6.7), Mot("Merci.", 7, 8)]
        let mots = MotsTranscrits(moi: PisteTranscrite(mots: suite, paroles: []), autres: .vide)
        let v = Variante(tours: [
            Tour(voix: 1, 1, 3.19), Tour(voix: 2, 3.2, 4.5), Tour(voix: 1, 5, 6),
            Tour(voix: 2, 6.3, 6.7), Tour(voix: 1, 7, 8),
        ], extraits: [:])
        let micro = VoixSeparees(variantes: [v], reponsesBreves: [reponse])
        let s = a.reunir(distance: .vide, micro: micro, mots, repetitions: [])
        #expect(a.assembler(mots, s, vocabulaire: []).voix.count == 1)
        #expect(s.micro?.last?.nombreDeVoix == 2)
    }

    @Test func nePasIsolerUnePauseUnEchoOuUneSuperposition() {
        let mots = MotsTranscrits(moi: piste, autres: .vide)
        for (micro, echos) in [
            (voix([]), []), (voix([Intervalle(2.85, 3.18)]), []),
            (voix([reponse]), [Intervalle(3.1, 4.8)]), (voix([reponse], superposees: [reponse]), []),
        ] {
            let s = a.reunir(distance: .vide, micro: micro, mots, repetitions: echos)
            #expect(a.assembler(mots, s, vocabulaire: []).voix.count == 1)
        }
    }
}
