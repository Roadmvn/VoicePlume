import Doublures
import Foundation
@testable import Noyau
import Testing

@Suite struct EtiquettesTests {
    let e = Etiquettes([0: "Antoine Martin", 1: "Karim", 2: "Karim Benali", 3: "Karine", 4: "Karine", 5: "  "])
    let voix = [0, 1, 2, 3, 4, 5, 10]

    @Test func unPrenomProcheNEstPasTouche() {
        let texte = "Karim appelle Karine, puis Karim Benali. Personne 10 et Personne 5 écoutent. Antoine Martin conclut."
        let marque = e.poser(texte, voix: voix)
        #expect(marque == "⟦1⟧ appelle ⟦3⟧, puis ⟦2⟧. ⟦10⟧ et ⟦5⟧ écoutent. ⟦0⟧ conclut.")
        #expect(e.afficher(marque) == texte)
    }

    @Test func seulUnMotEntierEstRemplace() {
        let marc = Etiquettes([1: "Marc"])
        let texte = "Marc suit la Marche, Marcel et Marc-Antoine non. L'avis de Marc, dit d'Marc. Personne 2 et Personne 21."
        #expect(marc.poser(texte, voix: [1, 2])
            == "⟦1⟧ suit la Marche, Marcel et Marc-Antoine non. L'avis de ⟦1⟧, dit d'⟦1⟧. ⟦2⟧ et Personne 21.")
    }

    @Test func renommerChangeToutLeTexte() {
        let marque = e.poser("Karim renouvelle le certificat. C'est à Karim.", voix: voix)
        #expect(Etiquettes([1: "Marc"]).afficher(marque) == "Marc renouvelle le certificat. C'est à Marc.")
        #expect(Etiquettes([:]).afficher(marque) == "Personne 1 renouvelle le certificat. C'est à Personne 1.")
    }

    @Test func leMotMoiResteUnMot() {
        #expect(Etiquettes([:]).poser("Moi aussi, dit Personne 1.", voix: [0, 1]) == "Moi aussi, dit ⟦1⟧.")
    }

    @Test func deuxVoixAuMemeNomFontUnePersonne() {
        #expect(e.participants([0, 3, 4, 5]) == ["Antoine Martin", "Karine", "Personne 5"])
        #expect(e.nom(.voix(4)) == "Karine")
        #expect(e.nom(.nonPrecise) == nil)
    }
}

@Suite struct TranscriptionTests {
    @Test func unInstantRetrouveSaReplique() {
        let t = Exemples.transcription
        // 38 s : deux répliques se superposent, la voix des autres et son écho dans le micro.
        #expect(t.replique(a: 38)?.numero == 4)
        #expect(t.replique(a: 211)?.numero == 8)
        #expect(t.replique(a: 60) == nil)
        #expect(t.voix == [0, 1, 2, 3])
    }

    @Test func toutePreuveDeLExempleExiste() {
        let c = Exemples.compteRendu
        for instant in (c.decisions + c.questions).flatMap(\.preuves) + c.taches.flatMap(\.preuves) {
            #expect(Exemples.transcription.replique(a: instant) != nil)
        }
    }

    @Test func unMotRemplaceSeRetablit() {
        var r = Exemples.transcription.repliques[2]
        r.retablir(r.remplacements[0])
        #expect(r.texte.contains("clients de tilver ne pourront") && r.remplacements.isEmpty)

        var autre = Exemples.transcription.repliques[2]
        autre.corriger("Les clients pourront suivre leurs commandes.")
        #expect(autre.remplacements.isEmpty)
    }

    /// Une réplique telle que l'assemblage la rend : chaque mot remplacé connaît sa place.
    private func replique(_ texte: String, _ mots: [(origine: String, mot: String, place: Int?)]) -> Replique {
        Replique(
            numero: 1, piste: .moi, voix: 0, debut: 0, fin: 5, texte: texte,
            remplacements: mots.map { Remplacement(origine: $0.origine, mot: $0.mot, place: $0.place) })
    }

    @Test func leMotRemplaceSeRetablitASaPlace() {
        // Le premier « Tilverne » a été bien entendu, seul le second vient du vocabulaire.
        var r = replique("Tilverne appelle Tilverne, puis Oazu et Tilverne.", [
            ("tilver ne", "Tilverne", 17), ("oiseau", "Oazu", 32), ("tilverne", "Tilverne", 40),
        ])
        r.retablir(r.remplacements[0])
        #expect(r.texte == "Tilverne appelle tilver ne, puis Oazu et Tilverne.")
        r.retablir(r.remplacements[1])
        r.retablir(r.remplacements[0])
        #expect(r.texte == "Tilverne appelle tilver ne, puis oiseau et tilverne." && r.remplacements.isEmpty)
        // Le reste de la phrase n'a pas été relu pour autant.
        #expect(r.motRetabli == true && r.corrigee == nil)
    }

    @Test func unRemplacementSansPlaceNeSeRetablitQueSIlEstSeul() {
        var seul = replique("Chez Tilverne.", [("tilver ne", "Tilverne", nil)])
        seul.retablir(seul.remplacements[0])
        #expect(seul.texte == "Chez tilver ne.")
        let double = replique("Tilverne et Tilverne.", [("tilver ne", "Tilverne", nil)])
        var essai = double
        #expect(double.place(de: double.remplacements[0]) == nil)
        essai.retablir(double.remplacements[0])
        #expect(essai == double)
    }

    /// Texte retapé, puis texte attendu après « Rétablir ». `nil` : le mot n'est plus signalé, rien ne peut l'abîmer.
    @Test(arguments: [
        // Loin du mot, avant ou après : il suit le texte.
        ("Hier, Tilverne appelle Tilverne demain.", "Hier, Tilverne appelle tilver ne demain."),
        ("Tilverne appelle Tilverne lundi.", "Tilverne appelle tilver ne lundi."),
        ("Tilverne rappelle Tilverne demain.", "Tilverne rappelle tilver ne demain."),
        // Le mot touché, prolongé, effacé ou retapé ailleurs.
        ("Tilverne appelle Tilvernes demain.", nil), ("Tilverne appelle Tilverine demain.", nil), ("Tilverne appelle demain.", nil),
        ("Tilverne, demain, appelle.", nil), ("Autre phrase avec Tilverne.", nil), ("", nil),
        // Un des deux a disparu, on ne sait pas lequel.
        ("Tilverne demain.", nil),
    ] as [(String, String?)])
    func uneRepliqueCorrigeeNEstJamaisAbimee(_ nouveau: String, attendu: String?) {
        var r = replique("Tilverne appelle Tilverne demain.", [("tilver ne", "Tilverne", 17)])
        let ancien = r.remplacements[0]
        r.corriger(nouveau)
        #expect(r.texte == nouveau && r.corrigee == true)
        #expect(r.remplacements.count == (attendu == nil ? 0 : 1))
        r.retablir(r.remplacements.first ?? ancien)
        #expect(r.texte == attendu ?? nouveau)
    }

