import Doublures
import EcranInvisible
import Foundation
import Noyau
import SwiftUI
import Testing
@testable import EcransReunions

@MainActor @Suite struct PartieDroiteTests {
    @Test func laFicheAttendLeCompteRendu() {
        let s = Scene(texte: true, son: true)
        s.enCours(.rediger)
        guard case .avancement = s.contexte.droite else { Issue.record("avancement attendu"); return }
        s.contexte.lireLaTranscription(s.id)
        #expect(s.contexte.droite == .fiche(s.id))
    }

    /// Une nouvelle rédaction laisse lire l'ancienne.
    @Test func ancienneVersionLisiblePendantLaSuivante() {
        let s = Scene(texte: true, versions: [1])
        s.enCours(.rediger)
        #expect(s.contexte.droite == .fiche(s.id))
    }

    /// Trop courte pour un compte rendu, et son son a résisté : plus rien ne se prépare, la fiche s'ouvre.
    @Test func unSonQuiResisteNeCachePasLaFiche() {
        let s = Scene(texte: true, son: true)
        s.enCours(.supprimerSon, .arretee(.interne))
        #expect(s.contexte.droite == .fiche(s.id))
        #expect(s.ligne == .suppression)
    }

    /// Une préparation peut attendre longtemps : les notes, elles, se lisent et s'écrivent tout de suite.
    @Test(arguments: Onglet.allCases) func lAvancementNePrendQueLaPlaceDuResume(onglet: Onglet) {
        let s = Scene(son: true)
        s.enCours(.transcrire, .arretee(.disquePlein))
        s.contexte.aiguillage.onglet = onglet
        #expect((s.contexte.droite == .fiche(s.id)) == (onglet != .resume))
    }

    /// Entre l'accord de la personne et le passage de la file, l'écran ne montre pas une fiche vide.
    @Test func attenteAvantLExamen() {
        let s = Scene(reunion(.interrompue), son: true)
        s.contexte.preparer(s.id)
        #expect(s.atelier.examinees == [s.id])
        let attendue = EtatPreparation(etape: .transcrire, activite: .enAttente(.tour))
        #expect(s.contexte.droite == .avancement(s.catalogue[s.id]!, attendue))
    }

    @Test func reunionAbimeeListeeAvecSonAction() {
        let c = Contexte.exemple(), abimee = UUID()
        (c.rangement as! RangementEnMemoire).abimer(abimee)
        c.catalogue.recharger()
        #expect(c.sansFiche == [abimee])
        #expect(c.voisine(1) == abimee)
        c.choisir(abimee)
        #expect(c.droite == .abimee(abimee))
        c.choisir(c.catalogue.reunions[0].id)
        #expect(c.droite != .abimee(abimee))
    }

    /// Un de ses textes est abîmé, pas sa fiche : elle garde sa ligne et son titre, avec son action.
    @Test func reunionAbimeeDontLeTitreEstConnu() {
        let s = Scene(texte: true)
        s.rangement.abimer(s.id)
        _ = s.catalogue.transcription(s.id)
        #expect(s.contexte.sansFiche.isEmpty)
        #expect(s.ligne == .illisible)
        #expect(s.contexte.droite == .abimee(s.id))
    }

    @Test func dossierIntrouvableNInvitePasACreer() {
        let c = Contexte.exemple(rangement: RangementEnMemoire())
        #expect(c.droite == .vide)
        c.catalogue.signaler(.dossierIntrouvable)
        #expect(c.droite == .rien)
    }

    @Test func laFenetreSOuvreSurLaCoupure() {
        let c = Contexte.exemple()
        c.ouvrirCeQuiAttend()
        #expect(c.aiguillage.reunion == Exemples.interrompue.id)
        c.aiguillage.reunion = Exemples.prete.id
        c.ouvrirCeQuiAttend()
        #expect(c.aiguillage.reunion == Exemples.prete.id)
    }

