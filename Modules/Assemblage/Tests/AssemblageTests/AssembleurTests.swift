@testable import Assemblage
import Foundation
import Noyau
import Testing

@Suite struct AssembleurTests {
    private let a = AssembleurStandard(PetitDictionnaire(), attente: .zero)
    private func variante(_ tours: Tour...) -> Variante { Variante(tours: tours, extraits: [:]) }

    // MARK: Voix

    @Test(arguments: [
        (1.0, 1),  // pendant la voix 1
        (2.4, 1),  // dans le silence, plus près de la fin de la voix 1
        (4.6, 2),  // dans le silence, plus près du début de la voix 2
        (5.5, 2),
        (7.2, 3),  // la voix 3 coupe la voix 2
        (0.0, 1),  // avant tout le monde
        (30.0, 2),  // après tout le monde
    ])
    func chaqueMotVaALaVoixQuiParleOuALaPlusProche(milieu: Double, voix: Int) {
        let v = variante(Tour(voix: 1, 0.2, 2), Tour(voix: 2, 5, 7), Tour(voix: 3, 7, 8), Tour(voix: 2, 8, 9))
        let mots = piste([Mot("oui", milieu - 0.1, milieu + 0.1)])
        for p in Piste.allCases {
            let m = MotsTranscrits(moi: p == .moi ? mots : .vide, autres: p == .autres ? mots : .vide)
            let s = Separation(variantes: [p == .autres ? v : personne], micro: [p == .moi ? v : personne])
            #expect(a.assembler(m, s, vocabulaire: []).repliques.map(\.voix) == [voix])
        }
    }

    @Test func uneRepliqueSArreteAuChangementDeVoixOuApresUnSilence() {
        let s = Separation(variantes: [variante(Tour(voix: 1, 0, 1), Tour(voix: 2, 1, 10))])
        let m = [Mot("Tu", 0, 0.3, confiance: 1), Mot("viens ?", 0.4, 0.8, confiance: 0.5), Mot("Oui.", 1.1, 1.4), Mot("Demain.", 4, 4.5)]
        let t = a.assembler(autres(m), s, vocabulaire: [])
        #expect(t.repliques.map(\.texte) == ["Tu viens ?", "Oui.", "Demain."])
        #expect(t.repliques.map(\.numero) == [1, 2, 3])
        #expect(t.repliques.map(\.voix) == [1, 2, 2])
        #expect(t.repliques[0].debut == 0 && t.repliques[0].fin == 0.8 && t.repliques[0].confiance == 0.75)
    }

    // MARK: Voix du micro

    /// Trois personnes autour de la table, trente mots chacune. La seconde variante en entend une quatrième.
    private let table = (
        mots: piste((0..<90).map { Mot("mot\($0)", Double($0) / 3, Double($0) / 3 + 0.2) }),
        voix: VoixSeparees(
            variantes: [
                Variante(tours: [Tour(voix: 1, 0, 10), Tour(voix: 2, 10, 20), Tour(voix: 3, 20, 30)], extraits: [1: Intervalle(0, 8)]),
                Variante(tours: [Tour(voix: 1, 0, 10), Tour(voix: 2, 10, 20), Tour(voix: 3, 20, 25), Tour(voix: 4, 25, 30)], extraits: [:]),
            ],
            superpositions: [Intervalle(9, 10)]))

    @Test func plusieursPersonnesAutourDuneTableOntChacuneLeurVoix() {
        let m = MotsTranscrits(moi: table.mots, autres: .vide), s = a.reunir(distance: .vide, micro: table.voix, m, repetitions: [])
        let t = a.assembler(m, s, vocabulaire: [])
        #expect(t.repliques.map(\.voix) == [1, 2, 3])
        #expect(t.repliques.allSatisfy { $0.piste == .moi })
        let c = a.controler(m, s, t)
        #expect(c.voix == 3 && c.pistesVides == [.autres])
        #expect(c.aRelire == [.init(.moi, Intervalle(9, 10), .voixMelees)])
    }

