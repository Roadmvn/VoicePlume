import Doublures
@testable import essai
import Foundation
import Noyau
import Testing

struct CoupuresTests {
    let dossier = DossierReunion(.temporaryDirectory.appending(path: "coupures-\(UUID().uuidString)", directoryHint: .isDirectory))

    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url) }

    @Test func chaqueEtapeDuSonEstTueeUneSeuleFois() {
        let c = Coupes()
        for d in [DemandeMoteur.transcrire(dossier), .separer(dossier, vocabulaire: [])] {
            #expect([0.1, 0.6, 0.7, 0.1, 0.9].map { c.tuer(d, $0) } == [false, false, true, false, false])
        }
    }

    @Test func laRedactionEstTueeApresSonPremierMorceau() throws {
        defer { nettoyer() }
        let c = Coupes(), d = DemandeMoteur.rediger(dossier, DemandeDeRedaction(version: 1, revision: 1, modele: .equipe, noms: [:]))
        #expect(!c.tuer(d, 0.5))
        try dossier.ecrire("lu", .morceau(version: 1, numero: 0))
        #expect(c.tuer(d, 0.5) && !c.tuer(d, 0.1))
        try dossier.ecrire("lu aussi", .morceau(version: 1, numero: 1))
        #expect(!c.tuer(d, 0.6) && c.morceauxGardes == (1, 0))
        try dossier.ecrire("refait", .morceau(version: 1, numero: 0))
        #expect(!c.tuer(d, 0.7) && c.morceauxGardes == (1, 1))
    }

    enum Defaut: CaseIterable { case aucun, jamaisTue, tueDeuxFois, resultatChange, resultatAbsent, aucunMorceau, morceauRefait }

    @Test(arguments: Defaut.allCases) func chaqueDefautDUneRepriseSeVoit(_ defaut: Defaut) throws {
        defer { nettoyer() }
        func passe(_ nom: String, _ finis: [Bool]) throws -> Passe {
            let d = DossierReunion(dossier.url.appending(path: nom))
            try d.ecrire(Exemples.mots, .mots)
            try d.ecrire(Exemples.transcription, .transcription)
            try d.ecrire(Exemples.compteRendu, .compteRendu(version: 1))
            return Passe(dossier: d, releves: finis.map { Releve(nom: "rédiger", mesure: $0 ? Mesure(secondes: 1, picMo: 1, picNeuralMo: 0) : nil) })
        }
        let entiere = try passe("entiere", [true])
        let coupee = try passe("coupee", defaut == .jamaisTue ? [true] : defaut == .tueDeuxFois ? [false, false, true] : [false, true])
        if defaut == .resultatChange { try coupee.dossier.ecrire(MotsTranscrits(moi: Exemples.mots.moi, autres: .vide), .mots) }
        if defaut == .resultatAbsent { try FileManager.default.removeItem(at: coupee.dossier.url(.transcription)) }
        let morceaux = (gardes: defaut == .aucunMorceau ? 0 : 2, reecrits: defaut == .morceauRefait ? 1 : 0)
        #expect(try comparer(entiere, coupee, morceaux) == (defaut == .aucun))
    }

    @Test func seulesLHeureEtLesIdentifiantsPeuventChanger() throws {
        defer { nettoyer() }
        func ecrire(_ nom: String, _ json: String) throws -> URL {
            let url = dossier.url.appending(path: nom)
            try Disque.ecrire(Data(json.utf8), url)
            return url
        }
        let a = try ecrire("a", #"{"creeLe": 1, "decisions": [{"id": "x", "texte": "oui"}]}"#)
        #expect(try contenu(a) == contenu(ecrire("b", #"{"creeLe": 2, "decisions": [{"id": "y", "texte": "oui"}]}"#)))
        #expect(try contenu(a) != contenu(ecrire("c", #"{"creeLe": 1, "decisions": [{"id": "x", "texte": "non"}]}"#)))
        #expect(try contenu(a) != contenu(dossier.url.appending(path: "absent")))
    }
}
