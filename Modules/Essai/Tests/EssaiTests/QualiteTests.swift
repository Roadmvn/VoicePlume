@testable import essai
import Foundation
import Noyau
import Testing

struct QualiteTests {
    func fautes(_ attendu: String, _ lu: String, anglais: Set<String> = []) -> [Int] {
        let f = Qualite.fautes(Qualite.mots(attendu).map { ($0, anglais.contains(String($0))) }, Qualite.mots(lu))
        return [f.toutes, f.aPart]
    }

    @Test func unMotChangeAjouteOuOublieComptePourUn() {
        #expect(fautes("Le site est prêt.", "le site est prêt") == [0, 0])
        #expect(fautes("Le site est prêt.", "le site prêt") == [1, 0])
        #expect(fautes("Le site est prêt.", "le site il est presque") == [2, 0])
        #expect(fautes("", "bonjour") == [1, 0])
        #expect(fautes("bonjour à tous", "") == [3, 0])
    }

    @Test func lesPetitsNombresSEcriventCommeOnVeut() { #expect(fautes("trois points, un seul", "3 points 1 seul") == [0, 0]) }

    @Test func lesFautesDUneLangueSontComptesAPart() {
        #expect(fautes("on valide the new release demain", "on valide de nouveau release deux", anglais: ["the", "new", "release"]) == [3, 2])
        #expect(fautes("oui we ship it demain", "oui we it", anglais: ["we", "ship", "it"]) == [2, 1])
        #expect(fautes("oui we ship it", "oui we ship again it", anglais: ["we", "ship", "it"]) == [1, 1])
    }

    private func phrase(_ qui: String, _ debut: Double, _ fin: Double, _ piste: Piste = .autres) -> Verite.Phrase {
        .init(qui: qui, piste: piste, debut: debut, fin: fin, texte: "")
    }

    private func replique(_ voix: Int, _ debut: Double, _ fin: Double, _ piste: Piste = .autres, echo: Bool = false) -> Replique {
        Replique(numero: 1, piste: piste, voix: voix, debut: debut, fin: fin, texte: "", echo: echo)
    }

    private func personne(_ nom: String, _ piste: Piste, voix: String = "Thomas", niveau: Double? = nil) -> Verite.Participant {
        .init(nom: nom, piste: piste, voix: voix, niveauDb: niveau)
    }

    @Test func chaqueVoixPrendLeNomDeCelleQuElleRecouvre() {
        let v = Verite(
            id: "", titre: "", date: "",
            participants: [personne("Hugo", .moi), personne("Kate", .autres, voix: "Daniel (Anglais (R.-U.))")],
            repliques: [phrase("Hugo", 0, 5, .moi), phrase("Claire", 5, 10), phrase("Kate", 10, 20), phrase("Claire", 20, 24), phrase("Kate", 30, 32)])
        // La voix 2 est Claire coupée en deux, le dernier passage de Kate n'a aucun texte.
        let t = Transcription(repliques: [replique(0, 0, 5, .moi), replique(1, 5, 11), replique(3, 11, 20), replique(2, 20, 24)])
        let noms = Qualite.noms(t, v)
        #expect(noms == [0: "Hugo", 1: "Claire", 2: "Claire", 3: "Kate"])
        #expect(Qualite.bienAttribuees(t, .autres, v, noms) == (3, 4))
        #expect(Qualite.bienAttribuees(t, .moi, v, noms) == (1, 1))
        #expect(v.anglophones == ["Kate"])
    }

    @Test func lesVoixDuMicroSontNoteesAPart() {
        let v = Verite(
            id: "", titre: "", date: "",
            participants: [personne("Hugo", .moi), personne("Claire", .moi, niveau: -4), personne("Paul", .moi, niveau: -12), personne("Kate", .autres)],
            repliques: [
                phrase("Hugo", 0, 5, .moi), phrase("Paul", 10, 12, .moi), phrase("Kate", 12, 30), phrase("Claire", 14, 15, .moi),
                phrase("Claire", 20, 21, .moi),
            ])
        // Claire ne parle que pendant que Kate parle. Paul est pris pour Hugo. Le micro a repris Kate, passage masqué.
        let t = Transcription(repliques: [
            replique(2, 0, 5, .moi), replique(2, 10, 12, .moi), replique(1, 12, 30), replique(3, 13, 15, .moi),
            replique(3, 20, 21.5, .moi), replique(0, 12, 30, .moi, echo: true),
        ])
        let noms = Qualite.noms(t, v)
        #expect(noms == [0: "Hugo", 1: "Kate", 2: "Hugo", 3: "Claire"])
        #expect(Qualite.bienAttribuees(t, .moi, v, noms) == (3, 4))
        #expect(Qualite.bienAttribuees(t, .autres, v, noms) == (1, 1))
        #expect(v.eloignes == ["Paul"])
    }

    @Test func unPassageMasqueNeCompteJamaisCommeUneParole() {
        let v = Verite(
            id: "", titre: "", date: "", participants: [personne("Hugo", .moi), personne("Kate", .autres)],
            repliques: [phrase("Kate", 0, 10), phrase("Hugo", 2, 4, .moi)])
        let t = Transcription(repliques: [replique(1, 0, 10), replique(0, 0, 10, .moi, echo: true)])
        #expect(Qualite.bienAttribuees(t, .moi, v, Qualite.noms(t, v)) == (0, 1))
    }
}

struct ReferenceTests {
    let fichier = URL.temporaryDirectory.appending(path: "reference-\(UUID().uuidString).json")