    /// Le premier « Tilverne » vient du vocabulaire. S'il part, l'autre, bien entendu, prend sa place : il ne doit pas être touché.
    @Test func leMotVoisinNePrendPasLaPlaceDuMotRemplace() {
        var r = replique("Tilverne appelle Tilverne demain.", [("tilver ne", "Tilverne", 0)])
        r.corriger("Tilverne demain.")
        #expect(r.remplacements.isEmpty)
        var garde = replique("Tilverne appelle Tilverne demain.", [("tilver ne", "Tilverne", 0)])
        garde.corriger("Tilverne appelle demain.")
        garde.retablir(garde.remplacements[0])
        #expect(garde.texte == "tilver ne appelle demain.")
    }

    /// Le champ de texte renvoie parfois la même phrase : ce n'est pas une correction.
    @Test func laMemePhraseNEstPasUneCorrection() {
        var r = Exemples.transcription.repliques[2]
        r.corriger(r.texte)
        #expect(r == Exemples.transcription.repliques[2])
    }

    @Test func lesVoixDeLExempleSontCellesDeSaTranscription() {
        let voix = Set(Exemples.transcription.voix).subtracting([0])
        #expect(Set(Exemples.separation.variantes[0].tours.map(\.voix)) == voix)
        #expect(Set(Exemples.separation.variantes[0].extraits.keys) == voix)
        #expect(Exemples.separation.variantes.map(\.nombreDeVoix) == [3, 4])
        for r in Exemples.transcription.visibles where r.piste == .autres {
            #expect(Exemples.separation.variantes[0].tours.contains { $0.voix == r.voix && $0.debut <= r.debut && r.fin <= $0.fin + 0.1 })
        }
        for s in Exemples.compteRendu.sujets { #expect(s.debut.flatMap(Exemples.transcription.replique(a:)) != nil) }
    }

    @Test func laTableDExempleSeTientAutourDUnSeulMac() {
        let s = Exemples.separationDeTable, t = Exemples.transcriptionDeTable
        #expect(Exemples.table.visio == false && Exemples.motsDeTable.autres == .vide && s.variantes == [Variante(tours: [], extraits: [:])])
        #expect(t.voix == [1, 2, 3] && t.repliques.allSatisfy { $0.piste == .moi })
        #expect(s.variantes(.moi).map(\.nombreDeVoix) == [3, 4] && s.numeros == [1, 2, 3, 4])
        #expect(s.variantes(.moi)[0].extraits.keys.sorted() == [1, 2, 3])
        #expect(t.repliques.map { s.variantes(.moi)[0].voix(a: $0.debut + 1) } == t.repliques.map(\.voix))
        // Les mots redonnent les phrases, sans qu'une parole en touche une autre.
        #expect(Exemples.motsDeTable.encoreDans(t) == Exemples.motsDeTable)
        #expect(Exemples.motsDeTable.moi.mots.map(\.texte).joined(separator: " ") == t.repliques.map(\.texte).joined(separator: " "))
        #expect(zip(t.repliques, t.repliques.dropFirst()).allSatisfy { $0.fin < $1.debut })
    }

    /// Les réunions déjà enregistrées : la fin d'un passage dépasse d'un cheveu le début du suivant.
    @Test func unPassageQuiDebordeNeRetientPasLeSuivant() {
        let mots = [Mot("Bonjour.", 15.12, 15.440000000000001), Mot("Merci.", 15.44, 15.9)]
        let premier = Replique(numero: 1, piste: .autres, voix: 1, debut: 15.12, fin: 15.440000000000001, texte: "Bonjour.")
        let m = MotsTranscrits(moi: .vide, autres: PisteTranscrite(mots: mots, paroles: []))
        #expect(m.encoreDans(Transcription(repliques: [premier])).autres.mots == [mots[0]])
    }

    /// L'assembleur d'essai ne touche que la piste demandée.
    @Test func redecouperUnePisteLaisseLAutre() {
        let a = FauxAssembleur()
        let distance = a.changer(Exemples.transcription, .autres, variante: 1, Exemples.mots, Exemples.separation, vocabulaire: [])
        #expect(distance.variante(.autres) == 1 && distance.variante(.moi) == 0)
        #expect(distance.voix == [0, 1, 2, 3, 4])
        #expect(distance.repliques.filter { $0.piste == .moi } == Exemples.transcription.repliques.filter { $0.piste == .moi })
        let table = a.changer(
            Exemples.transcriptionDeTable, .moi, variante: 1, Exemples.motsDeTable, Exemples.separationDeTable, vocabulaire: [])
        #expect(table.variante(.moi) == 1 && table.variante(.autres) == 0 && table.voix == [1, 2, 3, 4])
    }
}

@Suite struct VoixTests {
    /// Mesuré sur la réunion d'essai « equipe » : le second calcul appelle 4, 3 et 1 les voix 1, 2 et 3 du premier.
    @Test func unAutreRegroupementGardeLesNumeros() {
        let premier = Variante(
            tours: [Tour(voix: 1, 0, 10), Tour(voix: 2, 10, 25), Tour(voix: 3, 25, 30), Tour(voix: 1, 30, 40)],
            extraits: [1: Intervalle(0, 8), 2: Intervalle(10, 18), 3: Intervalle(25, 30)])
        // La voix 2 est coupée en deux : le plus gros morceau garde son numéro.
        let second = Variante(
            tours: [Tour(voix: 4, 0, 10), Tour(voix: 2, 10, 14), Tour(voix: 3, 14, 25), Tour(voix: 1, 25, 30), Tour(voix: 4, 30, 40)],
            extraits: [4: Intervalle(0, 8), 3: Intervalle(14, 22), 1: Intervalle(25, 30), 2: Intervalle(10, 14)])
        let s = Separation(variantes: [premier, second])
        #expect(s.variantes[0] == premier)
        #expect(s.variantes[1].tours.map(\.voix) == [1, 4, 2, 3, 1])
        #expect(s.variantes[1].extraits == [1: Intervalle(0, 8), 2: Intervalle(14, 22), 3: Intervalle(25, 30), 4: Intervalle(10, 14)])
        #expect(s.variantes[1].nombreDeVoix == 4)
        // Relire le fichier ne renumérote pas une seconde fois.
        #expect(try! LigneJSON.lire(Separation.self, LigneJSON.ecrire(s)) == s)
    }