    /// La réunion continue peut-être autour de la table : la suite se propose pendant une heure, ou tant qu'on est à distance.
    @Test func laSuiteEstProposeePendantUneHeure() {
        func ecran(_ minutes: Double, visio: Bool = false, table: Bool = false, enregistrable: Bool = true) -> EcranInvisible {
            var r = reunion(.interrompue, debut: .now - (32 + minutes) * 60)
            r.visio = table ? false : nil
            let s = Scene(r, son: true)
            s.seance.visioEnCours = visio
            return EcranInvisible(EnregistrementRetrouve(contexte: s.contexte, reunion: r, enregistrable: enregistrable))
        }
        func propose(_ e: EcranInvisible) -> Bool { e.noms(.button).contains("Enregistrer la suite…") }
        let recente = ecran(59)
        #expect(propose(recente) && recente.textes.contains("Les 32 premières minutes sont gardées."))
        #expect(recente.textes.contains("Si la réunion continue, vous pouvez ajouter la suite à cet enregistrement."))
        let ancienne = ecran(61)
        #expect(!propose(ancienne) && ancienne.textes.contains("La suite de la réunion n'a pas été enregistrée."))
        let aDistance = ecran(61, visio: true)
        #expect(propose(aDistance))
        #expect(aDistance.textes.contains("Un appel est en cours. Si c’est la même réunion, enregistrez la suite."))
        #expect(!propose(ecran(61, visio: true, table: true)))
        #expect(!propose(ecran(59, enregistrable: false)))
    }

    @Test func reprendreApresPerteDuMicroGardeLaBonneReunion() throws {
        let r = reunion(.interrompue, debut: .now - 40 * 60)
        let s = Scene(r, son: true, autorisations: FaussesAutorisations(micro: .refuse))
        #expect(!s.contexte.microAReautoriser(.refuse))
        s.catalogue.regler { $0.accueil = 5 }
        #expect(s.contexte.microAReautoriser(.refuse))
        #expect(!s.contexte.microAReautoriser(.autorise))
        let panneau = EcranInvisible(FenetrePrincipale(s.contexte) { _ in EmptyView() }, taille: CGSize(width: 900, height: 600))
        #expect(panneau.noms(.button).contains("Autoriser le micro pour reprendre…"))
        #expect(!panneau.noms(.button).contains("Autoriser le micro"))
        try panneau.cliquer("Autoriser le micro pour reprendre…")
        #expect(s.seance.etat == .rappel(suiteDe: r.id))
    }

    @Test func appelSuivantAvecMicroRefuseOuvreUneNouvelleFiche() throws {
        let r = reunion(.interrompue, debut: .now - 100 * 60)
        let s = Scene(r, son: true, autorisations: FaussesAutorisations(micro: .refuse))
        s.catalogue.regler { $0.accueil = 5 }
        s.seance.visioEnCours = true
        let panneau = EcranInvisible(FenetrePrincipale(s.contexte) { _ in EmptyView() }, taille: CGSize(width: 900, height: 600))
        #expect(panneau.noms(.button).contains("Autoriser le micro pour reprendre…"))
        try panneau.cliquer("Nouvelle réunion…")
        #expect(s.seance.etat == .rappel(suiteDe: nil))
    }

    @Test func disquePleinEntreAffichageEtReprise() {
        let r = reunion(.interrompue, debut: .now - 40 * 60)
        let s = Scene(r, son: true, autorisations: FaussesAutorisations(micro: .refuse))
        s.catalogue.regler { $0.accueil = 5 }
        let page = EnregistrementRetrouve(contexte: s.contexte, reunion: r, enregistrable: false, microBloque: true)
        s.catalogue.signaler(.disquePlein)
        #expect(!s.contexte.microAReautoriser(.refuse))
        page.demanderLaSuite()
        #expect(s.seance.etat == .repos)
    }