    /// Un mot par seconde, `nombres[i]` mots de suite pour la voix i + 1. `repetes` : combien des derniers mots répètent le son du Mac.
    /// Le séparateur rend deux fois le même découpage.
    private func reunir(_ nombres: Int..., repetes: Int = 0) -> (mots: MotsTranscrits, separation: Separation) {
        var tours: [Tour] = []
        for (i, n) in nombres.enumerated() {
            let debut = tours.last?.fin ?? 0
            tours.append(Tour(voix: i + 1, debut, debut + Double(n)))
        }
        let fin = tours.last!.fin, v = Variante(tours: tours, extraits: [:])
        let m = MotsTranscrits(moi: piste((0..<Int(fin)).map { Mot("mot", Double($0), Double($0) + 0.5) }), autres: .vide)
        let echo = repetes > 0 ? [Intervalle(fin - Double(repetes), fin)] : []
        return (m, a.reunir(distance: .vide, micro: VoixSeparees(variantes: [v, v]), m, repetitions: echo))
    }

    @Test func uneVoixBrevePeutEtreRetrouveeSansDevinerLeNom() {
        let (m, s) = reunir(100, Seuils.motsDUneVoix - 1)
        #expect(s.variantes(.moi).map(\.nombreDeVoix) == [1, 2, 2])
        let t = a.assembler(m, s, vocabulaire: [])
        #expect(t.voix == [1])
        #expect(a.controler(m, s, t).voix == 1)
        // « Il manque quelqu'un » la retrouve.
        #expect(a.changer(t, .moi, variante: 1, m, s, vocabulaire: []).voix == [2, 3])
    }

    /// Même dans une longue réunion : un seuil en pourcentage effacerait cette personne.
    @Test func unePersonneDiscreteGardeSaVoix() {
        let (m, s) = reunir(2000, Seuils.motsDUneVoix)
        #expect(s.variantes(.moi).map(\.nombreDeVoix) == [2, 2])
        #expect(a.assembler(m, s, vocabulaire: []).voix == [1, 2])
    }

    /// Les mots de la voix retirée vont à la plus proche.
    @Test func laVoixTropBrevePartEtLesAutresRestent() {
        let (m, s) = reunir(100, 6, 50)
        #expect(s.variantes(.moi)[0].tours.map(\.debut) == [0, 106])
        #expect(a.assembler(m, s, vocabulaire: []).repliques.map(\.debut) == [0, 103])
    }

    @Test func uneReunionTresCourteResteAnonyme() {
        let (m, s) = reunir(5, 8, 3)
        #expect(s.variantes(.moi).map(\.nombreDeVoix) == [1, 3, 3])
        #expect(a.assembler(m, s, vocabulaire: []).voix == [1])
        // Une seule voix trouvée, même brève : rien de plus à proposer.
        #expect(reunir(5).separation.variantes(.moi).map(\.nombreDeVoix) == [1, 1])
    }

    /// Une personne à distance reprise par le micro n'est dans aucune variante. Un peu d'écho ne chasse pas quelqu'un de la pièce.
    @Test(arguments: [(30, [1, 1], [1]), (29, [2, 2], [1, 2])]) func uneVoixADistanceEstRetireeDuMicro(repetes: Int, nombres: [Int], voix: [Int]) {
        let (m, s) = reunir(100, 60, repetes: repetes)
        #expect(s.variantes(.moi).map(\.nombreDeVoix) == nombres)
        let t = a.assembler(m, s, vocabulaire: [])
        #expect(t.voix == voix)
        #expect(t.repliques.filter(\.echo).map(\.debut) == [Double(160 - repetes)])
    }

    /// Les mots non répétés restent anonymes même si le micro a surtout reçu l’écho.
    @Test func lesMotsRestantsNeSontPasAttribuesAuProprietaire() {
        let (m, s) = reunir(60, repetes: 55)
        #expect(s.variantes(.moi).allSatisfy { $0.nombreDeVoix == 0 })
        #expect(a.assembler(m, s, vocabulaire: []).voix == [1])
    }

