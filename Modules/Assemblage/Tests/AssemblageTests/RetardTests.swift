@testable import Assemblage
import Foundation
import Noyau
import Testing

/// Une enceinte sans fil ou un téléviseur : le micro entend le son du Mac longtemps après. Les voix sont du bruit modulé.
@Suite struct RetardTests {
    /// Ce que chaque piste entend, et ce que la transcription en écrit.
    private struct Reunion {
        var mac = [Float](repeating: 0, count: 60 * FormatSon.cadence)
        /// Une pièce n'est jamais tout à fait silencieuse.
        var micro = Self.voix(rythme: 1, souffle: 1, 60).map { $0 / 300 }
        var motsDuMac: [Mot] = [], motsDuMicro: [Mot] = []

        /// Quelqu'un parle à distance. `retard` : le micro l'entend aussi, `force` fois aussi fort.
        mutating func distance(_ texte: String, _ debut: Double, duree: Double = 3, retard: Double?, force: Float = 0.33) {
            let voix = Self.voix(rythme: UInt64(debut * 10), souffle: UInt64(debut * 10), duree)
            Self.poser(voix, debut, dans: &mac)
            motsDuMac += Self.mots(texte, debut, duree)
            guard let retard else { return }
            Self.poser(voix.map { $0 * force }, debut + retard, dans: &micro)
            motsDuMicro += Self.mots(texte, debut + retard, duree)
        }

        /// Quelqu'un parle près du Mac. `comme` : au même rythme que la phrase dite à distance à cette heure.
        mutating func piece(_ texte: String, _ debut: Double, duree: Double = 3, comme modele: Double? = nil, force: Float = 1) {
            let voix = Self.voix(rythme: UInt64((modele ?? debut) * 10), souffle: UInt64(debut * 1000), duree)
            Self.poser(voix.map { $0 * force }, debut, dans: &micro)
            motsDuMicro += Self.mots(texte, debut, duree)
        }

        /// Textes du micro, masqués ou gardés.
        func trier() throws -> (masques: [String], gardes: [String]) {
            try dossierTemporaire { d in
                let son = SonPrepare(moi: d.appending(path: "moi.wav"), autres: d.appending(path: "autres.wav"))
                try ecrireWav(micro, son.moi)
                try ecrireWav(mac, son.autres)
                let t = try AssembleurStandard().micro(MotsTranscrits(moi: piste(motsDuMicro), autres: piste(motsDuMac)), son)
                return (t.filter(\.echo).map(\.texte), t.filter { !$0.echo }.map(\.texte))
            }
        }

        private static func mots(_ texte: String, _ debut: Double, _ duree: Double) -> [Mot] {
            let t = texte.split(separator: " "), pas = duree / Double(t.count)
            return t.enumerated().map { Mot(String($1), debut + Double($0) * pas, debut + Double($0 + 1) * pas) }
        }

        /// Une syllabe toutes les 150 ms, plus ou moins forte. Même rythme et même souffle : le même son.
        private static func voix(rythme: UInt64, souffle: UInt64, _ duree: Double) -> [Float] {
            func hasard(_ g: inout UInt64) -> Float {
                g = g &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(g >> 40) / Float(1 << 24)
            }
            var (r, s, force) = (rythme, souffle &+ 7, Float(0))
            return (0..<Int(duree * Double(FormatSon.cadence))).map { k in
                if k % (FormatSon.cadence * 3 / 20) == 0 { force = hasard(&r) }
                return 0.3 * force * (2 * hasard(&s) - 1)
            }
        }

        private static func poser(_ voix: [Float], _ debut: Double, dans piste: inout [Float]) {
            for (k, v) in voix.enumerated() { piste[Int(debut * Double(FormatSon.cadence)) + k] += v }
        }
    }

    private let camion = "Le camion arrive lundi matin avec les cartons.", devis = "On attend trois devis avant la fin du mois."
    private let bail = "Le bail se termine en janvier prochain.", reponse = "Je préviens le gardien et la comptabilité."

    @Test(arguments: [0, 0.06, 0.35, 0.9, 1.5, 2.5]) func unEchoEstMasqueQuelQueSoitSonRetard(retard: Double) throws {
        var r = Reunion()
        r.distance(camion, 1, retard: retard)
        r.piece(reponse, 8)
        r.distance(devis, 14, retard: retard)
        r.distance("D'accord.", 21, duree: 0.6, retard: retard)
        let (masques, gardes) = try r.trier()
        #expect(gardes == [reponse])
        #expect(masques == [camion, devis, "D'accord."])
    }