    @Test func unePisteSansParoleNAQuUneVarianteVide() {
        let vide = Variante(tours: [], extraits: [:])
        #expect(Separation(variantes: [vide, vide]).variantes == [vide, vide])
        #expect(Separation(variantes: []).variantes.isEmpty)
        let s = Separation(variantes: VoixSeparees.vide.variantes, micro: VoixSeparees.vide.variantes)
        #expect(s.variantes(.moi) == [vide] && s.variantes(.autres) == [vide] && s.numeros.isEmpty)
    }

    /// `n` voix à tour de rôle, dix secondes chacune. Chaque voix de plus prend la fin du tour d'une autre.
    private func variante(_ n: Int, dePlus: Int = 0) -> Variante {
        let tours = (0..<n).flatMap { i -> [Tour] in
            let debut = Double(10 * i), entier = Tour(voix: i + 1, debut, debut + 10)
            return i < dePlus ? [Tour(voix: i + 1, debut, debut + 7), Tour(voix: n + i + 1, debut + 7, debut + 10)] : [entier]
        }
        return Variante(tours: tours, extraits: Dictionary(uniqueKeysWithValues: tours.map { ($0.voix, Intervalle($0.debut, $0.fin)) }))
    }

    /// Une piste telle que le calcul la rend : `n` voix, deux au moins, puis une et deux de plus.
    private func piste(_ n: Int) -> [Variante] { [variante(n), variante(n, dePlus: 1), variante(n, dePlus: 2)] }

    /// Une personne seule : une voix, puis deux et trois.
    private var seul: [Variante] { [variante(1), variante(2), variante(2, dePlus: 1)] }

    private func voix(_ v: [Variante]) -> [[Int]] { v.map { Set($0.tours.map(\.voix)).sorted() } }

