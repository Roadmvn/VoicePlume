@testable import Assemblage
import Foundation
import Noyau
import OSLog
import Synchronization
import Testing

@Suite struct VocabulaireTests {
    /// Transcriptions de voix de synthèse. Les phrases répétées ne sont gardées qu'une fois.
    struct Mots: Decodable {
        let logiciels, prenoms, metier, textesMetier, textesCourants: [String]
    }

    private func corriger(_ textes: [String], _ termes: [String]) -> [(texte: String, remplacements: [Remplacement])] {
        let v = Vocabulaire(termes.map { Terme($0) }, DictionnaireDuMac(), attente: Vocabulaire.attente)
        return textes.map { v.corriger($0.split(separator: " ").map(String.init)) }
    }

    // MARK: Avec le dictionnaire du Mac

    @Test func aucunFauxRemplacementSurDesTextesCourants() throws {
        let m = try donnees(Mots.self, "vocabulaire")
        #expect(m.prenoms.count == 40 && m.logiciels.count == 40)
        for liste in [m.prenoms, m.logiciels] {
            let rendus = corriger(m.textesCourants, liste)
            #expect(rendus.flatMap(\.remplacements) == [])
            #expect(rendus.map(\.texte) == m.textesCourants)
        }
    }

    @Test func lesMotsDuMetierSontRetrouvesSansVariante() throws {
        let m = try donnees(Mots.self, "vocabulaire")
        let rendus = corriger(m.textesMetier, m.metier)
        let texte = rendus.map(\.texte).joined(separator: " ")
        // Quatre lectures de dix phrases : Wazuh y est dit trois fois, Zabbix deux fois, les autres une fois.
        let dits = ["Wazuh": 12, "Zabbix": 8]
        let retrouves = m.metier.reduce(0) { $0 + min(texte.ranges(of: $1).count, dits[$1] ?? 4) }
        print("Mots du métier : \(retrouves) sur 44. \(rendus.flatMap(\.remplacements).map { "\($0.origine) -> \($0.mot)" })")
        #expect(retrouves >= 28)
    }

    // MARK: Règles