    @Test func laSortieDuSonPeutChangerEnCoursDeReunion() throws {
        var r = Reunion()
        for (i, texte) in [camion, devis, bail, camion].enumerated() { r.distance(texte, Double(i) * 7 + 1, retard: i < 2 ? 0.06 : 0.5) }
        r.piece(reponse, 30)
        #expect(try r.trier().gardes == [reponse])
    }

    /// À distance, quelqu'un n'a peut-être dit qu'une phrase de toute la réunion.
    @Test(arguments: [0, 0.06, 0.3]) func uneSeulePhraseSuffitAvecLesHautParleursDuMac(retard: Double) throws {
        var r = Reunion()
        r.distance(camion, 1, retard: retard)
        r.distance(devis, 8, retard: nil)
        r.piece(reponse, 14)
        #expect(try r.trier() == (masques: [camion], gardes: [reponse]))
    }

    /// Plus longtemps après, une ressemblance isolée ne prouve rien. Une réponse d'un mot suffit à la confirmer.
    @Test func unRetardPlusLongDoitRevenir() throws {
        var r = Reunion()
        r.distance(camion, 1, retard: 0.9)
        r.distance(devis, 8, retard: nil)
        #expect(try r.trier().gardes == [camion])
        r.distance("D'accord.", 15, duree: 0.6, retard: 0.9)
        #expect(try r.trier().gardes == [])
    }

    /// Une enceinte plus forte que la voix finit sa phrase, la personne enchaîne : la transcription n'en fait qu'une phrase.
    @Test(arguments: [0.06, 0.42]) func laReponseDonneeSansPauseApresLEchoReste(retard: Double) throws {
        var r = Reunion()
        for (i, texte) in [camion, bail].enumerated() { r.distance(texte, Double(i) * 7 + 1, retard: retard, force: 1) }
        r.distance("On attend trois devis avant la fin du mois,", 15, retard: retard, force: 1)
        r.piece("c'est bon pour moi.", 18 + retard, duree: 1, comme: 18, force: 0.6)
        #expect(try r.trier() == (masques: [camion, bail, "On attend trois devis avant la fin du mois,"], gardes: ["c'est bon pour moi."]))
        // De même si elle parle la première.
        r.piece("Je vous écoute, allez-y,", 23, duree: 1, comme: 18, force: 0.6)
        r.distance("le bail se termine en janvier prochain.", 24 - retard, retard: retard, force: 1)
        #expect(try r.trier().gardes == ["c'est bon pour moi.", "Je vous écoute, allez-y,"])
    }

    /// Quelqu'un enchaîne dès la fin de l'écho. Deux mots ne prouvent rien. Trois oui, si le son du Mac n'en dit pas un
    /// tiers au même moment : il vient de dire « mois ».
    @Test(arguments: [("bien sûr.", false), ("bien sûr monsieur.", true), ("ce mois aussi.", false)])
    func troisMotsQueLeMacNeDitPasSontALaPersonne(reponse: String, rendue: Bool) throws {
        var r = Reunion()
        for (i, texte) in [camion, bail].enumerated() { r.distance(texte, Double(i) * 7 + 1, retard: 0.06, force: 1) }
        r.distance("On attend trois devis avant la fin du mois,", 15, retard: 0.06, force: 1)
        r.piece(reponse, 18.06, duree: 0.8, comme: 18, force: 0.6)
        #expect(try r.trier().gardes == (rendue ? [reponse] : []))
    }

    /// Une vidéo continue, sans un mot, pendant que la personne parle : elle n'est pas plus forte que l'écho. Trop près du dernier mot de
    /// la vidéo, le doute reste : l'heure des mots n'est pas exacte.
    @Test(arguments: [(0.4, true), (0.2, false)]) func ceQuiEstDitQuandLeMacNeDitRienReste(ecart: Double, rendue: Bool) throws {
        var r = Reunion()
        for (i, texte) in [camion, bail].enumerated() { r.distance(texte, Double(i) * 7 + 1, retard: 0.06, force: 1) }
        r.distance("On attend trois devis avant la fin du mois,", 15, retard: 0.06, force: 1)
        r.distance("", 18 + ecart, duree: 1, retard: 0.06, force: 1)
        r.piece("bien sûr monsieur.", 18.06 + ecart, duree: 1, comme: 18 + ecart, force: 0.6)
        #expect(try r.trier().gardes == (rendue ? ["bien sûr monsieur."] : []))
    }

    /// Une réponse à distance que la piste du Mac n'a pas écrite. Elle lui sera rendue : elle n'est à personne dans la pièce.
    @Test func uneReponseQueSeulLeMicroAEcriteResteUnEcho() throws {
        var r = Reunion()
        for (i, texte) in [camion, bail].enumerated() { r.distance(texte, Double(i) * 7 + 1, retard: 0.06) }
        r.distance("Oui, je m'en occupe demain.", 15, duree: 2, retard: 0.06)
        r.motsDuMac.removeAll { $0.debut >= 15 }
        #expect(try r.trier().gardes == [])
    }