    @Test func sonIllisibleSupprimeSansLesNotes() {
        let s = Scene(reunion(.interrompue, minutes: 0), son: true, notes: "Rappeler Sophie")
        s.contexte.garderLesNotes(s.id)
        #expect(s.catalogue.presences[s.id]?.son == false)
        #expect(s.catalogue.notes[s.id] == "Rappeler Sophie")
        #expect(s.contexte.droite == .fiche(s.id))
        #expect(s.contexte.aiguillage.onglet == .notes)
        #expect(s.catalogue[s.id]?.sonSupprimeLe != nil)
    }

    @Test func sonIllisibleQuiNePartPas() {
        let s = Scene(reunion(.interrompue, minutes: 0), son: true)
        s.rangement.refuserDeSupprimer(.tout)
        s.contexte.garderLesNotes(s.id)
        #expect(s.catalogue[s.id]?.statut == .interrompue)
        #expect(s.contexte.droite == .retrouvee(s.catalogue[s.id]!))
    }
}

@MainActor @Suite struct AlerteTests {
    /// Un problème sans phrase passerait inaperçu, deux problèmes à la même phrase aussi.
    @Test func chaqueProblemeASaPhrase() {
        let phrases = Probleme.allCases.map { probleme in
            let s = Scene()
            s.catalogue.signaler(probleme)
            return s.contexte.alertes(.autorise).map(\.phrase)
        }
        #expect(phrases.allSatisfy { $0.count == 1 })
        #expect(Set(phrases).count == Probleme.allCases.count)
    }

    @Test func laPlusGraveSeule() {
        let s = Scene()
        s.atelier.mac = .arrete(.interrompu)
        #expect(s.contexte.alertes(.refuse).first == .autorisation)
        s.catalogue.signaler(.disquePlein)
        #expect(s.contexte.alertes(.refuse).first == .disque)
        s.catalogue.signaler(.modelesAbimes)
        #expect(s.contexte.alertes(.refuse).first == .installationAbimee)
        s.catalogue.signaler(.dossierIntrouvable)
        #expect(s.contexte.alertes(.refuse).first == .dossier)
    }

    /// Le bandeau ne montre qu'un problème. Les autres empêchent toujours d'enregistrer.
    @Test func unProblemeCacheEmpecheToujoursDEnregistrer() {
        let s = Scene()
        s.catalogue.signaler(.modelesManquants)
        s.catalogue.signaler(.suppressionImpossible)
        #expect(s.contexte.alertes(.autorise) == [.suppression, .installation])
        #expect(s.contexte.alertes(.autorise).contains(where: \.empecheEnregistrer) && !Alerte.suppression.empecheEnregistrer)
    }

    @Test(arguments: [Statut.acceptee, .refusee]) func uneSuppressionRefuseeSeRecommence(statut: Statut) {
        let s = Scene(reunion(statut), texte: true, son: true)
        s.rangement.refuserDeSupprimer(.tout)
        s.catalogue.supprimer(s.id)
        #expect(s.contexte.droite == .suppressionRefusee(s.catalogue[s.id]!))
        #expect(s.ligne == .suppression)
        #expect(s.contexte.alertes(.autorise) == [.suppression])
        // Sa page le dit déjà : le bandeau ne le répète pas.
        #expect(s.contexte.alertes(.autorise, affichee: s.id).isEmpty)
        s.rangement.refuserDeSupprimer(nil)
        s.contexte.reparer(.suppression)
        #expect(s.catalogue[s.id] == nil && s.contexte.alertes(.autorise).isEmpty && s.contexte.droite == .vide)
    }

    @Test func enregistrerSeulementSiPossible() {
        #expect(Scene().contexte.alertes(.autorise).first == nil)
        // Le son du Mac jamais demandé, ou refusé, n'empêche rien.
        #expect(Scene(essai: nil).contexte.alertes(.autorise).isEmpty && Scene(essai: false).contexte.alertes(.autorise).isEmpty)
        #expect(Scene().contexte.alertes(.refuse).first?.empecheEnregistrer == true)
        #expect(!Alerte.preparationDuMac(.interrompu).empecheEnregistrer)
        // Sans micro branché, le rappel le dit lui-même.
        #expect(Scene().contexte.alertes(.absent).first == nil)
    }

