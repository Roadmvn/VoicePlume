import AppKit
import Apparence
import Doublures
import EcranInvisible
import Noyau
import SwiftUI
import Testing
@testable import rendu_fiche

@testable import EcransFiche

@MainActor @Suite("La fiche à l'écran")
struct EcranTests {
    @Test("Le champ de macOS propose le changement d'auteur uniquement pour les mots sélectionnés")
    func selectionDeMots() throws {
        let essai = Essai(), lecture = essai.lecture()
        essai.contexte.aiguillage.onglet = .transcription
        lecture.commencerLaCorrection()
        let r = try #require(lecture.transcription?.repliques.first)
        let ecran = EcranInvisible(lecture)
        let action = "Attribuer la sélection"
        #expect(!ecran.noms(.menuButton).contains(action))
        try ecran.selectionner("petite dizaine", dans: r.texte)
        #expect(ecran.noms(.menuButton).filter { $0 == action }.count == 1)
        #expect(ecran.textes.contains { $0.contains("petite dizaine") })
        try ecran.selectionner(" ", dans: r.texte)
        #expect(!ecran.noms(.menuButton).contains(action))
    }

    @Test("Une seule personne, sélection puis attribution directe et Cmd Z", arguments: [false, true], [false, true])
    func attributionDirecte(auClavier: Bool, ancienne: Bool) throws {
        let initiale = ancienne ? 0 : 1
        let essai = Essai {
            $0.transcription = Transcription(repliques: [
                Replique(numero: 1, piste: .moi, voix: initiale, debut: 0, fin: 7, texte: "Tu viens ? Oui, merci. Très bien."),
                Replique(numero: 2, piste: .moi, voix: initiale, debut: 9, fin: 12, texte: "Les mêmes indices sur une autre ligne."),
            ])
            ($0.comptesRendus, $0.reunion.noms, $0.separation, $0.mots, $0.son) = ([:], ancienne ? [0: "Camille"] : [:], nil, nil, false)
        }
        let lecture = essai.lecture()
        essai.contexte.aiguillage.onglet = .transcription
        lecture.commencerLaCorrection()
        let t = try #require(lecture.transcription)
        let ecran = EcranInvisible(lecture)
        try ecran.selectionner("Oui, merci", dans: t.repliques[0].texte, auClavier: auClavier)
        try ecran.cliquer("Attribuer à une nouvelle personne")
        let resultat = try #require(lecture.transcription)
        #expect(resultat.repliques.map(\.voix) == [initiale, initiale + 1, initiale, initiale])
        #expect(resultat.repliques[1].texte == "Oui, merci. ")
        #expect(resultat.repliques.map(\.texte).joined() == t.repliques.map(\.texte).joined())
        #expect(resultat.repliques.last == t.repliques.last)
        ecran.annuler()
        #expect(lecture.transcription == t)
        #expect(lecture.reunion.noms == (ancienne ? [0: "Camille"] : [:]))
    }

    @Test("Passer d'une ligne à une autre identique ne réattribue que la sélection active", arguments: [0, 1])
    func memeTexteDeuxFois(ligne: Int) throws {
        let phrase = "Tu viens ? Oui, merci. Très bien."
        let essai = Essai {
            $0.transcription = Transcription(repliques: [
                Replique(numero: 1, piste: .moi, voix: 1, debut: 0, fin: 7, texte: phrase),
                Replique(numero: 2, piste: .moi, voix: 1, debut: 9, fin: 16, texte: phrase),
            ])
            ($0.comptesRendus, $0.reunion.noms, $0.separation, $0.mots, $0.son) = ([:], [:], nil, nil, false)
        }
        let l = essai.lecture()
        essai.contexte.aiguillage.onglet = .transcription
        l.commencerLaCorrection()
        let t = try #require(l.transcription), ecran = EcranInvisible(l)
        try ecran.selectionner("Oui, merci", dans: phrase, ligne: 1 - ligne)
        try ecran.selectionner("Oui, merci", dans: phrase, auClavier: true, ligne: ligne)
        let action = "Attribuer à une nouvelle personne"
        #expect(ecran.noms(.button).filter { $0 == action }.count == 1)
        try ecran.cliquer(action)
        let resultat = try #require(l.transcription)
        #expect(resultat.repliques.map(\.voix) == (ligne == 0 ? [1, 2, 1, 1] : [1, 1, 2, 1]))
        #expect(resultat.repliques.contains(t.repliques[1 - ligne]))
        ecran.annuler()
        #expect(l.transcription == t)
    }

