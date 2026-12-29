import Doublures
import EcranInvisible
import Foundation
import Noyau
import Testing
@testable import EcransReunions

@MainActor @Suite struct ReglagesTests {
    private let installation = Installation(
        machine: Machine(memoireGo: 16, puceApple: true), version: "", notice: nil, licences: nil)

    @Test func vocabulaireNettoye() {
        let v = Vocabulaire([Terme("Tilverne", variantes: ["tilver ne"])])
        #expect(v.termes == [Terme("Tilverne", variantes: ["tilver ne"])])
        v.lignes.append(.init(mot: "  ", variantes: "rien"))
        v.lignes.append(.init(mot: " Aubrac ", variantes: "aubraque, , au brac "))
        v.lignes.append(.init(mot: "TILVERNE", variantes: "autre"))
        #expect(v.termes == [Terme("Tilverne", variantes: ["tilver ne"]), Terme("Aubrac", variantes: ["aubraque", "au brac"])])
        #expect(v.doublons == [v.lignes[3].id])
    }

    /// Un mot ajouté depuis une fiche pendant que les réglages sont ouverts n'est pas effacé à leur fermeture.
    @Test func motAjouteDepuisUneFiche() {
        let catalogue = Contexte.exemple().catalogue
        let v = Vocabulaire(catalogue.reglages.vocabulaire)
        v.lignes.append(.init(mot: "Aubrac"))
        catalogue.regler {
            $0.vocabulaire[0].variantes.append("til verne")
            $0.vocabulaire.append(Terme("DORA", variantes: ["dora"]))
        }
        v.enregistrer(dans: catalogue)
        let attendus = [
            Terme("Tilverne", variantes: ["tilver ne", "til verne"]), Terme("Aubrac"), Terme("DORA", variantes: ["dora"]),
        ]
        #expect(catalogue.reglages.vocabulaire == attendus)
        // Un mot supprimé ici ne revient pas.
        v.lignes.removeFirst()
        v.enregistrer(dans: catalogue)
        #expect(catalogue.reglages.vocabulaire == Array(attendus.dropFirst()))
    }

    /// macOS donne un nouveau nom au même appareil, ou l'appareil n'est plus là.
    @Test func leMicroChoisiSeReconnaitEtSeDitDebranche() {
        let mac = Micro(id: "interne", nom: "Micro du MacBook Air"), casque = Micro(id: "casque", nom: "Casque de Karim")
        let ancien = Micro(id: "casque", nom: "Casque")
        let branche = ListeDesMicros([mac, casque], garde: ancien)
        #expect(branche.choisi == casque && branche.proposes == [nil, mac, casque])
        #expect(branche.nom(branche.choisi) == "Casque de Karim")
        let debranche = ListeDesMicros([mac], garde: ancien)
        #expect(debranche.choisi == ancien && debranche.proposes == [nil, mac, ancien])
        #expect(debranche.nom(ancien) == "Casque (débranché)" && debranche.nom(mac) == "Micro du MacBook Air")
        #expect(ListeDesMicros([mac], garde: nil).proposes == [nil, mac])
    }

    /// Une case cochée alors que macOS a refusé ferait croire que l'application s'ouvrira seule.
    @Test func laCaseMontreCeQueLeMacAAccepte() {
        let gestes = GestesDuMac(), ouverture = Ouverture()
        ouverture.lire(gestes)
        #expect(!ouverture.active && !ouverture.refusee)
        gestes.refuse = true
        ouverture.regler(true, gestes)
        #expect(!ouverture.active && ouverture.refusee)
        gestes.refuse = false
        ouverture.regler(true, gestes)
        #expect(ouverture.active && !ouverture.refusee)
        // Changé dans les Réglages du Mac pendant que la fenêtre était fermée.
        gestes.ouvreALaSession = false
        ouverture.lire(gestes)
        #expect(!ouverture.active)
    }

