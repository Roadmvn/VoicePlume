@testable import Assemblage
import Foundation
import Noyau
import Testing

/// Sans casque, le micro entend la visio avec 60 ms de retard, et parfois la personne par-dessus. Les voix sont du bruit modulé.
@Suite struct ParDessusTests {
    struct Phrase {
        let debut, fin: Double
        let visio, micro: String
        /// Passage où la personne parle, aussi fort que l'écho.
        var personne: Intervalle?
        var volume: Float = 1

        func mots(_ texte: String) -> [Mot] {
            let t = texte.split(separator: " "), pas = (fin - debut) / Double(t.count)
            return t.enumerated().map { Mot(String($1), debut + Double($0) * pas, debut + Double($0 + 1) * pas) }
        }
    }

    private let echos = [
        Phrase(debut: 0, fin: 4, visio: "Le camion arrive lundi matin avec les cartons.", micro: "Le camion arrive lundi matin avec des cartons."),
        Phrase(debut: 5, fin: 9, visio: "On attend trois devis avant la fin du mois.", micro: "On attend 3 devis avant la fin du mois."),
    ]
    private let refus = Phrase(
        debut: 10, fin: 14, visio: "Le transporteur demande une avance de mille euros.", micro: "Je refuse de payer un supplément pour ça.",
        personne: Intervalle(10, 14))

    /// Une syllabe toutes les 150 ms, plus ou moins forte. Même graine, même voix.
    private func voix(_ graine: UInt64, _ duree: Double) -> [Float] {
        var g = graine
        func hasard() -> Float {
            g = g &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(g >> 40) / Float(1 << 24)
        }
        var force: Float = 0
        return (0..<Int(duree * Double(FormatSon.cadence))).map { k in
            if k % (FormatSon.cadence * 3 / 20) == 0 { force = hasard() }
            return 0.3 * force * (2 * hasard() - 1)
        }
    }

    private func mots(_ phrases: [Phrase]) -> MotsTranscrits {
        MotsTranscrits(moi: piste(phrases.flatMap { $0.mots($0.micro) }), autres: piste(phrases.flatMap { $0.mots($0.visio) }))
    }

    /// Textes du micro masqués, puis gardés. Chaque phrase doit ressembler à la visio, sinon le cas ne prouve rien.
    private func trier(_ phrases: [Phrase]) throws -> (masques: [String], gardes: [String]) {
        try dossierTemporaire { d in
            let duree = phrases.last!.fin + 1, visio = voix(1, duree), personne = voix(2, duree), retard = FormatSon.cadence * 6 / 100
            let micro = visio.indices.map { k in
                let t = Double(k) / Double(FormatSon.cadence), p = phrases.last { $0.debut <= t }!
                let parle = p.personne.map { $0.debut <= t && t < $0.fin } ?? false
                return 0.5 * p.volume * ((k >= retard ? visio[k - retard] : 0) + (parle ? personne[k] : 0))
            }
            let son = SonPrepare(moi: d.appending(path: "moi.wav"), autres: d.appending(path: "autres.wav"))
            try ecrireWav(micro, son.moi)
            try ecrireWav(visio, son.autres)
            let echo = try Echo([], son)
            for p in phrases {
                let r = try #require(echo.ressemblance(Intervalle(p.debut, p.fin), 0...300))
                #expect(r.valeur >= Seuils.echo && abs(r.retard - 6) < 2, "\(p.micro)")
            }
            let t = try AssembleurStandard().micro(mots(phrases), son)
            return (t.filter(\.echo).map(\.texte), t.filter { !$0.echo }.map(\.texte))
        }
    }

    @Test func uneParoleDitePendantLEchoReste() throws {
        let (masques, gardes) = try trier(echos + [refus])
        #expect(gardes == [refus.micro])
        #expect(masques == [echos.map(\.micro).joined(separator: " ")])
    }

    /// La transcription étire le dernier mot de l'écho sur le premier de la réponse, qui ne doit pas être masqué.
    @Test func uneReponseColleeALEchoGardeSonPremierMot() throws {
        let reponse = Phrase(debut: 8.9, fin: 13, visio: refus.visio, micro: refus.micro, personne: Intervalle(8.9, 13))
        #expect(try trier(echos + [reponse]).gardes == [refus.micro])
    }

    @Test func unePhraseOuLesDeuxVoixSeMelentReste() throws {
        let melee = Phrase(
            debut: 10, fin: 16, visio: "Le bail se termine en janvier et le propriétaire veut le garder.",
            micro: "Le bail se termine en janvier non moi je préfère partir avant.", personne: Intervalle(13, 16))
        #expect(try trier(echos + [melee]).gardes == [melee.micro])
    }

    /// Le volume baisse : la personne et l'écho ensemble font le bruit que l'écho faisait seul au début.
    @Test func uneParoleResteQuandLeVolumeABaisse() throws {
        let (visio, micro) = (echos[0].visio, echos[0].micro)
        let suite = (0..<6).map { Phrase(debut: Double($0) * 5, fin: Double($0) * 5 + 4, visio: visio, micro: micro, volume: $0 < 4 ? 1 : 0.7) }
        let refus = Phrase(debut: 30, fin: 34, visio: refus.visio, micro: refus.micro, personne: Intervalle(30, 34), volume: 0.7)
        #expect(try trier(suite + [refus]).gardes == [refus.micro])
    }

    @Test(arguments: [
        ("Il faut neuf heures de route.", "Il faut 9h de route.", 1),
        // Rien de commun à lire, mais aucune voix ne s'ajoute à celle de la visio.
        ("La question est de savoir si on l'impose.", "Ma cuisine et le savon fuient dans la pose.", 1),
        // Un petit haut-parleur rend cette voix moins fort que les autres.
        ("La question est de savoir si on l'impose.", "Ma cuisine et le savon fuient dans la pose.", 0.7),
    ] as [(String, String, Float)])
    func unEchoMalTranscritResteMasque(visio: String, micro: String, volume: Float) throws {
        #expect(try trier(echos + [Phrase(debut: 10, fin: 13, visio: visio, micro: micro, volume: volume)]).gardes == [])
    }

    @Test func uneParoleGardeeMalgreLEchoEstSignalee() {
        let seule = Phrase(debut: 20, fin: 23, visio: "", micro: "Je m'en occupe demain matin.")
        func aRelire(_ repetitions: [Intervalle]) -> [Controle.ARelire] {
            let separation = Separation(variantes: [personne], repetitions: repetitions)
            return AssembleurStandard().controler(mots(echos + [refus, seule]), separation, Transcription(repliques: [])).aRelire
        }
        #expect(aRelire(echos.map { Intervalle($0.debut, $0.fin) }) == [.init(.moi, Intervalle(refus.debut, refus.fin), .peuSur)])
        // Au casque, aucune répétition : couper la parole ne rend pas le texte douteux.
        #expect(aRelire([]) == [])
    }
}