    @Test("Une personne existante et une personne à nommer dans la liste des auteurs")
    func optionsDuMenu() throws {
        let l = Essai().lecture(), t = try #require(l.transcription)
        let source = t.repliques[0], plage = try #require(source.texte.range(of: "petite dizaine"))
        for (nom, voix) in [("Karim", 1), ("Quelqu'un d'autre", l.voixNouvelle)] {
            let gestionnaire = UndoManager()
            gestionnaire.groupsByEvent = false
            let ecran = EcranInvisible(VStack {
                AuteursDeSelection(lecture: l, autres: [1, 2]) {
                    l.attribuer(source, selection: plage, a: $0, annulation: gestionnaire)
                }
            })
            gestionnaire.beginUndoGrouping()
            try ecran.cliquer(nom)
            gestionnaire.endUndoGrouping()
            #expect(l.transcription?.repliques[1].texte == "petite dizaine " && l.transcription?.repliques[1].voix == voix)
            gestionnaire.undo()
            #expect(l.transcription == t)
        }
    }

    @Test func lesNomsSaisisNeSontPasNecessairementConfirmes() throws {
        for valides in [false, true] {
            let essai = Essai { $0.reunion.nomsReglesLe = valides ? Exemples.jour : nil }
            essai.contexte.aiguillage.onglet = .transcription
            let l = essai.lecture()
            try #require(l.voixSansNom == 0)
            let ecran = EcranInvisible(l)
            #expect(ecran.noms(.button).contains(valides ? "Modifier les noms" : "Vérifier les noms"))
            #expect(ecran.textes.contains("Les noms sont à vérifier.") == !valides)
        }
    }

    @Test func lesReponsesCourtesInvitentAVerifierLaVoix() {
        let essai = Essai(), l = essai.lecture()
        essai.contexte.aiguillage.onglet = .transcription
        let texte = "Vérifiez les réponses courtes."
        #expect(EcranInvisible(l).textes.contains { $0.contains(texte) && $0.contains("Corriger") })
        l.commencerLaCorrection()
        #expect(!EcranInvisible(l).textes.contains { $0.contains(texte) })
    }

    @Test("Un écho affiché n’est jamais présenté comme la voix du propriétaire")
    func echoSansAuteur() {
        let essai = Essai {
            $0.reunion.noms = [:]
            $0.transcription?.repliques.removeAll { $0.numero != 4 && !$0.echo }
        }
        essai.contexte.aiguillage.onglet = .transcription
        let l = essai.lecture()
        l.avecEchos = true
        let textes = EcranInvisible(l).textes
        #expect(textes.contains("Répétition") && !textes.contains("Moi"))
        l.commencerLaCorrection()
        #expect(EcranInvisible(l).noms(.menuButton).filter { $0 == "Qui parle ici ?" }.count == 1)
    }

    @Test("Un clic sur l'heure d'un sujet ouvre son passage. Un sujet sans heure n'a rien dans la marge")
    func heureDUnSujet() throws {
        let essai = Essai { $0.comptesRendus[1]!.sujets.append(Sujet(titre: "Suite", texte: "Point après l'ouverture.")) }
        let lecture = essai.lecture()
        lecture.detaille = true
        let ecran = EcranInvisible(lecture)
        // Deux sujets, deux décisions et une question. Le troisième sujet n'en a pas.
        #expect(ecran.noms(.button).filter { $0.hasPrefix("Ouvrir le passage") }.count == 5)
        try ecran.cliquer("Ouvrir le passage à 38 secondes")
        #expect(essai.contexte.aiguillage.onglet == .transcription)
        #expect(essai.contexte.aiguillage.instant == 38)
    }