    /// Le volume monte au milieu d'une phrase : l'écho devient bien plus fort, mais le son du Mac dit les mêmes mots.
    @Test func unEchoSoudainPlusFortResteMasque() throws {
        var r = Reunion()
        for (i, texte) in [camion, bail].enumerated() { r.distance(texte, Double(i) * 7 + 1, retard: 0.06) }
        r.distance("On attend trois devis avant", 15, duree: 2, retard: 0.06)
        r.distance("la fin du mois.", 17, duree: 1, retard: 0.06, force: 1)
        #expect(try r.trier().gardes == [])
    }

    /// L'heure d'un mot est parfois en avance : il tombe alors dans le silence qui précède l'écho, et n'est pas une réponse, même mal
    /// entendu.
    @Test func lesMotsEcritsTropTotRestentMasques() throws {
        var r = Reunion()
        for (i, texte) in [camion, devis].enumerated() { r.distance(texte, Double(i) * 7 + 1, retard: 0.06) }
        for k in Int(8 * Double(FormatSon.cadence))..<Int(9.06 * Double(FormatSon.cadence)) { (r.mac[k], r.micro[k]) = (0, r.micro[0]) }
        for (k, texte) in ["Par", "ici", "monsieur"].enumerated() {
            let m = r.motsDuMicro[8 + k]
            r.motsDuMicro[8 + k] = Mot(texte, m.debut, m.fin)
        }
        #expect(try r.trier() == (masques: [camion, "Par ici monsieur devis avant la fin du mois."], gardes: []))
    }

    /// Deux enceintes à la fois. La plus lente finit une phrase quand la plus rapide commence la suivante : aucun mot n'est à la personne.
    @Test func unDebutDePhraseVenuDUneAutreEnceinteResteMasque() throws {
        var r = Reunion()
        for (i, texte) in [camion, bail, camion, devis].enumerated() { r.distance(texte, Double(i) * 7 + 1, retard: i < 2 ? 0.06 : 1.9) }
        r.distance("On attend trois cartons", 40, duree: 1.2, retard: 1.9, force: 0.2)
        r.distance("le bail se termine en janvier prochain.", 43.1, retard: 0.06)
        #expect(try r.trier().gardes == [])
    }

    /// Mêmes mots, même rythme, toujours deux secondes après : seul le son dit que c'est quelqu'un d'autre.
    @Test func quelquUnQuiRepeteAVoixHauteCeQuIlEntendReste() throws {
        var r = Reunion()
        for (i, texte) in [camion, devis, bail].enumerated() {
            let debut = Double(i) * 7 + 1
            r.distance(texte, debut, retard: nil)
            r.piece(texte, debut + 2, comme: debut)
        }
        #expect(try r.trier().gardes == [camion, devis, bail])
        // Même pendant que l'écho, lui, est masqué.
        for (i, texte) in [camion, devis].enumerated() { r.distance(texte, Double(i) * 7 + 30, retard: 0.06) }
        #expect(try r.trier() == (masques: [camion, devis], gardes: [camion, devis, bail]))
    }
}

/// Une réponse courte que la piste du Mac n'a pas écrite n'existe que dans une répétition, masquée.
@Suite struct ReponseOublieeTests {
    private let a = AssembleurStandard(PetitDictionnaire(), attente: .zero)
    /// L'écho arrive une seconde et demie après.
    private let retard = 1.5
    private let reponse = mots("Je m'occupe du devis des étagères", depuis: 20)

    /// « D'accord. » est dit à 12 s par la voix 2. À l'heure où le micro l'entend, la voix 1 parle déjà d'autre chose.
    private var entendus: MotsTranscrits {
        let suite = mots("Merci beaucoup", depuis: 13.4)
        let dits = [Mot("D'accord.", 12, 12.5, confiance: 0.9)] + reponse
        return MotsTranscrits(
            moi: piste(mots("Tu peux venir ?", depuis: 9) + dits.map { Mot($0.texte, $0.debut + retard, $0.fin + retard, confiance: $0.confiance) }),
            autres: piste(suite + reponse))
    }

    private var voix: Separation {
        let trois = [Tour(voix: 1, 1, 5), Tour(voix: 2, 11.9, 12.6), Tour(voix: 1, 13.4, 14.2), Tour(voix: 1, 20, 23)]
        let quatre = trois.map { $0.debut == 20 ? Tour(voix: 3, $0.debut, $0.fin) : $0 }
        return Separation(
            variantes: [trois, quatre].map { Variante(tours: $0, extraits: [:]) }, micro: [personne],
            repetitions: [Intervalle(13.5, 14), Intervalle(21.5, 23.8)])
    }