    @Test func leRemplacementGardeLArticleEtLaPonctuation() throws {
        let r = AssembleurStandard.essai("Est-ce que l'Oazu, et share point.", [Terme("Wazuh"), Terme("SharePoint")])
        #expect(r.texte == "Est-ce que l'Wazuh, et SharePoint.")
        #expect(r.remplacements == [
            Remplacement(origine: "Oazu", mot: "Wazuh", place: 13), Remplacement(origine: "share point", mot: "SharePoint", place: 23),
        ])
    }

    @Test func retablirRendLeTexteDOrigine() throws {
        var r = AssembleurStandard.essai("Chez tilver ne, demain", [Terme("Tilverne")])
        #expect(r.texte == "Chez Tilverne, demain")
        r.retablir(r.remplacements[0])
        #expect(r.texte == "Chez tilver ne, demain")
    }

    /// Le mot juste est déjà là, plus tôt et plus tard : chaque remplacement retrouve quand même le sien.
    @Test func chaqueMotSeRetablitASaPlace() throws {
        let dit = "Tilverne et «tilver ne», l'Oazu, Tilverne puis tilver ne."
        var r = AssembleurStandard.essai(dit, [Terme("Tilverne", variantes: ["tilver ne"]), Terme("Wazuh")])
        #expect(r.texte == "Tilverne et «Tilverne», l'Wazuh, Tilverne puis Tilverne.")
        r.retablir(r.remplacements[2])
        #expect(r.texte == "Tilverne et «Tilverne», l'Wazuh, Tilverne puis tilver ne.")
        r.retablir(r.remplacements[0])
        r.retablir(r.remplacements[0])
        #expect(r.texte == dit && r.remplacements.isEmpty)
    }

    @Test func unMotFrancaisNEstRemplaceQueParUneVarianteSaisie() throws {
        let d = PetitDictionnaire(mots: ["mardi", "le", "tableau", "oiseux"])
        #expect(AssembleurStandard.essai("le tableau oiseux mardi", [Terme("Wazuh"), Terme("Mardik")], d).remplacements == [])
        let r = AssembleurStandard.essai("le tableau oiseux mardi", [Terme("Wazuh", variantes: ["Oiseux"]), Terme("Mardik")], d)
        #expect(r.texte == "le tableau Wazuh mardi")
    }

    @Test func uneVariantePasseAvantUneRessemblance() throws {
        // Sans la variante, « Zabix » ressemble à « Zabbix ».
        let termes = [Terme("Zabbix"), Terme("Sabrix", variantes: ["zabix"])]
        #expect(AssembleurStandard.essai("dans Zabix", termes).texte == "dans Sabrix")
        #expect(AssembleurStandard.essai("dans Zabix", [termes[0]]).texte == "dans Zabbix")
    }

    @Test func laVarianteLaPlusLongueGagneEtNeTraversePasLaPonctuation() throws {
        let termes = [Terme("Silver", variantes: ["tilver"]), Terme("Tilverne", variantes: ["tilver ne", "l'hiver ne"])]
        #expect(AssembleurStandard.essai("Tilver-ne et tilver ne", termes, DictionnaireMuet()).texte == "Tilverne et Tilverne")
        #expect(AssembleurStandard.essai("chez tilver, ne viens pas", termes, DictionnaireMuet()).texte == "chez Silver, ne viens pas")
        let r = AssembleurStandard.essai("avec l’hiver ne vient", termes, DictionnaireMuet())
        #expect(r.texte == "avec Tilverne vient")
        #expect(r.remplacements == [Remplacement(origine: "l’hiver ne", mot: "Tilverne", place: 5)])
    }

    @Test func uneVarianteGardeLesSignesQuiLEntourent() throws {
        let r = AssembleurStandard.essai("(oiseau) puis «l'oiseau»", [Terme("Wazuh", variantes: ["oiseau", "l'oiseau"])], DictionnaireMuet())
        #expect(r.texte == "(Wazuh) puis «Wazuh»")
        #expect(r.remplacements.map(\.origine) == ["oiseau", "l'oiseau"])
    }

    @Test func unMotDejaJusteNEstPasSignale() throws {
        #expect(AssembleurStandard.essai("Wazuh et SharePoint", [Terme("Wazuh", variantes: ["wazuh"]), Terme("SharePoint")]).remplacements == [])
    }

    @Test func desTermesVidesNeFontRien() throws {
        let r = AssembleurStandard.essai("Bonjour - à tous", [Terme(""), Terme("", variantes: ["bonjour"]), Terme("Wazuh", variantes: ["", " - "])])
        #expect(r.texte == "Bonjour - à tous" && r.remplacements == [])
    }

    // MARK: Dictionnaire en retard ou muet

    @Test func leDictionnaireMuetNeRemplaceRienParRessemblanceEtLeJournalLeDit() throws {
        let debut = Date.now
        let r = AssembleurStandard.essai("Zabix et Oazu", [Terme("Zabbix"), Terme("Wazuh", variantes: ["oazu"])], DictionnaireMuet())
        #expect(r.remplacements == [Remplacement(origine: "Oazu", mot: "Wazuh", place: 9)])

        let journal = try OSLogStore(scope: .currentProcessIdentifier)
        let lignes = try journal.getEntries(at: journal.position(date: debut)).compactMap { $0 as? OSLogEntryLog }
            .filter { $0.category == "vocabulaire" && $0.level == .error }
        let ligne = try #require(lignes.first)
        #expect(ligne.composedMessage == "Dictionnaire du Mac muet : plus aucun mot remplacé par ressemblance.")
    }

    @Test func leDictionnaireEnRetardEstAttendu() throws {
        final class EnRetard: Dictionnaire {
            let appels = Mutex(0)
            func connait(_ mot: String) -> Bool { appels.withLock { $0 += 1; return $0 <= 2 } }
        }
        #expect(AssembleurStandard.essai("dans Zabix", [Terme("Zabbix")], EnRetard()).texte == "dans Zabbix")
    }

    /// Expire à certaines questions, une ou plusieurs de suite. La toute première est la plus exposée.
    @Test(arguments: [1...1, 2...2, 1...2, 2...3, 1...3, 1...4]) func uneAbsenceNeFaitPasPerdreUnMot(absences: ClosedRange<Int>) throws {
        final class Distrait: Dictionnaire {
            let absences: ClosedRange<Int>, appels = Mutex(0)
            init(_ absences: ClosedRange<Int>) { self.absences = absences }
            func connait(_ mot: String) -> Bool { appels.withLock { $0 += 1; return absences.contains($0) } }
        }
        let r = AssembleurStandard.essai("Oazu Zabix", [Terme("Wazuh"), Terme("Zabbix")], Distrait(absences))
        #expect(r.texte == "Wazuh Zabbix")
    }
}
