import Foundation
import Noyau
import Testing

@Suite struct SelectionTests {
    private let r = Replique(
        numero: 7, piste: .moi, voix: 1, debut: 1, fin: 7, texte: "Écoute. Ça va ? J’arrive 👋🏾.", confiance: 0.72)
    private let mots = [
        Mot("Écoute.", 1, 2), Mot("Ça", 2, 2.2), Mot("va", 2.2, 3.2), Mot("?", 3.2, 4),
        Mot("J’arrive", 4, 6), Mot("👋🏾.", 6, 7),
    ]

    @Test(arguments: ["Écoute.", "Ça va ?", "J’arrive 👋🏾.", "👋🏾.", "Écoute. Ça va ? J’arrive 👋🏾."])
    func voixDesMots(_ texte: String) throws {
        let plage = try #require(r.texte.range(of: texte))
        let parties = try #require(r.attribuer(plage, a: 2, libre: 9, mots: mots))
        #expect(parties.map(\.texte).joined() == r.texte)
        #expect(parties.first?.debut == 1 && parties.last?.fin == 7)
        #expect(parties.allSatisfy { $0.piste == r.piste && $0.fin > $0.debut && $0.confiance == r.confiance })
        #expect(Set(parties.map(\.numero)).count == parties.count)
        #expect(zip(parties, parties.dropFirst()).allSatisfy { $0.fin <= $1.debut })
        #expect(parties.filter { $0.voix == 2 }.map { $0.texte.trimmingCharacters(in: .whitespaces) } == [texte])
        #expect(parties.allSatisfy { $0.origineEstimee == nil })
        if texte == "Ça va ?" {
            #expect(parties.map(\.voix) == [1, 2, 1])
            #expect(parties.map(\.debut) == [1, 2, 4] && parties.map(\.fin) == [2, 4, 7])
            let t = Transcription(repliques: parties.filter { $0.voix == 1 })
            let bruts = MotsTranscrits(moi: PisteTranscrite(mots: mots, paroles: []), autres: .vide)
            #expect(bruts.encoreDans(t).moi.mots.map(\.texte) == ["Écoute.", "J’arrive", "👋🏾."])
        }
    }

    @Test(arguments: ["Oui.", "Oui !", "« Oui ! »"])
    func laPonctuationNeParlePasSeule(_ texte: String) throws {
        let r = Replique(numero: 1, piste: .moi, voix: 1, debut: 0, fin: 2, texte: texte)
        let oui = try #require(texte.range(of: "Oui"))
        let signe = texte.index(before: texte.endIndex)..<texte.endIndex
        for bruts in [[], [Mot(texte, 0, 2)]] {
            let parties = try #require(r.attribuer(oui, a: 2, libre: 2, mots: bruts))
            #expect(parties.map(\.voix) == [2] && parties.first?.texte == texte)
            #expect(r.attribuer(signe, a: 2, libre: 2, mots: bruts) == nil)
        }
    }

    @Test(arguments: ["Avant Oui", "Oui merci", "merci"])
    func repereCommunADeuxMots(_ texte: String) throws {
        let r = Replique(numero: 1, piste: .moi, voix: 1, debut: 0, fin: 3, texte: "Avant Oui merci Après")
        let bruts = PisteTranscrite(
            mots: [Mot("Avant", 0, 0.6), Mot("Oui", 1, 1.1), Mot("merci", 1, 1.4), Mot("Après", 2, 3)], paroles: [])
        let plage = try #require(r.texte.range(of: texte))
        let parties = try #require(r.attribuer(plage, a: 2, libre: 2, mots: bruts.motsSansDeborder))
        #expect(parties.map(\.texte).joined() == r.texte)
        #expect(parties.allSatisfy { $0.origineEstimee == Intervalle(0, 3) })
        let t = Transcription(repliques: parties.filter { $0.voix == 1 })
        let m = MotsTranscrits(moi: bruts, autres: .vide)
        #expect(m.encoreDans(t).moi.mots.isEmpty)
        #expect(t.fragmentsIncomplets(.moi) == [Intervalle(0, 3)])
    }

    @Test func sansSelectionNiChangement() throws {
        let vide = r.texte.startIndex..<r.texte.startIndex
        #expect(r.attribuer(vide, a: 2, libre: 9, mots: []) == nil)
        let espace = try #require(r.texte.range(of: " "))
        #expect(r.attribuer(espace, a: 2, libre: 9, mots: []) == nil)
        #expect(r.attribuer(r.texte.startIndex..<r.texte.endIndex, a: r.voix, libre: 9, mots: []) == nil)
    }

    @Test func vocabulaireEtTexteRetouche() throws {
        let mot = Remplacement(origine: "or di", mot: "Ordi", place: 6)
        var parole = Replique(numero: 1, piste: .autres, voix: 2, debut: 0, fin: 8, texte: "Oui ! Ordi ici.", remplacements: [mot])
        parole.corriger("Oui ! Ordi là.")
        let plage = try #require(parole.texte.range(of: "Ordi"))
        var parties = try #require(parole.attribuer(plage, a: 3, libre: 2, mots: []))
        #expect(parties.map(\.texte).joined() == parole.texte)
        #expect(parties.allSatisfy { $0.corrigee == true })
        #expect(parties.flatMap(\.remplacements).count == 1)
        let deplace = try #require(parties[1].remplacements.first)
        #expect(deplace.place == 0)
        parties[1].retablir(deplace)
        #expect(parties.map(\.texte).joined() == "Oui ! or di là.")
    }

    @Test func supprimerUnePartieDontLesHeuresSontEstimees() throws {
        var retouchee = r
        retouchee.corriger("Très longue phrase ajoutée à la main. Ça va ? J’arrive 👋🏾.")
        let plage = try #require(retouchee.texte.range(of: "Ça va ?"))
        let parties = try #require(retouchee.attribuer(plage, a: 2, libre: 9, mots: mots))
        let bruts = MotsTranscrits(moi: PisteTranscrite(mots: mots, paroles: []), autres: .vide)
        #expect(bruts.encoreDans(Transcription(repliques: parties)) == bruts)
        let apres = Transcription(repliques: parties.filter { $0.voix == 1 })
        #expect(bruts.encoreDans(apres).moi.mots.isEmpty)
        #expect(!apres.fragmentsIncomplets(.moi).isEmpty)
    }
}