    private var complets: MotsTranscrits { a.completer(entendus, repetitions: voix.repetitions!) }

    @Test func elleSAfficheSousLaVoixQuiLaDite() throws {
        let t = a.assembler(complets, voix, vocabulaire: [])
        #expect(t.visibles.map(\.texte) == ["Tu peux venir ?", "D'accord.", "Merci beaucoup", "Je m'occupe du devis des étagères"])
        let r = t.visibles[1]
        #expect(r.piste == .autres && r.voix == 2 && r.debut == 12 && r.confiance == 0.9)
        // La répétition reste masquée au micro : rien n'est effacé.
        #expect(t.repliques.filter(\.echo).map(\.texte) == ["D'accord.", "Je m'occupe du devis des étagères"])
        // Les deux voix à distance et la voix anonyme du micro sont à nommer.
        #expect(a.controler(complets, voix, t).voix == 3)
    }

    /// La préparation reprend parfois après un arrêt : les mots sont déjà écrits.
    @Test func elleNeSAjouteQuUneFois() {
        #expect(complets.autres.mots.count == entendus.autres.mots.count + 1)
        #expect(a.completer(complets, repetitions: voix.repetitions!) == complets)
    }

    @Test func elleSeRedecoupeEtSeSupprimeCommeLesAutres() {
        var t = a.assembler(complets, voix, vocabulaire: [])
        func redecouper() -> [String] {
            a.changer(t, .autres, variante: 1, complets.encoreDans(t), voix, vocabulaire: []).visibles.map(\.texte)
        }
        #expect(redecouper() == ["Tu peux venir ?", "D'accord.", "Merci beaucoup", "Je m'occupe du devis des étagères"])
        // Un passage supprimé n'emporte pas sa voisine, et ne revient pas par sa répétition masquée.
        t.repliques.removeAll { $0.piste == .autres && $0.debut == 20 }
        #expect(redecouper() == ["Tu peux venir ?", "D'accord.", "Merci beaucoup"])
        t.repliques.removeAll { $0.piste == .autres && $0.voix == 2 }
        #expect(redecouper() == ["Tu peux venir ?", "Merci beaucoup"])
    }

    /// « Oui. » dit dans la pièce et pris pour un écho ne se glisse pas au milieu de ce que quelqu'un dit à distance.
    @Test func rienNeSAjouteAuMilieuDUnePhraseADistance() {
        let phrase = mots("On a besoin", depuis: 30) + mots("de vingt minutes", depuis: 31.6)
        let m = MotsTranscrits(
            moi: piste(entendus.moi.mots + [Mot("Oui.", 31.2 + retard, 31.5 + retard)]), autres: piste(entendus.autres.mots + phrase))
        let repetitions = voix.repetitions! + [Intervalle(31.2 + retard, 31.25 + retard)]
        #expect(!a.completer(m, repetitions: repetitions).autres.mots.contains { $0.texte == "Oui." })
    }

    /// Ce que la personne dit pendant que l'écho arrive est à relire, pas ce qu'elle dit pendant que le Mac parle.
    @Test func laParoleDitePendantLEchoEstSignaleeALHeureDeLEcho() {
        let phrase = mots("Non attendez je regarde", depuis: 26.6), avant = mots("Je vérifie tout de suite", depuis: 30.1)
        let suite = mots("La livraison part mardi", depuis: 25) + mots("Le quai est libre", depuis: 30)
        let m = MotsTranscrits(moi: piste(entendus.moi.mots + phrase + avant), autres: piste(entendus.autres.mots + suite))
        let points = a.controler(m, voix, Transcription(repliques: [])).aRelire.filter { $0.raison == .peuSur }
        #expect(points.map(\.passage.debut) == [26.6])
    }

    /// Son dernier mot est étiré sur l'écho qui suit : la phrase est marquée quand même.
    @Test func laMarqueResteQuandLeDernierMotDebordeSurLEcho() {
        let phrase = mots("Non attendez je", depuis: 19.9) + [Mot("regarde.", 21.1, 21.7)]
        let m = MotsTranscrits(
            moi: piste((entendus.moi.mots + phrase).sorted { $0.debut < $1.debut }),
            autres: piste((entendus.autres.mots + mots("La livraison part", depuis: 18.4)).sorted { $0.debut < $1.debut }))
        let t = a.assembler(m, voix, vocabulaire: []), c = a.controler(m, voix, t)
        #expect(t.visibles.filter(c.estPeuSure).map(\.texte) == ["Non attendez je regarde."])
    }
}
