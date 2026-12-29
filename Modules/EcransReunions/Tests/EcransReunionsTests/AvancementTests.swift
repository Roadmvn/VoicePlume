import Doublures
import EcranInvisible
import Foundation
import Noyau
import SwiftUI
import Testing
@testable import EcransReunions

@MainActor @Suite struct AvancementTests {
    /// La date vient du calcul qui supprime : 7 jours après la réunion.
    @Test func unEchecDitJusquAQuandLeSonEstGarde() {
        let t = Scene(son: true).texte(.transcrire, .arretee(.interrompu))
        #expect(t.phrases == ["L'enregistrement est gardé sur ce Mac, au plus tard jusqu'au 17 novembre."])
        #expect(t.bouton == .reessayer("Réessayer"))
    }

    @Test func uneSeuleRepriseApresUnDisquePlein() throws {
        let s = Scene(son: true)
        s.enCours(.transcrire, .arretee(.disquePlein))
        s.rangement.simulerDisquePlein(true)
        s.catalogue.signaler(.disquePlein)
        let ecran = EcranInvisible(FenetrePrincipale(s.contexte) { _ in EmptyView() }, taille: CGSize(width: 900, height: 600))
        #expect(ecran.noms(.button).filter { $0 == "Réessayer" }.count == 1)
        #expect(ecran.textes.filter { $0 == Alerte.disque.phrase }.count == 1)
        #expect(!ecran.noms(.button).contains("Enregistrer une réunion…"))
        try ecran.cliquer("Réessayer")
        #expect(s.atelier.examinees.isEmpty)
        s.rangement.simulerDisquePlein(false)
        try ecran.cliquer("Réessayer")
        #expect(!s.catalogue.problemes.contains(.disquePlein))
        #expect(s.atelier.examinees == [s.id])
    }

    @Test func chaqueCauseAUneConsigne() {
        let s = Scene(son: true)
        #expect(s.texte(.transcrire, .arretee(.disquePlein)).phrases.first == Alerte.disque.phrase)
        #expect(s.texte(.rediger, .arretee(.interne)).phrases == ["La transcription est prête."])
        // Le bandeau dit déjà qu'il manque des fichiers à l'application.
        #expect(s.texte(.rediger, .arretee(.modeleAbsent)).phrases == ["La transcription est prête."])
    }

    @Test func leMacSePrepareDAbord() {
        let t = Scene(son: true).texte(.transcrire, .enAttente(.preparationDuMac))
        #expect(t.phrases == ["Ce Mac se prépare d'abord. Cela n'arrive qu'à l'installation ou après une mise à jour."] && t.bouton == nil)
    }

    /// Insister ne passe outre ni un enregistrement, ni une alerte critique : pas de bouton sans effet.
    @Test func insisterSeulementQuandCelaSert() {
        let s = Scene(texte: true)
        #expect(s.texte(.rediger, .enAttente(.visio)).bouton == .insister("Rédiger maintenant"))
        #expect(s.texte(.separer, .enAttente(.visio)).bouton == .insister("Reprendre la préparation"))
        #expect(s.texte(.rediger, .enAttente(.memoire)).bouton == .insister("Reprendre la préparation"))
        #expect(s.texte(.rediger, .enAttente(.enregistrement)).bouton == nil)
        #expect(s.texte(.rediger, .enAttente(.tour)).bouton == nil)
        s.atelier.memoire = .critique
        #expect(s.texte(.rediger, .enAttente(.memoire)).bouton == nil)
    }

    @Test func pasDeCompteRenduPromisSansRedaction() {
        let s = Scene(son: true)
        #expect(s.texte(.transcrire, .enCours(part: 0, resteSecondes: nil)).titre == "Votre compte rendu se prépare")
        s.atelier.redactionPossible = false
        #expect(s.texte(.transcrire, .enCours(part: 0, resteSecondes: nil)).titre == "Votre transcription se prépare")
        #expect(s.contexte.etapes(s.catalogue[s.id]!) == [.transcrire, .separer])
    }

    @Test func supprimerLeSonPrevientLaFile() {
        let s = Scene(texte: true, son: true)
        s.contexte.supprimerLeSon(s.id)
        #expect(s.catalogue[s.id]?.sonInutileLe != nil)
        #expect(s.atelier.examinees == [s.id])
    }

    /// Sans accord de la personne, seule la file sait que la suppression automatique a échoué.
    @Test func echecDeSuppressionAnnonceParLaFile() {
        let s = Scene(texte: true, versions: [1], son: true)
        s.enCours(.supprimerSon, .arretee(.interne))
        #expect(s.contexte.sonNonSupprime(s.id))
        s.enCours(.supprimerSon)
        #expect(!s.contexte.sonNonSupprime(s.id))
    }

    /// La file supprime le son sans l'annoncer comme une étape : un son encore là après l'accord de la personne est un échec.
    @Test func sonEncoreLaApresLAccord() {
        let s = Scene(texte: true, son: true)
        s.enCours(.rediger)
        #expect(!s.contexte.sonNonSupprime(s.id))
        s.contexte.supprimerLeSon(s.id)
        #expect(s.contexte.sonNonSupprime(s.id))
        try? s.rangement.supprimer(.son, de: s.id)
        s.catalogue.relire(s.id)
        #expect(!s.contexte.sonNonSupprime(s.id))
    }

    /// Les dates affichées sont celles où la purge agit.
    @Test func datesSansReponse() {
        let coupee = reunion(.interrompue)
        let son = Presence(son: true, voix: false, mots: false, transcription: false, versions: [])
        #expect(Purge.pour(coupee, son, maintenant: coupee.prepareeSansReponse, nil) == [.preparer])
        #expect(Purge.pour(coupee, son, maintenant: coupee.prepareeSansReponse - 1, nil).isEmpty)
        let refusee = reunion(.refusee)
        // La purge passe avec une heure d'avance : la personne garde ses 24 heures entières.
        #expect(Purge.pour(refusee, son, maintenant: refusee.supprimeeSansReponse + Seuils.purge, nil) == [.reunion])
        #expect(Purge.pour(refusee, son, maintenant: refusee.supprimeeSansReponse + Seuils.purge - 1, nil).isEmpty)
        let ecran = EcranInvisible(RefusSansReponse(contexte: Scene(refusee, son: true).contexte, reunion: refusee))
        #expect(ecran.textes.contains { $0.hasSuffix("tout sera supprimé après le \(Horaire.moment(refusee.supprimeeSansReponse)).") })
    }

    /// Sans compte rendu à relire, le son ne peut pas « attendre la relecture ».
    @Test func laPhraseDuSonSuitCeQuiSePrepare() {
        func phrase(redaction: Bool) -> String? {
            let s = Scene(texte: true, son: true)
            s.atelier.redactionPossible = redaction
            let etat = EtatPreparation(etape: .separer, activite: .enCours(part: 0.4, resteSecondes: nil))
            return EcranInvisible(Avancement(contexte: s.contexte, reunion: s.catalogue[s.id]!, etat: etat)).textes
                .first { $0.hasPrefix("Le son est gardé") }
        }
        #expect(phrase(redaction: true)?.contains("relecture") == true)
        #expect(phrase(redaction: false)?.contains("relecture") == false)
    }

    /// Un son perdu avant sa transcription ne doit pas passer pour une réunion prête.
    @Test func unSonJamaisTranscritSeVoitDansLaListe() {
        var r = reunion()
        #expect(Scene(r).ligne == nil)
        r.sonSupprimeLe = jour
        #expect(Scene(r).ligne == .sansTexte)
        #expect(Scene(r, texte: true).ligne != .sansTexte)
    }
}
