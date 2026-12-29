import AppKit
import BancSeance
import EcranInvisible
import EcransSeance
import Testing

extension EcranInvisible {
    /// Tout ce que la personne lit ou entend : textes, boutons, menus, cases, champs, barres de niveau.
    var tout: [String] {
        textes + [NSAccessibility.Role.button, .popUpButton, .menuButton, .checkBox, .textField, .textArea, .group, .image, .unknown]
            .flatMap(noms)
    }
}

@MainActor @Suite struct TextesTests {
    /// « Visio » ne s'écrit nulle part. Une réunion autour d'une table n'entend pas parler de distance.
    @Test func chaqueEcranParleDeReunion() async {
        var lus: Set<String> = [], etats = 0, tables = 0
        var verification = Set(["04-son-du-mac-demande", "04-son-du-mac-verification", "04-son-du-mac-recu", "04-son-du-mac-non-recu"])
        await Etats.parcourir { etat in
            let ecran = EcranInvisible(etat.vue)
            let textes = ecran.tout + [etat.annonce].compactMap(\.self)
            if verification.remove(etat.nom) != nil {
                let boutons = ecran.noms(.button)
                let enCours = etat.nom == "04-son-du-mac-verification"
                let recu = etat.nom == "04-son-du-mac-recu"
                #expect(textes.contains { $0.contains("Un instant") && $0.contains("son du Mac") } == enCours)
                #expect(boutons.contains("Continuer") == recu)
                #expect(boutons.contains("Plus tard") == (!enCours && !recu))
            }
            if etat.nom.contains("-personnel") {
                #expect(!textes.contains { $0.contains("Version d’essai") })
            }
            #expect(textes.contains { !$0.isEmpty }, "\(etat.nom) : rien n'a été lu")
            for texte in textes {
                #expect(!texte.localizedCaseInsensitiveContains("visio"), "\(etat.nom) : \(texte)")
                if etat.table { #expect(!texte.localizedCaseInsensitiveContains("à distance"), "\(etat.nom) : \(texte)") }
            }
            lus.formUnion(textes)
            etats += 1
            if etat.table { tables += 1 }
        }
        #expect(verification.isEmpty)
        #expect(etats > 90 && tables > 40)
        // La lecture voit chaque sorte d'élément : sinon ce test ne prouverait rien.
        for attendu in [
            "Une réunion à distance a commencé", "Enregistrer aussi le son du Mac", "Ouvrir VoicePlume quand j'ouvre ma session",
            "Son du Mac : son reçu", "Enregistrement en cours",
        ] { #expect(lus.contains(attendu), "\(attendu) n'a pas été lu") }
    }
}