    @Test func uneVersionMoinsBonneEstRefusee() throws {
        defer { try? FileManager.default.removeItem(at: fichier) }
        var r = try Reference(fichier)
        #expect(try r.juger("equipe", ["mots faux": 52, "points oubliés": 0], garder: false))
        #expect(try r.juger("equipe", ["mots faux": 52, "points oubliés": 0], garder: true))
        var relue = try Reference(fichier)
        #expect(try relue.juger("equipe", ["mots faux": 50, "points oubliés": 0], garder: false))
        #expect(try !relue.juger("equipe", ["mots faux": 53, "points oubliés": 0], garder: false))
        #expect(relue.pertes("equipe", ["mots faux": 40, "points oubliés": 1]) == ["points oubliés : 1 au lieu de 0"])
        // Sans compte rendu, les points ne sont pas comparés.
        #expect(try relue.juger("equipe", ["mots faux": 52], garder: false))
        #expect(try relue.juger("courte", ["mots faux": 99], garder: false))
    }
}

struct EpreuveTests {
    let titres = ["equipe": "Espace client", "echo": "Archives"]
    let budget = Epreuve.Question(texte: "Quel budget ?", reunion: "equipe", attendus: ["12 500|douze mille cinq cents", "euros"])
    let inconnue = Epreuve.Question(texte: "Qui a gagné ?", reunion: nil, attendus: nil)

    func reponse(_ texte: String, _ titre: String) -> Reponse {
        .trouvee(texte: texte, preuves: [Passage(reunion: UUID(), titre: titre, date: .now, instant: 0, texte: "")])
    }

    @Test func laReponseDoitEtreJusteEtVenirDeLaBonneReunion() {
        #expect(Epreuve.juger(budget, reponse("Douze mille cinq cents euros.", "Espace client"), titres: titres) == .juste)
        #expect(Epreuve.juger(budget, reponse("14 000 euros", "Espace client"), titres: titres) == .fausse)
        #expect(Epreuve.juger(budget, reponse("12 500 euros", "Archives"), titres: titres) == .fausse)
        #expect(Epreuve.juger(budget, .pasTrouve, titres: titres) == .manquee)
        #expect(Epreuve.juger(inconnue, .pasTrouve, titres: titres) == .juste)
        #expect(Epreuve.juger(inconnue, reponse("Karim", "Espace client"), titres: titres) == .fausse)
    }
}