    @Test func essaiDuSonGarde() async {
        for recu in [true, false] {
            let c = Contexte.exemple(autorisations: FaussesAutorisations(visioRecue: recu))
            let essai = EssaiDuSon()
            #expect(EssaiDuSon.phrase(c.catalogue.reglages.essaiVisio) == "Son du Mac : jamais vérifié")
            await essai.lancer(c)
            #expect(!essai.enCours)
            #expect(c.catalogue.sonDuMacRecu == recu && c.catalogue.reglages.essaiVisio?.recu == recu)
            #expect(EssaiDuSon.phrase(c.catalogue.reglages.essaiVisio).hasPrefix(
                recu ? "Son du Mac : reçu à la dernière vérification, le " : "Son du Mac : non reçu à la dernière vérification"))
            // Facultatif : sans lui, le micro suffit pour enregistrer.
            #expect(c.alertes(.autorise).isEmpty)
        }
    }

    @Test func essaiARefaireApresUneMiseAJour() {
        let s = Scene()
        s.catalogue.regler { $0.essaiVisio = .init(date: jour, recu: true, versions: "ancienne") }
        #expect(EssaiDuSon.phrase(s.catalogue.reglages.essaiVisio) == "Son du Mac : à vérifier de nouveau après une mise à jour")
    }

    /// Un seul mot pour ce geste : « vérifier ». Et sans micro, on ne conseille pas un casque : il n'entend que celui qui le porte.
    @Test(arguments: [nil, false, true]) func lesAutorisationsParlentSimplement(essai: Bool?) {
        let s = Scene(essai: essai, autorisations: FaussesAutorisations(micro: .absent))
        let ecran = EcranInvisible(PageDeReglages(s.contexte, installation, .autorisations))
        #expect(ecran.textes.contains("Branchez un micro.") && ecran.noms(.button).contains("Vérifier le son du Mac"))
        #expect(!(ecran.textes + ecran.noms(.button)).contains { $0.localizedCaseInsensitiveContains("test") })
    }

    /// Autour d'une table, le son du Mac ne sert pas : ne l'avoir jamais vérifié ne s'affiche pas comme un défaut.
    @Test func jamaisVerifieNEstPasUnDefaut() {
        #expect(Voyant(sonDuMac: Scene(essai: nil).catalogue) == .neutre)
        #expect(Voyant(sonDuMac: Scene(essai: true).catalogue) == .bon)
        let s = Scene(essai: false)
        #expect(Voyant(sonDuMac: s.catalogue) == .defaut)
        // Reçu, mais avec une ancienne version : l'accès est peut-être perdu.
        s.catalogue.regler { $0.essaiVisio = .init(date: jour, recu: true, versions: "ancienne") }
        #expect(Voyant(sonDuMac: s.catalogue) == .defaut)
    }

    /// Personne ne l'a demandé : l'application ne propose rien d'elle-même tant que la case n'est pas cochée.
    @Test func laPropositionEstDecocheeAuDepart() {
        let s = Scene()
        #expect(EcranInvisible(PageDeReglages(s.contexte, installation, .general)).noms(.checkBox) == [
            "Ouvrir VoicePlume quand j'ouvre ma session", "Proposer d'enregistrer quand une réunion à distance commence",
        ])
        #expect(!s.catalogue.propose)
        s.catalogue.propose = true
        #expect(s.catalogue.reglages.proposerADistance == true)
    }

    /// Les durées affichées sont celles du code qui supprime. Rien n'est promis sur ce qu'une copie devient.
    @Test func garantiesTenues() {
        let phrases = Garanties.phrases(Exemples.conformite).joined(separator: " ")
        #expect(phrases.contains(TextesConformite.promesse))
        #expect(phrases.contains(TextesConformite.limite))
        #expect(phrases.contains("\(Seuils.joursSon) jours"))
        #expect(phrases.contains("90 jours"))
        #expect(!Garanties.phrases(nil).joined().contains("90 jours"))
        #expect(phrases.contains(TextesConformite.applicationFermee))
    }

    @Test func sansOuvertureAvecLaSessionLesSuppressionsAttendent() throws {
        let s = Scene()
        let textes = {
            let ouverture = Ouverture()
            ouverture.lire(s.contexte.gestes)
            return EcranInvisible(PageDeReglages(s.contexte, installation, .general, ouverture: ouverture)).textes
        }
        try s.contexte.gestes.ouvrirALaSession(true)
        #expect(!textes().contains(TextesConformite.sansOuverture))
        try s.contexte.gestes.ouvrirALaSession(false)
        #expect(textes().contains(TextesConformite.sansOuverture))
    }
}

private final class GestesDuMac: GestesSysteme {
    var ouvreALaSession = false
    var refuse = false

    func ouvrirReglagesDuMac(_ autorisation: Autorisation) {}
    func ouvrirALaSession(_ actif: Bool) throws {
        if refuse { throw ErreurReunions.ecritureImpossible }
        ouvreALaSession = actif
    }
}