    /// Là où le micro répète le son du Mac, deux voix se mêlent toujours : la piste du Mac le dit déjà.
    @Test func lesVoixMeleesDUneRepetitionNeSontPasSignalees() {
        let m = MotsTranscrits(moi: table.mots, autres: .vide)
        let voix = VoixSeparees(variantes: table.voix.variantes, superpositions: [Intervalle(1, 2), Intervalle(5, 6.5), Intervalle(9, 10)])
        #expect(a.reunir(distance: .vide, micro: voix, m, repetitions: [Intervalle(3, 6)]).superpositions(.moi) == [Intervalle(1, 2), Intervalle(9, 10)])
    }

    /// Une phrase répétée au milieu de la première personne, et la deuxième phrase commence là où elle finit.
    @Test func seulsLesMotsRepetesSontMasquesEtNOntPasDeVoix() {
        let m = MotsTranscrits(moi: table.mots, autres: .vide)
        let s = a.reunir(distance: .vide, micro: table.voix, m, repetitions: [Intervalle(3, 6)])
        let repliques = a.assembler(m, s, vocabulaire: []).repliques
        #expect(repliques.map(\.debut) == [0, 3, 6, 10, 20])
        #expect(repliques.map(\.echo) == [false, true, false, false, false])
        #expect(repliques.map(\.voix) == [1, 0, 1, 2, 3])
    }

    @Test func unMotIsoleSurLeSonDuMacNePrendPasLaVoixDeQuelquUnDansLaPiece() {
        let m = MotsTranscrits(moi: table.mots, autres: piste([Mot("Allô.", 5, 5.3)]))
        let s = a.reunir(distance: .vide, micro: table.voix, m, repetitions: [])
        let isole = a.assembler(m, s, vocabulaire: []).repliques.first { $0.piste == .autres }
        #expect(isole?.voix == 5)
        // Aucun tour identifiable sur les deux pistes. Les deux voix de repli restent distinctes.
        #expect(a.assembler(m, Separation(variantes: [personne], micro: [personne]), vocabulaire: []).voix == [1, 2])
    }

    // MARK: Changer de regroupement

    @Test func changerUnePisteGardeLAutreTelleQuelle() throws {
        let m = MotsTranscrits(
            moi: table.mots, autres: piste(mots("Bonjour Oazu", depuis: 40) + mots("Merci beaucoup", depuis: 46)))
        let distance = VoixSeparees(variantes: [
            variante(Tour(voix: 1, 40, 49)), variante(Tour(voix: 2, 40, 45), Tour(voix: 1, 45.5, 47)),
        ])
        let s = a.reunir(distance: distance, micro: table.voix, m, repetitions: [])
        var avant = a.assembler(m, s, vocabulaire: [])
        #expect(avant.voix == [1, 2, 3, 4])
        for i in avant.repliques.indices { avant.repliques[i].corriger("retapé \(i)") }

        let distanceRefaite = a.changer(avant, .autres, variante: 1, m, s, vocabulaire: [Terme("Wazuh")])
        #expect(distanceRefaite.variante == 1 && distanceRefaite.variante(.moi) == 0)
        #expect(distanceRefaite.repliques.map(\.texte) == ["retapé 0", "retapé 1", "retapé 2", "Bonjour Wazuh", "Merci beaucoup"])
        #expect(distanceRefaite.repliques.map(\.voix) == [2, 3, 4, 5, 6])
        #expect(distanceRefaite.repliques.map(\.corrigee) == [true, true, true, nil, nil])
        #expect(distanceRefaite.repliques.map(\.numero) == [1, 2, 3, 4, 5])

        let microRefait = a.changer(avant, .moi, variante: 1, m, s, vocabulaire: [])
        #expect(microRefait.variante == 0 && microRefait.variante(.moi) == 1)
        #expect(microRefait.repliques.map(\.voix) == [2, 3, 4, 7, 1, 1])
        // Seul leur numéro change : tout ce que la personne y a corrigé reste.
        var intactes = Array(avant.repliques.suffix(2))
        for i in intactes.indices { intactes[i].numero += 1 }
        #expect(Array(microRefait.repliques.suffix(2)) == intactes)
        #expect(microRefait.repliques.prefix(4).allSatisfy { $0.corrigee == nil && $0.piste == .moi })
    }