    @Test func uneVoixIsoleeResteANommerAvecSonExtrait() throws {
        let s = Separation(variantes: piste(3), micro: seul)
        #expect(voix(s.variantes) == [[1, 2, 3], [1, 2, 3, 5], [1, 2, 3, 5, 6]])
        #expect(voix(s.variantes(.moi)) == [[4], [7, 8], [7, 8, 9]])
        #expect(s.variantes(.moi).map { $0.extraits.keys.sorted() } == [[4], [7, 8], [7, 8, 9]])
        let ancien = Data(#"{"variantes":[],"superpositions":[],"micro":[{"tours":[{"voix":0,"debut":0,"fin":5}],"extraits":{}}]}"#.utf8)
        #expect(try LigneJSON.lire(Separation.self, ancien).micro?.first?.tours.first?.voix == 0)
    }

    @Test func aucunNomDeGroupeNePasseSurUnePersonneADistance() {
        let s = Separation(variantes: seul, micro: seul)
        #expect(voix(s.variantes) == [[1], [3, 4], [3, 4, 5]])
        #expect(voix(s.variantes(.moi)) == [[2], [6, 7], [6, 7, 8]])
        let noms = [1: "Ancien groupe", 2: "Autre groupe"]
        #expect(s.variantes[1].tours.allSatisfy { noms[$0.voix] == nil })
        #expect(s.variantes[1].extraits.keys.sorted() == [3, 4])
    }

    @Test func autourDUneTableLesVoixVontDe1AN() {
        let s = Separation(variantes: VoixSeparees.vide.variantes, micro: piste(4))
        #expect(voix(s.variantes(.moi)) == [[1, 2, 3, 4], [1, 2, 3, 4, 5], [1, 2, 3, 4, 5, 6]])
        #expect(s.variantes(.moi)[0] == variante(4))
    }

    @Test func lesVoixDeLaPieceSuiventCellesADistance() {
        let s = Separation(
            variantes: piste(2), superpositions: [Intervalle(1, 2)], micro: piste(2), superpositionsMicro: [Intervalle(3, 4)])
        #expect(voix(s.variantes(.autres)) == [[1, 2], [1, 2, 5], [1, 2, 5, 6]])
        #expect(voix(s.variantes(.moi)) == [[3, 4], [3, 4, 7], [3, 4, 7, 8]])
        #expect(s.superpositions(.autres) == [Intervalle(1, 2)] && s.superpositions(.moi) == [Intervalle(3, 4)])
        #expect(s.variantes(.moi)[0].extraits == [3: Intervalle(0, 10), 4: Intervalle(10, 20)])
    }

    @Test func aucunNumeroNEstCommunAuxDeuxPistes() {
        for distance in [VoixSeparees.vide.variantes, seul] + (2...4).map(piste) {
            for micro in [VoixSeparees.vide.variantes, seul] + (2...4).map(piste) {
                let s = Separation(variantes: distance, micro: micro)
                let (a, m) = (Set(voix(s.variantes).joined()), Set(voix(s.variantes(.moi)).joined()))
                #expect(a.isDisjoint(with: m) && !a.contains(0) && s.numeros == a.union(m))
                #expect(!m.contains(0))
                #expect(s.variantes.map(\.nombreDeVoix) == distance.map(\.nombreDeVoix))
                #expect(s.variantes(.moi).map(\.nombreDeVoix) == micro.map(\.nombreDeVoix))
            }
        }
    }

    /// Le calcul des voix du micro distribue lui aussi ses numéros au hasard.
    @Test func unNomDonneAuMicroResteSurLaMemeVoix() {
        let premier = Variante(tours: [Tour(voix: 1, 0, 10), Tour(voix: 2, 10, 25), Tour(voix: 1, 25, 30)], extraits: [2: Intervalle(10, 18)])
        let second = Variante(
            tours: [Tour(voix: 3, 0, 10), Tour(voix: 1, 10, 22), Tour(voix: 2, 22, 25), Tour(voix: 3, 25, 30)],
            extraits: [1: Intervalle(10, 18)])
        let s = Separation(variantes: piste(2), micro: [premier, second])
        #expect(s.variantes(.moi)[0].tours.map(\.voix) == [3, 4, 3])
        #expect(s.variantes(.moi)[1].tours.map(\.voix) == [3, 4, 7, 3])
        #expect(s.variantes(.moi)[1].extraits == [4: Intervalle(10, 18)])
        // Une seule voix d'abord : la première variante à plusieurs voix sert de repère aux suivantes.
        let replie = Separation(variantes: piste(2), micro: [variante(1), premier, second])
        #expect(replie.variantes(.moi)[1].tours.map(\.voix) == [6, 7, 6])
        #expect(replie.variantes(.moi)[2].tours.map(\.voix) == [6, 7, 8, 6])
        // Relire le fichier ne renumérote rien.
        #expect(try! LigneJSON.lire(Separation.self, LigneJSON.ecrire(replie)) == replie)
    }

    /// Deux clics sur « Il manque quelqu'un ». Le premier trouve Chloé, de 100 à 130 s. Le second coupe Bob, qui parle avant elle :
    /// le nom écrit sur Chloé entre les deux ne passe pas sur le morceau de Bob.
    private static let bobPuisChloe = [
        Variante(tours: [Tour(voix: 1, 0, 40), Tour(voix: 2, 40, 130)], extraits: [:]),
        Variante(tours: [Tour(voix: 3, 0, 40), Tour(voix: 1, 40, 100), Tour(voix: 2, 100, 130)], extraits: [:]),
        Variante(tours: [Tour(voix: 2, 0, 40), Tour(voix: 4, 40, 60), Tour(voix: 1, 60, 100), Tour(voix: 3, 100, 130)], extraits: [:]),
    ]

    @Test(arguments: Piste.allCases) func unNomEcritEntreDeuxClicsResteSurLaMemePersonne(piste: Piste) {
        let trois = Self.bobPuisChloe, autre = VoixSeparees.vide.variantes
        let s = piste == .moi ? Separation(variantes: autre, micro: trois) : Separation(variantes: trois, micro: autre)
        let v = s.variantes(piste)
        // Alice, Bob à 80 s, Chloé.
        #expect(v.map { $0.voix(a: 20) } == [1, 1, 1])
        #expect(v.map { $0.voix(a: 80) } == [2, 2, 2])
        #expect(v.map { $0.voix(a: 110) } == [2, 3, 3])
        #expect(v[2].voix(a: 50) == 4)
    }

    /// Les deux pistes comptent ensemble : aucune voix ajoutée d'un côté ne prend le numéro d'une voix ajoutée de l'autre.
    @Test func lesDeuxPistesOntUnSeulCompteur() {
        let s = Separation(variantes: Self.bobPuisChloe, micro: Self.bobPuisChloe)
        #expect(voix(s.variantes(.autres)) == [[1, 2], [1, 2, 5], [1, 2, 5, 6]])
        #expect(voix(s.variantes(.moi)) == [[3, 4], [3, 4, 7], [3, 4, 7, 8]])
    }

    /// La voix 2 disparaît : ce qu'il en reste est noyé dans les paroles de quelqu'un d'autre. Son nom ne le suit pas, et son numéro
    /// ne revient pas plus tard.
    @Test func unNumeroAbandonneNeSertPlus() {
        let s = Separation(variantes: [
            Variante(tours: [Tour(voix: 1, 0, 60), Tour(voix: 2, 60, 80)], extraits: [:]),
            Variante(tours: [Tour(voix: 1, 0, 25), Tour(voix: 2, 25, 40), Tour(voix: 3, 40, 80)], extraits: [:]),
            Variante(tours: [Tour(voix: 1, 0, 25), Tour(voix: 2, 25, 40), Tour(voix: 3, 40, 60), Tour(voix: 4, 60, 80)], extraits: [:]),
        ])
        // De 40 à 80 s, la moitié seulement des paroles étaient à la voix 2, et la voix 1 a gardé de 0 à 25 s.
        #expect(s.variantes[1].tours.map(\.voix) == [1, 3, 4])
        #expect(!s.variantes.dropFirst().flatMap(\.tours).contains { $0.voix == 2 })
    }

    @Test func unInstantRetrouveSaVoix() {
        let v = Variante(tours: [Tour(voix: 1, 0, 4), Tour(voix: 2, 6, 9)], extraits: [:])
        #expect([2, 4.5, 5.5, 7, 60].map(v.voix(a:)) == [1, 1, 2, 2, 2])
        #expect(Variante(tours: [], extraits: [:]).voix(a: 3) == nil)
    }
}

@Suite struct ControleTests {
    let peuSur = Controle.ARelire(.autres, Intervalle(30, 60), .peuSur)
    let melees = Controle.ARelire(.autres, Intervalle(50, 52), .voixMelees)

    @Test func seulUnTexteSurLaisseSupprimerLeSon() {
        for visio in [true, false, nil] {
            #expect(Controle(parole: 300).sonSupprimable(visio: visio))
            #expect(!Controle(parole: 300, aRelire: [peuSur]).sonSupprimable(visio: visio))
            #expect(!Controle(parole: 300, aRelire: [melees, .init(.moi, Intervalle(1, 5), .sansTexte)]).sonSupprimable(visio: visio))
            // Des voix mêlées se signalent sans retenir le son.
            #expect(Controle(parole: 300, aRelire: [melees]).sonSupprimable(visio: visio))
            // Personne n'a parlé au micro : normal. Rien reçu nulle part : non.
            #expect(Controle(parole: 300, pistesVides: [.moi]).sonSupprimable(visio: visio))
            #expect(!Controle(parole: 0, pistesVides: [.moi, .autres]).sonSupprimable(visio: visio))
            // Le son du Mac n'est vide sans raison que s'il y avait quelqu'un à distance, ou si on ne le sait pas.
            #expect(Controle(parole: 300, pistesVides: [.autres]).sonSupprimable(visio: visio) == (visio == false))
            #expect(!Controle(parole: 300, aRelire: [peuSur], pistesVides: [.autres]).sonSupprimable(visio: visio))
        }
    }

    @Test func leControleDitSiDesVoixRestentANommer() {
        #expect(Exemples.controleDeTable.aDesVoixANommer && Exemples.controle.aDesVoixANommer)
        #expect(!Controle(parole: 300, pistesVides: [.autres], voix: 0).aDesVoixANommer)
        #expect(!Controle(parole: 300, voix: 0).aDesVoixANommer)
        // Ancienne réunion : toutes ses voix à nommer viennent du son du Mac.
        #expect(Controle(parole: 300).aDesVoixANommer && Controle(parole: 300, pistesVides: [.moi]).aDesVoixANommer)
        #expect(!Controle(parole: 300, pistesVides: [.autres]).aDesVoixANommer)
    }