    @Test(arguments: 0...4) func laMiseEnPlaceNonFinieRouvreSaFenetre(pagesFinies: Int) {
        let s = Scene()
        s.catalogue.regler { $0.accueil = pagesFinies }
        var ouvertures = 0
        s.contexte.aiguillage.ouvrirMiseEnPlace = { ouvertures += 1 }
        s.contexte.reparer(.autorisation)
        #expect(ouvertures == 1 && s.seance.etat == .repos)
    }

    /// Le rappel montre lui-même l'autorisation qui manque : le bandeau ne la demande pas une seconde fois.
    @Test func uneAutorisationPerdueSeRedonneDansLeRappel() {
        let s = Scene()
        s.catalogue.regler { $0.accueil = 5 }
        s.contexte.aiguillage.ouvrirMiseEnPlace = { Issue.record("Le premier lancement est fini") }
        s.contexte.reparer(.autorisation)
        #expect(s.seance.etat == .rappel(suiteDe: nil))
        #expect(s.contexte.alertes(.refuse).isEmpty)
    }

    /// Le dossier revenu ou la place retrouvée, la file repart elle aussi : elle s'était arrêtée avec eux.
    @Test(arguments: [Alerte.installation, .installationAbimee, .preparationDuMac(.interrompu), .dossier, .disque])
    func verifierANouveauRelanceLaPreparation(alerte: Alerte) {
        let atelier = AtelierLent()
        Contexte.exemple(atelier: atelier).reparer(alerte)
        #expect(atelier.demarrages == 1)
    }

    /// Le bandeau part quand la place est revenue, pas avant, et ce qui attendait est écrit.
    @Test(arguments: [Alerte.dossier, .suppression, .disque, .ecriture]) func reessayerEcritCeQuiAttend(alerte: Alerte) throws {
        let s = Scene()
        s.rangement.simulerDisquePlein(true)
        s.catalogue.noter("Une note", pour: s.id)
        s.contexte.reparer(alerte)
        #expect(s.contexte.alertes(.autorise) == [.disque])
        s.rangement.simulerDisquePlein(false)
        s.contexte.reparer(alerte)
        #expect(s.contexte.alertes(.autorise).isEmpty)
        #expect(try s.rangement.notes(s.id) == "Une note")
    }

    /// Un changement refusé sur-le-champ n'attend pas d'être réécrit : « Réessayer » doit quand même lever le bandeau.
    @Test func disquePleinSansEcritureEnAttente() {
        let s = Scene()
        s.rangement.simulerDisquePlein(true)
        s.contexte.renommer(s.id, "Autre titre")
        #expect(s.contexte.alertes(.autorise).first == .disque)
        s.rangement.simulerDisquePlein(false)
        s.contexte.reparer(.disque)
        #expect(s.contexte.alertes(.autorise).first == nil)
    }

    /// Quel que soit l'onglet ou la page, une seule fois, et avant ce qui est moins grave.
    @Test func unSonQuiResisteEstDansLeBandeau() {
        let s = Scene(texte: true, son: true)
        s.catalogue.signaler(.modelesManquants)
        s.enCours(.rediger)
        #expect(s.contexte.alertes(.refuse, affichee: s.id) == [.installation, .autorisation])
        s.contexte.supprimerLeSon(s.id)
        #expect(s.contexte.alertes(.refuse, affichee: s.id) == [.son(s.id), .installation, .autorisation])
        // Pendant une recherche ou sur une autre réunion, il ne parlerait de rien.
        #expect(s.contexte.alertes(.refuse) == [.installation, .autorisation])
        #expect(!Alerte.son(s.id).empecheEnregistrer)

        let demandes = s.atelier.examinees.count
        s.contexte.reparer(.son(s.id))
        #expect(s.atelier.examinees.count == demandes + 1)
    }
}