    @Test func unPassageEffaceNeSEcoutePasEntreDeuxMotsReunis() {
        let v = variante(Tour(voix: 1, 0, 3)), autre = variante(Tour(voix: 1, 0, 1), Tour(voix: 2, 1.1, 3))
        let s = Separation(variantes: [v, autre])
        let mots = MotsTranscrits(moi: .vide, autres: piste([
            Mot("Avant", 0, 0.3), Mot("effacé", 0.3, 0.7), Mot("après.", 0.7, 1), Mot("Fin.", 1.1, 3),
        ]))
        let t = Transcription(repliques: [
            Replique(numero: 1, piste: .autres, voix: 1, debut: 0, fin: 0.3, texte: "Avant"),
            Replique(numero: 2, piste: .autres, voix: 1, debut: 0.7, fin: 3, texte: "après. Fin."),
        ])
        let apres = a.changer(t, .autres, variante: 1, mots.encoreDans(t), s, vocabulaire: [])
        #expect(apres.visibles.map(\.texte) == ["Avant", "après.", "Fin."])
        #expect(!apres.visibles.contains { $0.debut < 0.7 && $0.fin > 0.3 })
    }

    @Test func unPassageSupprimeNeRevientPasAvecUnAutreDecoupage() {
        let m = MotsTranscrits(moi: table.mots, autres: .vide), s = a.reunir(distance: .vide, micro: table.voix, m, repetitions: [])
        var t = a.assembler(m, s, vocabulaire: [])
        t.repliques.remove(at: 1)
        let refaite = a.changer(t, .moi, variante: 1, m.encoreDans(t), s, vocabulaire: [])
        #expect(refaite.repliques.map(\.debut) == [0, 20, 25])
    }

    /// Le dernier mot d'une personne est étiré sur le premier de la suivante. Supprimer l'une n'en laisse rien, et n'enlève rien à l'autre.
    @Test func unMotEtireNeRetientPasCeluiDuPassageSuivant() {
        let bruts = [Mot("Tu", 0, 0.3), Mot("viens ?", 0.4, 2), Mot("Oui.", 0.9, 1.1), Mot("Demain.", 1.3, 1.5)]
        let m = MotsTranscrits(moi: piste(bruts), autres: .vide)
        let s = Separation(variantes: [personne], micro: [variante(Tour(voix: 1, 0, 0.9), Tour(voix: 2, 0.9, 1.1), Tour(voix: 1, 1.1, 2))])
        let t = a.assembler(m, s, vocabulaire: [])
        #expect(t.repliques.map(\.texte) == ["Tu viens ?", "Oui.", "Demain."])
        for r in t.repliques {
            var reste = t
            reste.repliques.removeAll { $0 == r }
            #expect(m.encoreDans(reste).moi.mots.map(\.texte).joined(separator: " ") == reste.repliques.map(\.texte).joined(separator: " "))
        }
    }

    /// Un mot étiré sur le suivant, et une autre voix juste avant lui. Son milieu entier dit sa voix, comme dans « Qui parle ? » :
    /// raccourci avant, il irait à l'autre.
    @Test func laVoixDUnMotEtireSeLitSurLeMotEntier() {
        let m = autres([Mot("Demain", 1, 3), Mot("matin.", 1.4, 1.8)])
        let s = Separation(variantes: [variante(Tour(voix: 1, 0, 1.3), Tour(voix: 2, 1.3, 4))])
        let repliques = a.assembler(m, s, vocabulaire: []).repliques
        #expect(repliques.map(\.texte) == ["Demain matin."] && repliques.map(\.voix) == [2])
    }

    /// Préparée par une version plus ancienne, elle ne connaît pas les voix du micro : le propriétaire garde les siennes.
    @Test func uneAncienneReunionGardeToutLeMicroAuProprietaire() {
        let m = MotsTranscrits(moi: table.mots, autres: piste([Mot("Oui.", 40, 40.4)]))
        let s = Separation(variantes: [variante(Tour(voix: 1, 40, 41))])
        #expect(a.assembler(m, s, vocabulaire: []).voix == [0, 1])
        #expect(a.controler(m, s, a.assembler(m, s, vocabulaire: [])).voix == 1)
    }