    @Test func uneRepliqueConnaitSesDoutes() {
        let c = Controle(parole: 300, aRelire: [peuSur, melees])
        func r(_ piste: Piste, _ debut: Double, _ fin: Double, _ confiance: Float = 0.8) -> Replique {
            Replique(numero: 1, piste: piste, voix: 1, debut: debut, fin: fin, texte: "", confiance: confiance)
        }
        #expect(c.raisons(r(.autres, 51, 55)) == [.peuSur, .voixMelees])
        #expect(c.raisons(r(.autres, 40, 45)) == [.peuSur])
        #expect(c.raisons(r(.autres, 60, 70)).isEmpty && c.raisons(r(.moi, 51, 55)).isEmpty)
        // La personne a retapé ce passage : ses mots font foi.
        var corrigee = r(.autres, 51, 55)
        corrigee.corriger("Ce qui a vraiment été dit.")
        #expect(c.raisons(corrigee).isEmpty && c.estPeuSure(corrigee))
        // Un passage de 30 s en contient plusieurs : celle dont les mots sont sûrs n'est pas en cause, sauf s'il tient tout entier
        // dans elle.
        #expect(c.raisons(r(.autres, 51, 55, 0.99)) == [.voixMelees] && c.raisons(r(.autres, 40, 45, 0.99)).isEmpty)
        #expect(c.raisons(r(.autres, 28, 61, 0.99)) == [.peuSur, .voixMelees])
    }
}

@Suite struct EtapesTests {
    func suivante(
        _ r: Reunion, son: Bool, mots: Bool, transcription: Bool, versions: [Int] = [], automatique: Bool = false
    ) -> EtapePreparation? {
        .suivante(
            r, Presence(son: son, voix: mots, mots: mots, transcription: transcription, versions: versions), suppressionAutomatique: automatique)
    }

    @Test func lesFichiersDisentLaSuite() {
        let r = Exemples.enPreparation
        #expect(suivante(r, son: true, mots: false, transcription: false) == .transcrire)
        #expect(suivante(r, son: true, mots: true, transcription: false) == .separer)
        #expect(suivante(r, son: false, mots: true, transcription: true) == .rediger)
        #expect(suivante(r, son: false, mots: false, transcription: true, versions: [1]) == nil)
        #expect(suivante(r, son: false, mots: false, transcription: false) == nil)
        // Date limite passée au milieu de la préparation : des mots sans le son ne servent plus.
        #expect(suivante(r, son: false, mots: true, transcription: false) == nil)
    }

    @Test func leSonAttendUnControleBonOuUnAccord() {
        var r = Exemples.enPreparation
        r.controle = Exemples.controle
        // La rédaction n'attend pas le son.
        #expect(suivante(r, son: true, mots: true, transcription: true) == .rediger)
        #expect(suivante(r, son: true, mots: true, transcription: true, automatique: true) == .supprimerSon)
        r.controle = Exemples.controleADouter
        #expect(suivante(r, son: true, mots: true, transcription: true, automatique: true) == .rediger)
        r.sonInutileLe = .now
        #expect(suivante(r, son: true, mots: true, transcription: true) == .supprimerSon)
        // Mesuré avant correction : noms validés, donc controle.json parti, et le son restait là pour toujours.
        r.controle = Exemples.controle
        r.sonInutileLe = nil
        #expect(suivante(r, son: true, mots: false, transcription: true, versions: [1], automatique: true) == .supprimerSon)
        // Autour d'une table, un son du Mac vide est normal.
        var table = Exemples.table
        table.controle = Exemples.controleDeTable
        #expect(suivante(table, son: true, mots: true, transcription: true, automatique: true) == .supprimerSon)
        table.visio = true
        #expect(suivante(table, son: true, mots: true, transcription: true, automatique: true) == .rediger)
    }

    @Test func pendantLEssaiLeSonAttendLaPersonne() { #expect(!Seuils.suppressionAutomatique) }

    @Test func uneNouvelleVersionSurvitAUneFermeture() {
        var r = Exemples.prete
        r.versionVoulue = 2
        #expect(suivante(r, son: false, mots: false, transcription: true, versions: [1]) == .rediger)
        r.versionVoulue = 0
        #expect(suivante(r, son: false, mots: false, transcription: true) == nil)
    }

    @Test func rienNePartSansAccord() {
        for statut in [Statut.enregistrement, .interrompue, .refusee, .aSupprimer] {
            var r = Exemples.enPreparation
            r.statut = statut
            #expect(suivante(r, son: true, mots: false, transcription: false) == nil)
        }
    }

    @Test func lesPrisesSeSuivent() {
        var r = Exemples.prete
        r.prises.append(PriseDeSon(numero: 2, debut: r.debut + 1200, prevenusLe: r.debut + 1190, duree: 60))
        #expect(r.duree == 521)
        #expect(r.position(dePrise: 1) == 0)
        #expect(r.position(dePrise: 2) == 462)
        #expect(r.fin == r.debut + 1260)
    }
}

@Suite struct PurgeTests {
    let jour = 86_400.0
    let pleine = Presence(son: true, voix: true, mots: true, transcription: true, versions: [1])
    let sansTexte = Presence(son: true, voix: false, mots: false, transcription: false, versions: [])
    let c = Exemples.conformite

    func purges(_ statut: Statut, _ p: Presence, apres jours: Double, _ c: Conformite? = nil) -> [Purge] {
        var r = Exemples.prete
        r.statut = statut
        return Purge.pour(r, p, maintenant: r.debut + jours * jour, c)
    }

    @Test func leSonNePasseJamaisSeptJours() {
        #expect(purges(.acceptee, pleine, apres: 6.9).isEmpty)
        #expect(purges(.acceptee, pleine, apres: 7) == [.son])
        // Même si la préparation a échoué et qu'aucun texte n'existe.
        #expect(purges(.acceptee, sansTexte, apres: 7) == [.son])
        #expect(purges(.interrompue, sansTexte, apres: 7) == [.son])
        // Extraits oubliés sans le son.
        #expect(purges(.acceptee, Presence(son: false, voix: true, mots: true, transcription: true, versions: []), apres: 8) == [.son])
        #expect(purges(.acceptee, Presence(son: false, voix: false, mots: false, transcription: true, versions: [1]), apres: 400).isEmpty)
        #expect(Exemples.prete.sonAuPlusTard == Exemples.prete.debut + 7 * jour)
    }