    @Test("Cmd Z remet la décision supprimée, sans défaire la frappe d'un champ resté actif")
    func annuler() throws {
        let lecture = Essai().lecture()
        lecture.commencerLaCorrection()
        var textes: [String]? { lecture.compteRendu?.decisions.map(\.texte) }
        let ecran = EcranInvisible(lecture)
        try ecran.taper("Accord : ", dans: textes![1])
        ecran.annuler()
        #expect(textes == Exemples.compteRendu.decisions.map(\.texte))

        try ecran.taper("Accord : ", dans: textes![1])
        try ecran.cliquer("Supprimer cette décision")
        #expect(textes?.count == 1)
        ecran.annuler()
        #expect(textes?.first == Exemples.compteRendu.decisions[0].texte)
        #expect(textes?.last?.hasPrefix("Accord : ") == true)
    }

    @Test("Disque plein : les boutons que ce refus laisserait sans effet ne sont plus montrés")
    func disquePlein() {
        let essai = Essai { $0.comptesRendus[2] = version2 }
        func boutons() -> Set<String> {
            [Onglet.resume, .transcription].reduce(into: []) { tous, onglet in
                essai.contexte.aiguillage.onglet = onglet
                tous.formUnion(EcranInvisible(essai.lecture()).noms(.button))
            }
        }
        let quiEcrivent: Set = ["Corriger", "Marquer comme relu", "Revenir à la version précédente"]
        #expect(boutons().isSuperset(of: quiEcrivent))
        essai.rangement.simulerDisquePlein(true)
        essai.catalogue.signaler(.disquePlein)
        #expect(boutons().isDisjoint(with: quiEcrivent))
        // Supprimer le son, lui, rend de la place : il reste possible.
        #expect(boutons().contains("Supprimer le son…"))
        Confirmation.son(essai.lecture()).action()
        #expect(essai.catalogue.presences[Essai.id]?.son == false)
    }

    @Test("Le retour de la transcription prévient sur les deux onglets, même pendant la correction",
        arguments: [Onglet.resume, .taches], [true, false])
    func avertissementApresCorrection(onglet: Onglet, enCorrection: Bool) {
        let essai = Essai(), l = essai.lecture()
        essai.contexte.aiguillage.onglet = onglet
        l.renommer("Un titre plus clair")
        #expect(!EcranInvisible(l).textes.contains(TextesConformite.compteRenduDepasse))
        l.ouvrir(8.1)
        l.commencerLaCorrection()
        l.corriger(replique: 2, "Non.")
        essai.catalogue.toutEnregistrer()
        l.revenir()
        if !enCorrection { l.terminerLaCorrection() }
        #expect(EcranInvisible(l).textes.filter { $0 == TextesConformite.compteRenduDepasse }.count == 1)
    }