    // MARK: Pistes vides

    /// Le son n'est pas ouvert : ces fichiers n'existent pas.
    @Test func sansParoleSurLeSonDuMacAucuneRepetitionNEstCherchee() throws {
        let absent = SonPrepare(moi: URL(filePath: "/absent"), autres: URL(filePath: "/absent"))
        #expect(try a.repetitions(MotsTranscrits(moi: table.mots, autres: .vide), son: absent) == [])
        #expect(try a.repetitions(autres(mots("Bonjour à tous")), son: absent) == [])
    }

    @Test func deuxPistesVides() {
        let m = MotsTranscrits(moi: .vide, autres: .vide), s = a.reunir(distance: .vide, micro: .vide, m, repetitions: [])
        let t = a.assembler(m, s, vocabulaire: [])
        #expect(t.repliques.isEmpty)
        #expect(a.controler(m, s, t) == Controle(parole: 0, pistesVides: [.moi, .autres], voix: 0))
    }

    // MARK: Contrôle

    private func controler(_ m: MotsTranscrits, melees: [Intervalle] = []) -> Controle {
        a.controler(m, Separation(variantes: [personne], superpositions: melees), Transcription(repliques: []))
    }

    private struct Pistes: Decodable {
        let propre: PisteTranscrite
        /// La même piste, avec un bruit fort de 180 à 240 s.
        let bruit: PisteTranscrite
    }

    @Test func uneMinuteDeBruitEstSignaleeEtUnTextePropreNeLEstPresquePas() throws {
        let p = try donnees(Pistes.self, "controle")
        func aRelire(_ piste: PisteTranscrite) -> [Intervalle] {
            controler(MotsTranscrits(moi: .vide, autres: piste)).aRelire.map(\.passage)
        }
        #expect(aRelire(p.propre).count <= 3)
        let signales = aRelire(p.bruit)
        let paroles = p.bruit.paroles.filter { $0.debut >= 180 && $0.fin <= 240 }
        let vues = paroles.filter { q in signales.contains { $0.debut <= q.debut && q.fin <= $0.fin } }
        // Le premier passage déborde sur du texte propre : sa moyenne reste juste au-dessus du seuil.
        #expect(vues.reduce(0) { $0 + $1.duree } >= 0.8 * paroles.reduce(0) { $0 + $1.duree })
        #expect(signales.count { $0.fin < 180 || $0.debut > 240 } <= 3)
    }

    @Test func uneParoleSansMotEtDesVoixMeleesSontSignalees() {
        let piste = PisteTranscrite(mots: mots("Bonjour à tous"), paroles: [Intervalle(0, 1.2), Intervalle(5, 7), Intervalle(10, 14)])
        let c = controler(MotsTranscrits(moi: .vide, autres: piste), melees: [Intervalle(0.5, 1.1)])
        // Deux secondes sans mot ne suffisent pas, quatre oui.
        #expect(c.aRelire == [.init(.autres, Intervalle(0.5, 1.1), .voixMelees), .init(.autres, Intervalle(10, 14), .sansTexte)])
        #expect(abs(c.parole - 7.2) < 0.001)
    }

    @Test func unOubliAuMilieuDUneParoleEstSignale() {
        // Le dernier mot avant l'oubli est étiré jusqu'au suivant.
        let m = mots("Bonjour à") + [Mot("tous.", 0.8, 7)] + mots("Merci beaucoup", depuis: 7)
        let c = controler(MotsTranscrits(moi: PisteTranscrite(mots: m, paroles: [Intervalle(0, 8)]), autres: .vide))
        #expect(c.aRelire == [.init(.moi, Intervalle(0.8, 7), .sansTexte)])
    }

    @Test func uneParoleHacheeSansAucunMotEstSignalee() {
        let paroles = (0..<10).map { Intervalle(Double($0) * 4, Double($0) * 4 + 2.5) }
        let c = controler(MotsTranscrits(moi: PisteTranscrite(mots: [], paroles: paroles), autres: .vide))
        #expect(c.aRelire == [.init(.moi, Intervalle(0, 38.5), .sansTexte)])
    }
}