    @Test func uneCoupureSansReponseEstPrepareeATemps() {
        #expect(purges(.interrompue, sansTexte, apres: 4.9).isEmpty)
        #expect(purges(.interrompue, sansTexte, apres: 5.1) == [.preparer])
        #expect(Seuils.joursAvantPreparation < Seuils.joursSon)
    }

    @Test func uneSuppressionDemandeeSeTermineEtUnEnregistrementReste() {
        #expect(purges(.aSupprimer, sansTexte, apres: 0) == [.reunion])
        #expect(purges(.enregistrement, sansTexte, apres: 30, c).isEmpty)
    }

    /// Le refus est compté depuis la fin de l'enregistrement, ici 461 secondes après le début, et la personne a ses 24 heures :
    /// l'heure d'avance de la purge ne les entame pas.
    @Test func unRefusTientVingtQuatreHeures() {
        var r = Exemples.prete
        r.statut = .refusee
        func purges(_ r: Reunion, _ secondes: Double) -> [Purge] {
            Purge.pour(r, sansTexte, maintenant: r.supprimeeSansReponse + secondes + Seuils.purge, nil)
        }
        #expect(r.supprimeeSansReponse == r.debut + 461 + jour)
        #expect(purges(r, -1).isEmpty && purges(r, 0) == [.reunion])
        // Une veille ne compte pas dans la durée du son : l'heure du refus, quand elle est connue, passe avant.
        r.refuseLe = r.debut + 3 * 3600
        #expect(r.supprimeeSansReponse == r.debut + 3 * 3600 + jour)
    }

    /// Horloge en avance d'un an pendant la réunion, ou fiche modifiée : la date du dossier l'emporte.
    @Test func uneDateDansLeFuturNeGardeRien() {
        let r = Exemples.prete, creation = r.debut - 365 * jour
        #expect(Purge.pour(r, sansTexte, maintenant: creation + 7 * jour, nil).isEmpty)
        #expect(Purge.pour(r, sansTexte, maintenant: creation + 7 * jour, nil, creeLe: creation) == [.son])
        // Un dossier plus récent que la réunion ne repousse rien.
        #expect(Purge.pour(r, sansTexte, maintenant: r.debut + 7 * jour, nil, creeLe: r.debut + jour) == [.son])
    }

    @Test func lesTextesSuiventLaConformite() {
        let relue = Presence(son: false, voix: false, mots: false, transcription: true, versions: [1])
        #expect(purges(.acceptee, relue, apres: 89, c).isEmpty)
        #expect(purges(.acceptee, relue, apres: 90, c) == [.transcription])
        #expect(purges(.acceptee, relue, apres: 365, c) == [.reunion])
        // Version de mise au point : aucun texte n'est effacé.
        #expect(purges(.acceptee, relue, apres: 3650).isEmpty)
    }
}

@Suite struct TextesTests {
    @Test func lesHeuresSeLisent() {
        #expect(Horaire.instant(192.4) == "03:12")
        #expect(Horaire.instant(3734) == "1:02:14")
        #expect(Horaire.instant(-1) == "00:00")
    }

    @Test(arguments: [
        (0, "0 seconde"), (-3, "0 seconde"), (1.9, "1 seconde"), (59, "59 secondes"), (60, "1 minute"), (61, "1 minute 1 seconde"),
        (192.4, "3 minutes 12 secondes"), (3600, "1 heure"), (3605, "1 heure 5 secondes"), (3734, "1 heure 2 minutes 14 secondes"),
        (7260, "2 heures 1 minute"),
    ] as [(Double, String)])
    func lesHeuresSeDisent(_ secondes: Double, _ attendu: String) { #expect(Horaire.dit(secondes) == attendu) }

    @Test func lesMinutesGardeesSeDisent() {
        #expect(Horaire.minutesGardees(59) == "Moins d'une minute a été gardée.")
        #expect(Horaire.minutesGardees(119) == "La première minute est gardée.")
        #expect(Horaire.minutesGardees(32 * 60 + 40) == "Les 32 premières minutes sont gardées.")
    }

    @Test func lePremierDuMoisSEcrit1er() {
        let premier = Exemples.jour + 21 * 86_400
        #expect(Horaire.jour(premier) == "1er décembre 2026" && Horaire.jourEtMois(premier) == "1er décembre")
        #expect(Horaire.titreParDefaut(premier) == "Réunion du 1er décembre, \(Horaire.heure(premier))")
        #expect(Horaire.jour(Exemples.jour) == "10 novembre 2026" && Horaire.jour(premier + 10 * 86_400) == "11 décembre 2026")
        #expect(Horaire.titreParDefaut(Exemples.jour).hasPrefix("Réunion du 10 novembre, "))
    }

    /// Un fichier incomplet passerait à l'écran pour des règles validées.
    @Test func seulesDesReglesCompletesSontLues() throws {
        func lire(_ changement: (inout [String: Any]) -> Void) throws -> Conformite? {
            var c: [String: Any] = [
                "version": "2027-01-15", "responsable": "Société Exemple", "contact": "donnees@exemple.test",
                "notice": "https://exemple.test/notice", "joursTranscription": 90, "joursReunion": 365,
            ]
            changement(&c)
            return Conformite.lire(try JSONSerialization.data(withJSONObject: c))
        }
        #expect(try lire { _ in } == Exemples.conformite)
        #expect(try lire { $0["joursTranscription"] = 365 } != nil)
        for champ in ["version", "responsable", "contact", "notice"] {
            #expect(try lire { $0[champ] = "" } == nil && lire { $0[champ] = " \n" } == nil && lire { $0[champ] = nil } == nil)
        }
        #expect(try lire { $0["joursTranscription"] = 0 } == nil)
        #expect(try lire { ($0["joursTranscription"], $0["joursReunion"]) = (-1, 0) } == nil)
        #expect(try lire { $0["joursTranscription"] = 366 } == nil)
        #expect(Conformite.lire(Data()) == nil)
    }

    @Test func livraisonSansRepliImplicite() throws {
        let regles = try JSONEncoder().encode(Exemples.conformite)
        let texte = Data("Notice de démonstration".utf8)
        #expect(ProfilLivraison.lire("essai", regles: nil, notice: nil) == .essai)
        #expect(ProfilLivraison.lire("personnel", regles: nil, notice: nil) == .personnel)
        #expect(ProfilLivraison.personnel.conformite == nil)
        for profil in ["essai", "personnel", "autre", nil] {
            #expect(ProfilLivraison.lire(profil, regles: regles, notice: nil) == nil)
            #expect(ProfilLivraison.lire(profil, regles: nil, notice: texte) == nil)
            #expect(ProfilLivraison.lire(profil, regles: regles, notice: texte) == nil)
        }
        #expect(ProfilLivraison.lire(nil, regles: nil, notice: nil) == nil)
        #expect(ProfilLivraison.lire("autre", regles: nil, notice: nil) == nil)
        #expect(ProfilLivraison.lire("organisation", regles: regles, notice: texte) == .organisation(Exemples.conformite))
        for notice in [nil, Data(), Data([0xff]), Data(" \n\t".utf8), Data("\0".utf8), Data("\u{feff} ".utf8)] {
            #expect(ProfilLivraison.lire("organisation", regles: regles, notice: notice) == nil)
        }
        #expect(ProfilLivraison.lire("organisation", regles: nil, notice: texte) == nil)
        #expect(ProfilLivraison.lire("organisation", regles: Data(), notice: texte) == nil)
        #expect(TextesConformite.messageAuxParticipants(nil).contains("suppression manuelle"))
    }

    /// Le message lu aux participants dit la vérité du code : même durée, rien de promis sur ce qui peut sortir du Mac.
    @Test func leMessageAuxParticipantsDitCeQueLeCodeFait() {
        let court = TextesConformite.messageAuxParticipants(nil), complet = TextesConformite.messageAuxParticipants(Exemples.conformite)
        for m in [court, complet] {
            #expect(!m.contains("\n") && !m.contains("  ") && m.contains(" Vous pouvez refuser maintenant ou à tout moment : dites-le."))
            #expect(m.contains("au plus tard \(Seuils.joursSon) jours après la réunion") && !m.contains("dès que"))
            // Ce qui reste après le son, et ce qui se passe si rien ne tourne ce jour-là.
            #expect(m.contains("sauf un court extrait par voix") && m.contains("fermée ce jour-là, ils le sont à sa prochaine ouverture"))
        }
        // Rien ne touche l'adresse : elle doit s'ouvrir depuis une discussion en ligne.
        #expect(court.hasSuffix("dites-le.") && complet.hasSuffix("dites-le. Notice : https://exemple.test/notice"))
        for morceau in ["Société Exemple", "donnees@exemple.test", "https://exemple.test/notice", "90 jours", "365 jours"] {
            #expect(complet.contains(morceau) && !court.contains(morceau))
        }
        #expect(!(TextesConformite.promesse + court + complet).lowercased().contains("rien ne sort"))
    }

    @Test func leRappelNommeLesReunionsExclues() {
        #expect(TextesConformite.nEnregistrezPas
            == "N'enregistrez pas : comité social et économique (CSE), entretien RH ou disciplinaire, échange avec un avocat, "
                + "discussion pouvant mener à un ordre ou à une transaction.")
    }