    @Test("Vérifications en attente visibles avant de retirer le son")
    func avertirAvantRelecture() throws {
        let l = Essai().lecture(), ecran = EcranInvisible(l)
        #expect(l.rappelDesVerifications == "1 tâche à vérifier")
        #expect(Confirmation.relecture(l).phrase.contains("Il reste 1 tâche à vérifier."))
        try ecran.cliquer("1 tâche à vérifier")
        #expect(l.contexte.aiguillage.onglet == .taches)
        let verifie = Essai { $0.comptesRendus[1]!.taches[1].aVerifier = false }.lecture()
        #expect(verifie.rappelDesVerifications == nil && !Confirmation.relecture(verifie).phrase.contains("Il reste"))
        let plusieurs = Essai { $0.comptesRendus[1]!.taches[0].aVerifier = true }.lecture()
        #expect(plusieurs.rappelDesVerifications == "2 tâches à vérifier")
        plusieurs.verifier(try #require(plusieurs.verifications.first))
        #expect(plusieurs.cibleDeLecture == plusieurs.compteRendu?.taches.first?.id)
    }

    @Test("Les décisions, les questions et les tâches signalées sont comptées et accessibles avant validation")
    func verifierToutesLesRubriques() throws {
        let l = Essai {
            $0.comptesRendus[1]!.decisions[0].aVerifier = true
            $0.comptesRendus[1]!.decisions[1].aVerifier = true
            $0.comptesRendus[1]!.questions[0].aVerifier = true
            $0.comptesRendus[1]!.questions.append(Ligne(texte: " ", preuves: [], aVerifier: true))
        }.lecture()
        let c = try #require(l.compteRendu)
        let ecran = EcranInvisible(Fiche(l).racineDeFenetre(), taille: CGSize(width: 540, height: 600))
        #expect(Confirmation.relecture(l).phrase.contains("Il reste 2 décisions, 1 question et 1 tâche à vérifier."))
        #expect(l.verifications.map(\.id) == [c.decisions[0].id, c.questions[0].id, c.taches[1].id])
        for rubrique in l.verifications {
            #expect(ecran.noms(.button).contains(rubrique.libelle))
        }
        try ecran.cliquer("1 tâche")
        #expect(l.contexte.aiguillage.onglet == .taches)
    }

    @Test("La quatrième preuve reste accessible même si les trois premières ne le sont plus")
    func autresPassages() throws {
        let l = Essai().lecture(), ligne = UUID()
        let preuve = Preuves(instants: [-1000, -900, -800, 38, 38], lecture: l, ligne: ligne)
        let ecran = EcranInvisible(VStack { preuve })
        let ouvrir = "Ouvrir le passage à 38 secondes"
        #expect(!ecran.noms(.button).contains(ouvrir))
        try ecran.cliquer("Afficher 1 autre passage")
        try ecran.cliquer(ouvrir)
        #expect(l.contexte.aiguillage.onglet == .transcription && l.contexte.aiguillage.instant == 38)
        l.revenir()
        #expect(l.cibleDeLecture == ligne && l.contexte.aiguillage.onglet == .resume)
    }

    @Test("Chaque onglet reste accessible dans la largeur minimale")
    func ongletsSurPetiteFenetre() throws {
        let essai = Essai(), l = essai.lecture()
        let ecran = EcranInvisible(Fiche(l).racineDeFenetre(), taille: CGSize(width: 540, height: 600))
        for (nom, onglet) in [("Transcription", Onglet.transcription), ("Notes privées", .notes), ("Tâches (2)", .taches), ("Résumé", .resume)] {
            try ecran.cliquer(nom)
            #expect(essai.contexte.aiguillage.onglet == onglet)
        }
    }

    /// Les textes d'un onglet, avec des fichiers et une file choisis par le test.
    private func textes(_ onglet: Onglet, _ essai: Essai) -> [String] {
        essai.contexte.aiguillage.onglet = onglet
        return EcranInvisible(essai.lecture()).textes
    }

    @Test("Enregistrement court dont la carte attend une réponse : son son est là, la transcription se prépare")
    func sonSansFile() {
        let essai = Essai { ($0.transcription, $0.comptesRendus, $0.reunion.versionVoulue) = (nil, [:], 0) }
        #expect(essai.atelier.etats.isEmpty)
        #expect(textes(.transcription, essai).contains("La transcription se prépare"))
        #expect(textes(.resume, essai).contains("Cette réunion est gardée sans compte rendu."))
    }

    @Test("Aucune rédaction n'est promise quand elle n'aura pas lieu", arguments: [Onglet.resume, .taches], [true, false])
    func promesse(onglet: Onglet, installee: Bool) {
        let essai = Essai { ($0.transcription, $0.comptesRendus, $0.reunion.versionVoulue) = (nil, [:], installee ? 0 : 1) }
        essai.atelier.redactionPossible = installee
        essai.atelier.etats = [Essai.id: EtatPreparation(etape: .transcrire, activite: .enCours(part: 0.2, resteSecondes: nil))]
        #expect(!textes(onglet, essai).contains { $0.contains("sera rédigé") || $0.contains("arrivent avec") })
        // Attendue pour de bon, elle est annoncée.
        essai.catalogue.modifier(Essai.id) { $0.versionVoulue = 1 }
        essai.atelier.redactionPossible = true
        #expect(textes(onglet, essai).contains("Il sera rédigé une fois la transcription prête."))
    }

    @Test("Son parti avant d'être transcrit : les deux onglets disent quand, au lieu de « Pas encore »", arguments: [Onglet.resume, .transcription])
    func sonPerdu(onglet: Onglet) {
        let essai = Essai {
            ($0.transcription, $0.comptesRendus, $0.mots, $0.separation, $0.son) = (nil, [:], nil, nil, false)
            $0.reunion.sonSupprimeLe = Exemples.jour
        }
        let vus = textes(onglet, essai)
        #expect(vus.contains { ["Aucun compte rendu", "Il n'y a pas de transcription"].contains($0) })
        #expect(vus.contains { $0.hasPrefix("Le son a été supprimé le \(Horaire.moment(Exemples.jour)), avant d'être transcrit.") })
        #expect(!vus.contains { $0.hasPrefix("Pas encore") })
    }

    @Test("Le son parti, la fiche dit que des extraits de voix restent. Sans compte rendu, elle ne parle pas de relecture")
    func phraseDuSon() {
        let relue = Essai { ($0.son, $0.reunion.sonSupprimeLe) = (false, Exemples.jour) }
        #expect(textes(.transcription, relue).contains { $0.contains("Un court extrait par voix est gardé") })
        let seule = Essai { ($0.comptesRendus, $0.reunion.versionVoulue) = ([:], 0) }
        #expect(!textes(.transcription, seule).contains { $0.contains("relecture") })
        #expect(textes(.transcription, Essai()).contains { $0.contains("jusqu'à votre relecture") })
    }

    @Test("Tous les extraits partis avec les passages supprimés : la fiche n'en annonce plus aucun")
    func extraitsPartisAvecLesPassages() {
        let essai = Essai { ($0.son, $0.reunion.sonSupprimeLe) = (false, Exemples.jour) }
        let lecture = essai.lecture()
        lecture.supprimer(lecture.passage(a: 38)!)
        let vus = textes(.transcription, essai)
        #expect(vus.contains("Le son a été supprimé le \(Horaire.moment(Exemples.jour))."))
        #expect(!vus.contains { $0.contains("extrait") })
    }

    @Test("Aucune parole reconnue : la fiche dit seulement jusqu'à quand le son est gardé", arguments: [0, 1])
    func sonSansParole(versionVoulue: Int) {
        let essai = Essai {
            ($0.transcription, $0.comptesRendus, $0.reunion.versionVoulue) = (Transcription(repliques: []), [:], versionVoulue)
        }
        func phrases() -> [String] { textes(.transcription, essai).filter { $0.hasPrefix("Le son ") } }
        #expect(phrases() == ["Le son est gardé jusqu'au 17 novembre au plus tard."])
        // Une suppression qui échoue se dit dans le bandeau de la fenêtre.
        essai.catalogue.jeterLeSon(essai.id)
        #expect(phrases().isEmpty)
    }

    @Test("Un son du Mac vide ne s'annonce comme une panne que si la réunion était à distance")
    func sonDuMacVide() {
        func avis(_ visio: Bool?, vides: [Piste] = [.autres]) -> [String] {
            let essai = Essai(de: Exemples.contenuDeTable) {
                $0.reunion.visio = visio
                $0.controle = Controle(parole: 900, pistesVides: vides, voix: 3)
            }
            return textes(.transcription, essai)
        }
        #expect(avis(true).contains("Aucune voix des participants à distance n'a été reçue. Seules les voix du micro figurent ici."))
        #expect(avis(nil).contains("Seules les voix du micro figurent ici."))
        #expect(!avis(false).contains { $0.contains("figurent ici") || $0.contains("distance") })
        #expect(avis(false, vides: Piste.allCases).contains("Aucune voix n'a été reçue par le micro."))
    }

    @Test("Une seule voix trouvée : la transcription mène à « Il manque quelqu'un », jusqu'à la validation du nom")
    func uneSeuleVoix() throws {
        let micro = Exemples.separationDeTable.micro!
        let seule = Variante(tours: micro[0].tours.map { Tour(voix: 1, $0.debut, $0.fin) }, extraits: [:])
        func essai(_ micro: [Variante]) -> Essai {
            Essai(de: Exemples.contenuDeTable) {
                $0.separation = Separation(variantes: Exemples.separationDeTable.variantes, micro: micro)
                for rang in $0.transcription!.repliques.indices { $0.transcription!.repliques[rang].voix = 0 }
            }
        }
        let aChercher = essai([seule] + micro)
        #expect(textes(.transcription, aChercher).contains("Une seule voix trouvée."))
        try EcranInvisible(aChercher.lecture()).cliquer("Il manque quelqu'un ?")
        #expect(aChercher.contexte.aiguillage.demande == .nommerLesVoix(aChercher.id))
        aChercher.catalogue.modifier(aChercher.id) { $0.nomsReglesLe = .now }
        #expect(!textes(.transcription, aChercher).contains("Une seule voix trouvée."))
        // Aucun autre découpage : la phrase le dit quand même, sans bouton qui n'aurait rien à chercher.
        let sansSuite = essai([seule])
        #expect(textes(.transcription, sansSuite).contains("Une seule voix trouvée."))
        #expect(!EcranInvisible(sansSuite.lecture()).noms(.button).contains("Il manque quelqu'un ?"))
    }

    @Test("Autour d'une table, la fiche dit qu'un nom peut être faux, et le geste qui existe à ce moment")
    func nomPeutEtreFaux() {
        let essai = Essai(de: Exemples.contenuDeTable), lecture = essai.lecture()
        essai.contexte.aiguillage.onglet = .transcription
        func avis() -> [String] { EcranInvisible(lecture).textes.filter { $0.contains("sous le nom d'un voisin") } }
        #expect(avis() == ["Des paroles peuvent être sous le nom d'un voisin. Cliquez sur «\u{A0}Corriger\u{A0}», puis sur un nom pour le changer."])
        lecture.commencerLaCorrection()
        #expect(avis() == ["Des paroles peuvent être sous le nom d'un voisin. Cliquez sur un nom pour le changer."])
        lecture.terminerLaCorrection()
        // Le disque refuse d'écrire : « Corriger » n'est plus là.
        essai.catalogue.signaler(.disquePlein)
        #expect(avis() == ["Des paroles peuvent être sous le nom d'un voisin."])
        // Deux personnes au même micro d'une réunion à distance aussi. Pas une seule, ni deux voix au même nom.
        #expect(Essai(de: mixte).lecture().unNomPeutEtreFaux && !Essai().lecture().unNomPeutEtreFaux)
        #expect(!Essai(de: Exemples.contenuDeTable) { $0.reunion.noms = [1: "Karim", 2: "Karim", 3: "Karim"] }.lecture().unNomPeutEtreFaux)
    }

    @Test("Aucun état dessiné ne montre ni ne dit le mot « visio »")
    func jamaisLeMotVisio() throws {
        var vus = 0
        dessin = { nom, taille, vue in
            let ecran = EcranInvisible(vue(), taille: taille ?? CGSize(width: 680, height: 600))
            let ecrits = ecran.textes + [.button, .menuButton, .textField, .textArea, .radioButton, .radioGroup, .checkBox, .image]
                .flatMap { ecran.noms($0) }
            #expect(!ecrits.isEmpty, "\(nom)")
            #expect(!ecrits.contains { $0.localizedCaseInsensitiveContains("visio") }, "\(nom)")
            // Seule une réunion enregistrée autour d'une table n'a personne à distance.
            if nom.contains("-table") { #expect(!ecrits.contains { $0.contains("distance") }, "\(nom)") }
            vus += 1
        }
        try images()
        #expect(vus > 60)
    }

    @Test("Un menu n'est rencontré qu'une fois par VoiceOver")
    func menus() {
        let menus = EcranInvisible(Essai().lecture()).noms(.menuButton)
        #expect(menus.count == Set(menus).count && menus.contains("Modèle"))
    }

    @Test("VoiceOver a un nom pour chaque bouton, menu et champ", arguments: Onglet.allCases, [false, true])
    func noms(onglet: Onglet, enCorrection: Bool) throws {
        let essai = Essai { $0.reunion.controle = Exemples.controleADouter }
        essai.contexte.aiguillage.onglet = onglet
        let lecture = essai.lecture()
        if enCorrection { lecture.commencerLaCorrection() }
        let ecran = EcranInvisible(lecture)
        #expect(ecran.noms(.menuButton).contains("Supprimer"))
        for role in [NSAccessibility.Role.button, .menuButton, .textField, .textArea, .radioGroup] {
            #expect(!ecran.noms(role).contains(""), "\(role.rawValue)")
        }
    }
}

extension EcranInvisible {
    fileprivate init(_ lecture: Lecture) { self.init(Fiche(lecture).racineDeFenetre()) }
}