    @Test func laMentionSuitLaRelecture() {
        #expect(TextesConformite.mention(reluLe: nil, par: "Antoine").hasPrefix("Brouillon non relu"))
        #expect(TextesConformite.mention(reluLe: Exemples.jour, par: "Antoine").contains("relu par Antoine le 10 novembre 2026"))
        #expect(!TextesConformite.mentionDeTranscription.contains("relu"))
    }

    /// Mêmes mots dans la fiche et dans la page d'avancement.
    @Test func laPhraseDuSonDitCeQuiReste() {
        var r = Exemples.prete
        func presence(son: Bool = false, extraits: Bool = false) -> Presence {
            var p = Presence(son: son, voix: true, mots: true, transcription: true, versions: [])
            p.extraits = extraits
            return p
        }
        #expect(r.sonEnMots(presence(son: true), redige: true) == "Le son est gardé jusqu'à votre relecture, au plus tard le 17 novembre.")
        // Sans compte rendu, il n'y a rien à relire.
        #expect(r.sonEnMots(presence(son: true), redige: false)?.contains("relecture") == false)
        #expect(r.sonEnMots(presence(), redige: true) == nil)
        r.sonSupprimeLe = Exemples.jour
        #expect(r.sonEnMots(presence(), redige: true) == "Le son a été supprimé le \(Horaire.moment(Exemples.jour)).")
        #expect(
            r.sonEnMots(presence(extraits: true), redige: true)?.hasSuffix("pour noter les noms, au plus tard jusqu'au 17 novembre.") == true)
    }

    @Test func unSonPartiAvantLaTranscriptionSeDit() {
        var r = Exemples.prete
        func perdu(transcription: Bool = false, versions: [Int] = []) -> Bool {
            r.sonPerdu(Presence(son: false, voix: false, mots: false, transcription: transcription, versions: versions)) != nil
        }
        #expect(!perdu())
        r.sonSupprimeLe = Exemples.jour
        #expect(perdu() && !perdu(transcription: true) && !perdu(versions: [1]))
        // Transcrite, puis supprimée par la personne : son contrôle est resté.
        r.controle = Exemples.controle
        #expect(!perdu())
    }
}

/// Fichiers tels que la première version les écrit. Si un de ces tests casse, d'anciennes réunions ne s'ouvriront plus.
@Suite struct FormatsTests {
    @Test func uneReunionDeLaPremiereVersionSOuvre() throws {
        let json = #"""
        {"controle":{"aRelire":[{"passage":{"debut":30,"fin":60},"piste":"autres","raison":"peuSur"}],"parole":320,"pistesVides":[]},
         "debut":1794315900,"id":"11111111-1111-1111-1111-111111111111",
         "incidents":[{"debut":1794316200,"fin":1794316500,"genre":{"veille":{}},"position":300},
                      {"debut":1794316500,"genre":{"rappel":{}},"position":300},
                      {"debut":1794316600,"fin":1794316612,"genre":{"pisteMuette":{"_0":"autres"}},"position":310}],
         "modele":"equipe","noms":{"0":"Antoine","1":"Karim"},
         "prises":[{"debut":1794315900,"duree":461,"numero":1,"prevenusLe":1794315890}],
         "revision":1,"statut":"acceptee","titre":"Espace client","versionVoulue":1}
        """#
        let r = try LigneJSON.lire(Reunion.self, Data(json.utf8))
        #expect(r.noms == [0: "Antoine", 1: "Karim"] && r.duree == 461 && r.incidents.map(\.genre) == [.veille, .rappel, .pisteMuette(.autres)])
        #expect(r.controle?.sonSupprimable(visio: r.visio) == false && r.sonInutileLe == nil)
        #expect(r.visio == nil && r.controle?.voix == nil)
    }

    @Test func uneSeparationDeLaPremiereVersionSOuvre() throws {
        // Des numéros que la version actuelle donnerait autrement : ceux du fichier restent.
        let json = #"""
        {"superpositions":[{"debut":40.5,"fin":41.5}],"variantes":[
         {"extraits":{"1":{"debut":38,"fin":46},"3":{"debut":50,"fin":51.5}},
          "tours":[{"debut":38,"fin":49,"voix":3},{"debut":50,"fin":51.5,"voix":1}]},
         {"extraits":{"7":{"debut":38,"fin":46}},"tours":[{"debut":38,"fin":49,"voix":7}]}]}
        """#
        let s = try LigneJSON.lire(Separation.self, Data(json.utf8))
        #expect(s.variantes.map { $0.tours.map(\.voix) } == [[3, 1], [7]] && s.variantes[0].extraits[3] == Intervalle(50, 51.5))
        #expect(s.superpositions(.autres) == [Intervalle(40.5, 41.5)])
        #expect(s.micro == nil && s.superpositionsMicro == nil && s.repetitions == nil)
        #expect(s.variantes(.moi).isEmpty && s.superpositions(.moi).isEmpty && s.numeros == [1, 3, 7])
    }

    @Test func unControleDeLaPremiereVersionSOuvre() throws {
        let json = #"""
        {"aRelire":[{"passage":{"debut":52.636,"fin":80.228},"piste":"moi","raison":"peuSur"}],"parole":320.5,"pistesVides":["autres"]}
        """#
        let c = try LigneJSON.lire(Controle.self, Data(json.utf8))
        #expect(c == Controle(parole: 320.5, aRelire: [.init(.moi, Intervalle(52.636, 80.228), .peuSur)], pistesVides: [.autres]))
        #expect(c.voix == nil && !c.aDesVoixANommer)
    }

    /// L'ancienne case était cochée sans que personne l'ait choisi : elle ne compte plus. Le reste est gardé.
    @Test func desReglagesDeLaPremiereVersionSOuvrent() throws {
        let json = #"""
        {"accueil":5,"essaiVisio":{"date":1794315900,"recu":true,"versions":"1 / 27.0.1"},"micro":{"id":"casque","nom":"Casque"},
         "nom":"Antoine","proposerEnregistrement":true,"vitesses":{"2":0.5},"vocabulaire":[{"mot":"Tilverne","variantes":["tilver ne"]}]}
        """#
        let r = try LigneJSON.lire(Reglages.self, Data(json.utf8))
        #expect(r.nom == "Antoine" && r.accueil == 5 && r.micro == Micro(id: "casque", nom: "Casque") && r.essaiVisio?.recu == true)
        #expect(r.vocabulaire == [Terme("Tilverne", variantes: ["tilver ne"])] && r.vitesses == [2: 0.5])
        #expect(r.proposerADistance == nil && Reglages().proposerADistance == nil)
    }

    @Test func lesReglagesRestentLisiblesEnCasDeRetourALaPremiereVersion() throws {
        struct PremiereVersion: Decodable {
            let nom: String
            let accueil: Int
            let proposerEnregistrement: Bool
            let vocabulaire: [Terme]
        }
        for valeur in [true, false] {
            let json = #"{"nom":"Camille","accueil":5,"proposerEnregistrement":\#(valeur),"vitesses":{},"vocabulaire":[]}"#
            var r = try LigneJSON.lire(Reglages.self, Data(json.utf8))
            #expect(r.proposerADistance == nil)
            r.vocabulaire = [Terme("Abricot")]
            let ancien = try LigneJSON.lire(PremiereVersion.self, LigneJSON.ecrire(r))
            #expect(ancien.proposerEnregistrement == valeur)
            r.proposerADistance = !valeur
            let modifie = try LigneJSON.lire(PremiereVersion.self, LigneJSON.ecrire(r))
            #expect(modifie.proposerEnregistrement == !valeur)
            #expect(ancien.nom == "Camille" && ancien.accueil == 5 && ancien.vocabulaire == r.vocabulaire)
        }
        let neuf = try LigneJSON.lire(PremiereVersion.self, LigneJSON.ecrire(Reglages()))
        #expect(!neuf.proposerEnregistrement)
        let sansAncienneCle = #"{"nom":"Camille","accueil":5,"vitesses":{},"vocabulaire":[],"proposerADistance":true}"#
        let r = try LigneJSON.lire(Reglages.self, Data(sansAncienneCle.utf8))
        #expect(r.proposerADistance == true && r.nom == "Camille")
    }

    @Test func unCompteRenduDeLaPremiereVersionSOuvre() throws {
        let json = #"""
        {"creeLe":1794316800,"decisions":[{"aVerifier":false,"id":"22222222-2222-2222-2222-222222222222","manuelle":false,
         "preuves":[211],"texte":"Budget validé."}],"modele":"equipe","questions":[],"resume":"Court.","revision":1,"sujets":[],
         "taches":[{"aVerifier":true,"action":"Appeler","id":"33333333-3333-3333-3333-333333333333","manuelle":false,
         "preuves":[230.5],"responsable":{"voix":{"_0":1}}},{"aVerifier":false,"action":"Relire","echeance":"vendredi",
         "id":"44444444-4444-4444-4444-444444444444","manuelle":true,"preuves":[],"responsable":{"nonPrecise":{}}}],"version":1}
        """#
        let c = try LigneJSON.lire(CompteRendu.self, Data(json.utf8))
        #expect(c.taches.map(\.responsable) == [.voix(1), .nonPrecise] && c.taches[1].echeance == "vendredi" && c.reluLe == nil)
    }

    @Test func uneTranscriptionDeLaPremiereVersionSOuvre() throws {
        let json = #"""
        {"repliques":[{"confiance":1,"debut":1,"echo":false,"fin":2,"numero":1,"piste":"moi",
         "remplacements":[{"mot":"Tilverne","origine":"tilver ne"}],"texte":"Chez Tilverne.","voix":0}],"variante":0}
        """#
        let t = try LigneJSON.lire(Transcription.self, Data(json.utf8)), r = t.repliques[0]
        #expect(t.varianteMicro == nil && t.variante(.moi) == 0)
        #expect(r.remplacements == [Remplacement(origine: "tilver ne", mot: "Tilverne")] && r.corrigee == nil)
    }
}
