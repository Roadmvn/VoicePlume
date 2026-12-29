import Doublures
import EcranInvisible
import Foundation
import Noyau
import Testing

@testable import EcransFiche

@MainActor @Suite("Compte rendu et transcription")
struct LectureTests {
    @Test("Une phrase attribuée à une autre personne reste après fermeture, sans audio ni mots bruts")
    func selectionSansSon() throws {
        let essai = Essai {
            ($0.son, $0.separation, $0.mots, $0.reunion.nomsReglesLe) = (false, nil, nil, Exemples.jour)
        }
        let l = essai.lecture()
        let t = try #require(l.transcription), r = t.repliques[3], numero = l.voixNouvelle
        let plage = try #require(r.texte.range(of: "presque prêt."))
        let annulation = annulable { l.attribuer(r, selection: plage, a: numero, annulation: $0) }
        let apres = try #require(l.transcription)
        #expect(apres.visibles.count == t.visibles.count + 2 && apres.voix.contains(numero))
        #expect(apres.visibles.map(\.texte).joined() == t.visibles.map(\.texte).joined())
        #expect(apres.repliques.map(\.debut) == apres.repliques.map(\.debut).sorted())
        #expect(apres.repliques.filter(\.echo) == t.repliques.filter(\.echo))
        #expect(essai.lecture().transcription == apres && l.depassee)
        annulation.undo()
        #expect(l.transcription == t)
        annulation.redo()
        #expect(l.transcription == apres)
        let noms = essai.nommage()
        noms.noms[numero] = "Lou"
        #expect(noms.enregistrer() && essai.lecture().participants.contains("Lou"))
    }

    @Test("La commande et son annulation ignorent une phrase modifiée ou supprimée", arguments: [false, true])
    func selectionPerimee(supprimer: Bool) throws {
        let l = Essai().lecture(), initiale = try #require(l.transcription)
        let r = initiale.repliques[3], selection = try #require(r.texte.range(of: "presque prêt."))
        let annulation = annulable { l.attribuer(r, selection: selection, a: 2, annulation: $0) }
        let fragment = try #require(l.transcription?.visibles.first { $0.voix == 2 && $0.texte.contains("presque prêt") })
        if supprimer { l.supprimer(fragment) } else { l.corriger(replique: fragment.numero, "modifié") }
        let depart = l.transcription
        annulation.undo()
        #expect(l.transcription == depart && depart != initiale)
        l.attribuer(r, selection: selection, a: 3, annulation: nil)
        #expect(l.transcription == depart)
    }

    @Test("Un ancien Cmd Z ne vise pas le nouveau passage qui a repris un numéro supprimé", arguments: [1, 3])
    func numeroReutilise(auteur: Int) throws {
        let premier = Replique(numero: 1, piste: .moi, voix: 1, debut: 0, fin: 5, texte: "Avant Oui Après")
        let second = Replique(numero: 2, piste: .moi, voix: 2, debut: 5, fin: 8, texte: "Fin.")
        let essai = Essai { $0.transcription = Transcription(repliques: [premier, second]) }
        let l = essai.lecture()
        // Avec 3, le fragment aura même le numéro et l'auteur que vise l'ancienne annulation.
        let gestionnaire = annulable { l.attribuer(second, a: auteur, partout: false, annulation: $0) }
        let aRetirer = try #require(l.transcription?.visibles.last)
        l.supprimer(aRetirer)
        let selection = try #require(premier.texte.range(of: "Oui"))
        gestionnaire.beginUndoGrouping()
        l.attribuer(premier, selection: selection, a: 3, annulation: gestionnaire)
        gestionnaire.endUndoGrouping()
        let fin = try #require(l.transcription?.visibles.last)
        #expect(fin.numero == 3)
        l.supprimer(fin)
        let attendue = try #require(l.transcription)
        #expect(attendue.visibles.map(\.voix) == [1, 3])
        gestionnaire.undo()
        gestionnaire.undo()
        #expect(l.transcription == attendue)
    }

    @Test("La même personne peut recevoir toute la sélection et conserver les autres passages")
    func selectionEntiere() throws {
        let l = Essai().lecture(), t = try #require(l.transcription)
        let r = t.repliques[1]
        l.attribuer(r, selection: r.texte.startIndex..<r.texte.endIndex, a: 3, annulation: nil)
        var attendu = t
        attendu.repliques[1].voix = 3
        #expect(l.transcription == attendu)
    }

    // MARK: Heures

    @Test("Une heure ouvre le passage qui prouve la ligne, puis ramène d'où l'on vient")
    func heure() {
        let essai = Essai()
        let lecture = essai.lecture()
        essai.contexte.aiguillage.onglet = .taches
        lecture.ouvrir(211)
        lecture.ongletChange()
        #expect(essai.contexte.aiguillage.onglet == .transcription)
        #expect(lecture.passage(a: essai.contexte.aiguillage.instant!)?.texte.contains("12 500 euros") == true)
        #expect(lecture.retour == .taches)

        lecture.revenir()
        lecture.ongletChange()
        #expect(essai.contexte.aiguillage.onglet == .taches)
        #expect(essai.contexte.aiguillage.instant == nil)
    }

    @Test("Une heure n'ouvre jamais une répétition masquée")
    func heureEtEcho() {
        // 38,1 s est le début exact de la répétition du micro.
        #expect(Essai().lecture().passage(a: 38.1)?.numero == 4)
    }

    @Test("Sans transcription, ou passage supprimé, l'heure n'ouvre plus rien")
    func heureSansPassage() {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.supprimer(lecture.passage(a: 211)!)
        #expect(lecture.passage(a: 211) == nil)
        #expect(lecture.passage(a: 378) != nil)

        lecture.supprimerLaTranscription()
        lecture.charger()
        #expect(lecture.passage(a: 378) == nil)
        #expect(lecture.compteRendu?.decisions.count == 2)
    }

    @Test("Les flèches passent d'une parole visible à la suivante et s'arrêtent aux bords")
    func fleches() {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.ouvrir(38)
        lecture.deplacer(1)
        #expect(essai.contexte.aiguillage.instant == 50)
        lecture.deplacer(-1)
        #expect(essai.contexte.aiguillage.instant == 38)
        lecture.ouvrir(378)
        lecture.deplacer(1)
        #expect(essai.contexte.aiguillage.instant == 378)
    }

    // MARK: Corrections

    @Test("Une correction survit à un changement d'onglet, à une relecture et à une nouvelle ouverture")
    func correctionGardee() {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.commencerLaCorrection()
        lecture.champ(\.resume).wrappedValue = "Karim renouvelle le certificat."
        lecture.corriger(replique: 2, "Oui, parfait.")
        for onglet in Onglet.allCases {
            essai.contexte.aiguillage.onglet = onglet
            lecture.ongletChange()
        }
        lecture.charger()
        #expect(lecture.champ(\.resume).wrappedValue == "Karim renouvelle le certificat.")

        let rouverte = essai.lecture()
        #expect(rouverte.champ(\.resume).wrappedValue == "Karim renouvelle le certificat.")
        #expect(rouverte.transcription?.repliques[1].texte == "Oui, parfait.")
    }

    @Test("Un nom tapé dans une correction est enregistré comme une marque")
    func nomTape() {
        let lecture = Essai().lecture()
        lecture.champ(\.resume).wrappedValue = "Karine et Karim avancent."
        #expect(lecture.compteRendu?.resume == "⟦3⟧ et ⟦1⟧ avancent.")
    }

    @Test("Disque plein : la correction reste à l'écran, même en revenant sur la fiche, et s'écrit dès que la place revient")
    func disquePlein() throws {
        let essai = Essai()
        let lecture = essai.lecture()
        essai.rangement.simulerDisquePlein(true)
        lecture.champ(\.resume).wrappedValue = "Corrigé."
        lecture.corriger(replique: 2, "Oui, parfait.")
        essai.catalogue.toutEnregistrer()
        #expect(lecture.ecritureRefusee)
        lecture.charger()
        for fiche in [lecture, essai.lecture()] {
            #expect(fiche.compteRendu?.resume == "Corrigé.")
            #expect(fiche.transcription?.repliques[1].texte == "Oui, parfait.")
        }
        #expect(try essai.rangement.compteRendu(Essai.id, version: 1) == Exemples.compteRendu)

        essai.rangement.simulerDisquePlein(false)
        essai.catalogue.reessayer()
        #expect(!lecture.ecritureRefusee)
        #expect(try essai.rangement.compteRendu(Essai.id, version: 1)?.resume == "Corrigé.")
        #expect(try essai.rangement.transcription(Essai.id)?.repliques[1].texte == "Oui, parfait.")
    }

    @Test("Des fichiers illisibles un instant ne vident pas l'écran")
    func fichiersIllisibles() {
        let essai = Essai()
        let lecture = essai.lecture()
        essai.rangement.abimer(Essai.id)
        lecture.charger()
        #expect(lecture.transcription == Exemples.transcription)
        #expect(lecture.compteRendu == Exemples.compteRendu)
    }

    @Test("Une ligne ajoutée et laissée vide n'arrive ni dans le fichier ni dans le compte rendu")
    func ligneVide() throws {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.commencerLaCorrection()
        lecture.ajouter(Ligne(texte: "", preuves: [], manuelle: true), \.decisions, annulation: nil)
        #expect(lecture.compteRendu?.decisions.count == 3)
        essai.catalogue.toutEnregistrer()
        #expect(try essai.rangement.compteRendu(Essai.id, version: 1)?.decisions.count == 2)
        lecture.terminerLaCorrection()
        #expect(lecture.compteRendu?.decisions.count == 2)
    }

    @Test("Une tâche supprimée revient à sa place avec Cmd Z")
    func annulerUneSuppression() {
        let lecture = Essai().lecture()
        let taches = lecture.compteRendu!.taches
        let annulation = annulable { lecture.retirer(taches[0].id, \.taches, annulation: $0) }
        #expect(lecture.compteRendu?.taches.map(\.id) == [taches[1].id])
        annulation.undo()
        #expect(lecture.compteRendu?.taches == taches)
        annulation.redo()
        #expect(lecture.compteRendu?.taches.count == 1)
    }

    @Test("« C'est vérifié » et un responsable choisi s'annulent avec Cmd Z, sans toucher au texte corrigé depuis")
    func annulerUnChoix() {
        let lecture = Essai().lecture()
        let id = lecture.compteRendu!.taches[1].id
        var tache: Tache { lecture.compteRendu!.taches[1] }
        let annulation = annulable {
            lecture.choisir(false, \.aVerifier, id, \.taches, annulation: $0)
            lecture.choisir(.voix(2), \.responsable, id, \.taches, annulation: $0)
        }
        #expect(!tache.aVerifier && tache.responsable == .voix(2))
        lecture.champ(\.taches, id, \.action).wrappedValue = "Relire les mentions légales"
        annulation.undo()
        #expect(tache.aVerifier && tache.responsable == .nonPrecise)
        #expect(tache.action == "Relire les mentions légales")
        annulation.redo()
        #expect(!tache.aVerifier && tache.responsable == .voix(2))
    }

    @Test("Cmd Z ne remet pas une ligne dans une autre version")
    func annulerAutreVersion() {
        let essai = Essai {
            var seconde = version2
            seconde.taches = Exemples.compteRendu.taches
            $0.comptesRendus[2] = seconde
        }
        let lecture = essai.lecture()
        let annulation = annulable { lecture.retirer(lecture.compteRendu!.taches[0].id, \.taches, annulation: $0) }
        lecture.montrer(version: 1)
        lecture.charger()
        annulation.undo()
        #expect(lecture.compteRendu == Exemples.compteRendu)
    }

    @Test("Cmd Z après la fermeture de la fiche ne change rien et ne plante pas")
    func annulerApresFermeture() {
        let essai = Essai()
        func corriger(fermer: Bool) -> UndoManager {
            let lecture = essai.lecture()
            let annulation = annulable { lecture.retirer(lecture.compteRendu!.taches[0].id, \.taches, annulation: $0) }
            if fermer { lecture.fermer(annulation) }
            return annulation
        }
        corriger(fermer: false).undo()
        #expect(essai.lecture().compteRendu?.taches.count == 1)
        #expect(!corriger(fermer: true).canUndo)
    }

    /// Karim porte deux numéros de voix : retapé tel quel, son nom pourrait passer de l'un à l'autre.
    private var karimDeuxFois: Essai {
        Essai {
            $0.reunion.noms[3] = "Karim"
            $0.comptesRendus[1]!.resume = "⟦3⟧ teste le site."
            $0.comptesRendus[1]!.taches[0].echeance = "quand ⟦3⟧ aura fini"
        }
    }

    @Test("Un champ du compte rendu refermé sans rien changer n'annule pas la suppression que le disque a refusée")
    func champDuCompteRenduInchange() throws {
        let essai = karimDeuxFois, lecture = essai.lecture(), avant = try #require(lecture.compteRendu)
        essai.rangement.refuserDeSupprimer(.tout)
        lecture.supprimerLaVersion()
        lecture.charger()
        let (tache, sujet, ligne) = (avant.taches[0].id, avant.sujets[0].id, avant.decisions[0].id)
        for champ in [
            lecture.champ(\.resume), lecture.champ(\.sujets, sujet, \.texte), lecture.champ(\.decisions, ligne, \.texte),
            lecture.champ(\.taches, tache, \.action), lecture.echeance(tache), lecture.autreNom(tache),
        ] { champ.wrappedValue = champ.wrappedValue }
        #expect(lecture.compteRendu == avant)
        essai.rangement.refuserDeSupprimer(nil)
        essai.catalogue.reessayer()
        #expect(try essai.rangement.compteRendu(Essai.id, version: 1) == nil && essai.catalogue.problemes.isEmpty)
    }

    @Test("Un champ de la transcription refermé sans rien changer n'annule pas la suppression que le disque a refusée")
    func champDeLaTranscriptionInchange() throws {
        let essai = Essai(), lecture = essai.lecture(), avant = try #require(lecture.transcription)
        essai.rangement.refuserDeSupprimer(.tout)
        lecture.supprimerLaTranscription()
        lecture.charger()
        lecture.corriger(replique: 2, avant.repliques[1].texte)
        #expect(lecture.transcription == avant)
        essai.rangement.refuserDeSupprimer(nil)
        essai.catalogue.reessayer()
        #expect(try essai.rangement.transcription(Essai.id) == nil && essai.catalogue.problemes.isEmpty)
    }

    @Test("Une ligne vidée pour être retapée reste à l'écran, même si les fichiers sont relus entre-temps")
    func ligneVidee() {
        let lecture = Essai().lecture()
        lecture.commencerLaCorrection()
        let ligne = lecture.compteRendu!.decisions[0]
        lecture.champ(\.decisions, ligne.id, \.texte).wrappedValue = ""
        lecture.supprimerLeSon()
        lecture.charger()
        lecture.champ(\.decisions, ligne.id, \.texte).wrappedValue = "Budget validé."
        #expect(lecture.compteRendu?.decisions[0].preuves == ligne.preuves)
        #expect(lecture.compteRendu?.decisions[0].texte == "Budget validé.")
    }

    @Test("Tout refus d'écrire se reconnaît, et aucun geste qui doit s'écrire n'est alors proposé")
    func ecritureRefusee() {
        let essai = Essai()
        let lecture = essai.lecture()
        #expect(!lecture.ecritureRefusee && lecture.peutRediger)
        for probleme in [Probleme.disquePlein, .ecritureImpossible, .dossierIntrouvable] {
            essai.catalogue.signaler(probleme)
            #expect(lecture.ecritureRefusee && !lecture.peutRediger)
            essai.catalogue.lever(probleme)
        }
        // Des modèles absents ou une suppression refusée n'empêchent pas de corriger.
        essai.catalogue.signaler(.modelesManquants)
        essai.catalogue.signaler(.suppressionImpossible)
        #expect(!lecture.ecritureRefusee)
    }

    @Test("« Réessayer » lève aussi un refus qui ne laisse rien en attente")
    func reessayerSansRienEnAttente() {
        let essai = Essai()
        let lecture = essai.lecture()
        essai.rangement.simulerDisquePlein(true)
        lecture.renommer("Autre titre")
        #expect(lecture.ecritureRefusee)
        essai.rangement.simulerDisquePlein(false)
        lecture.catalogue.reessayer()
        #expect(!lecture.ecritureRefusee)
    }

    @Test("Un responsable effacé redevient « non précisé », jamais un nom vide")
    func responsable() {
        let lecture = Essai().lecture()
        let tache = lecture.compteRendu!.taches[0].id
        lecture.autreNom(tache).wrappedValue = "Paul"
        lecture.echeance(tache).wrappedValue = "lundi"
        #expect(lecture.quiEtQuand(lecture.compteRendu!.taches[0]) == "Paul, lundi")
        lecture.autreNom(tache).wrappedValue = " Paul "
        lecture.terminerLaCorrection()
        #expect(lecture.quiEtQuand(lecture.compteRendu!.taches[0]) == "Paul, lundi")
        lecture.autreNom(tache).wrappedValue = " "
        lecture.echeance(tache).wrappedValue = ""
        #expect(lecture.quiEtQuand(lecture.compteRendu!.taches[0]) == "Responsable non précisé, date non précisée")
    }

    @Test("Un titre effacé redevient le titre par défaut")
    func titre() {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.renommer("  Espace client  ")
        #expect(essai.reunion.titre == "Espace client")
        #expect(lecture.renommer("   ") == Horaire.titreParDefaut(essai.reunion.debut))
        #expect(essai.reunion.titre == Horaire.titreParDefaut(essai.reunion.debut))

        // Refusé par le disque : le champ garde ce qui est tapé, au lieu de revenir à l'ancien titre.
        essai.rangement.simulerDisquePlein(true)
        #expect(lecture.renommer("Espace client") == "Espace client")
        #expect(essai.reunion.titre != "Espace client")

        // Le champ se referme après la suppression : pas de réunion fantôme dans la liste.
        essai.catalogue.supprimer(Essai.id)
        lecture.renommer("Trop tard")
        #expect(essai.catalogue.illisibles.isEmpty)
    }

    // MARK: Transcription

    @Test("Changer la personne partout, puis annuler")
    func changerLaPersonne() {
        let lecture = Essai().lecture()
        let avant = lecture.transcription!
        let annulation = annulable { lecture.attribuer(avant.repliques[1], a: 2, partout: true, annulation: $0) }
        #expect(lecture.transcription?.repliques.filter { $0.voix == 1 }.isEmpty == true)
        #expect(lecture.transcription?.repliques.filter { $0.voix == 2 }.map(\.numero) == [2, 4, 7, 9])
        annulation.undo()
        #expect(lecture.transcription == avant)
        lecture.attribuer(avant.repliques[1], a: 2, partout: false, annulation: nil)
        #expect(lecture.transcription?.repliques.filter { $0.voix == 2 }.map(\.numero) == [2, 9])
    }

    @Test("Annuler un changement de personne garde le texte corrigé entre-temps")
    func annulerGardeLeTexte() {
        let lecture = Essai().lecture()
        let annulation = annulable { lecture.attribuer(lecture.transcription!.repliques[1], a: 2, partout: true, annulation: $0) }
        lecture.corriger(replique: 7, "Je m'en occupe.")
        annulation.undo()
        #expect(lecture.transcription?.repliques[6].voix == 1)
        #expect(lecture.transcription?.repliques[6].texte == "Je m'en occupe.")
    }

    @Test("Cmd Z ne touche pas à un nouveau découpage des voix")
    func annulerAutreDecoupage() {
        let essai = Essai()
        let lecture = essai.lecture()
        let annulation = annulable { lecture.attribuer(lecture.transcription!.repliques[1], a: 2, partout: false, annulation: $0) }
        essai.catalogue.corriger(Transcription(variante: 1, repliques: lecture.transcription!.repliques), pour: Essai.id)
        lecture.charger()
        annulation.undo()
        #expect(lecture.transcription?.repliques[1].voix == 2)
    }

    @Test("Cmd Z ne touche pas non plus à un nouveau découpage des voix du micro")
    func annulerAutreDecoupageDuMicro() {
        let essai = Essai(de: Exemples.contenuDeTable), lecture = essai.lecture()
        let annulation = annulable { lecture.attribuer(lecture.transcription!.repliques[1], a: 1, partout: false, annulation: $0) }
        essai.catalogue.corriger(Transcription(varianteMicro: 1, repliques: lecture.transcription!.repliques), pour: essai.id)
        lecture.charger()
        annulation.undo()
        #expect(lecture.transcription?.repliques[1].voix == 1)
    }

    @Test("Une personne ajoutée à la main ne prend jamais le numéro d'une voix du micro")
    func voixNouvelleAutourDUneTable() { #expect(Essai(de: Exemples.contenuDeTable).lecture().voixNouvelle == 5) }

    @Test("Un mot rétabli se remplace à nouveau avec Cmd Z, sauf si la phrase a été corrigée depuis")
    func annulerUnRetablissement() {
        let lecture = Essai().lecture()
        let avant = lecture.transcription!.repliques[2]
        let annulation = annulable { lecture.retablir(avant.remplacements[0], dans: avant, annulation: $0) }
        #expect(lecture.transcription?.repliques[2].texte.contains("tilver ne") == true)
        annulation.undo()
        #expect(lecture.transcription?.repliques[2] == avant)
        annulation.redo()
        lecture.corriger(replique: 3, "Autre phrase.")
        annulation.undo()
        #expect(lecture.transcription?.repliques[2].texte == "Autre phrase.")
    }

    @Test("Une personne que le découpage n'a pas distinguée reçoit un numéro libre, à nommer ensuite")
    func quelquunDAutre() {
        let essai = Essai {
            $0.separation = Separation(variantes: [Variante(tours: [1, 2, 3, 4].map { Tour(voix: $0, 0, 1) }, extraits: [:])])
        }
        let lecture = essai.lecture()
        #expect(lecture.voixNouvelle == 5)
        lecture.attribuer(lecture.transcription!.repliques[1], a: lecture.voixNouvelle, partout: false, annulation: nil)
        #expect(lecture.personnes == [0, 1, 2, 3, 5])
        #expect(lecture.voixSansNom == 1)
        #expect(essai.nommage().voix.map(\.id) == [1, 2, 3, 5])
    }

    @Test("Un passage supprimé emporte la répétition masquée qui porte les mêmes mots")
    func supprimerUnPassage() {
        let lecture = Essai().lecture()
        lecture.supprimer(lecture.passage(a: 38)!)
        #expect(lecture.transcription?.repliques.contains { $0.texte.contains("presque prêt") } == false)
        #expect(lecture.transcription?.repliques.count == 8)
    }

    /// À distance puis sa répétition par le micro, avec le retard d'une enceinte sans fil.
    private func avecRepetitions(_ passages: [(debut: Double, fin: Double, retard: Double)]) -> Essai {
        Essai {
            let dits = passages.map { ($0.debut, $0.fin, Piste.autres, false) } + passages.map { ($0.debut + $0.retard, $0.fin + $0.retard, .moi, true) }
            let repliques = dits.sorted { $0.0 < $1.0 }.enumerated().map { rang, d in
                Replique(numero: rang + 1, piste: d.2, voix: d.3 ? 0 : 1, debut: d.0, fin: d.1, texte: "D'accord.", echo: d.3)
            }
            func mots(_ piste: Piste) -> PisteTranscrite {
                PisteTranscrite(mots: repliques.filter { $0.piste == piste }.map { Mot($0.texte, $0.debut, $0.fin) }, paroles: [])
            }
            $0.transcription = Transcription(repliques: repliques)
            $0.mots = MotsTranscrits(moi: mots(.moi), autres: mots(.autres))
        }
    }

    @Test("Une répétition en retard part avec le passage qu'elle redit, et celle d'un autre passage reste", arguments: [0.06, Seuils.retardEcho.upperBound / 2, Seuils.retardEcho.upperBound])
    func supprimerUneRepetitionEnRetard(retard: Double) throws {
        let essai = avecRepetitions([(10, 10.3, retard), (30, 30.3, retard)]), lecture = essai.lecture()
        lecture.supprimer(try #require(lecture.passage(a: 10)))
        #expect(lecture.transcription?.repliques.map(\.debut) == [30, 30 + retard])
        #expect(try essai.rangement.mots(Essai.id)?.moi.mots.map(\.debut) == [30 + retard])
    }

    @Test("Plus tard que le plus long retard cherché, une répétition ne redit pas ce passage : elle reste")
    func garderUneRepetitionTropTardive() throws {
        let lecture = avecRepetitions([(10, 10.3, Seuils.retardEcho.upperBound + 0.4), (30, 30.3, 0.1)]).lecture()
        lecture.supprimer(try #require(lecture.passage(a: 10)))
        #expect(lecture.echos == 2)
    }

    @Test("Un passage du micro n'emporte pas la répétition qui le suit : elle redit quelqu'un d'autre")
    func supprimerUnPassageDuMicro() throws {
        let lecture = Essai().lecture()
        // De 38,1 à 48,8 s, le micro répète Karim. Le propriétaire a parlé jusqu'à 27,3 s, puis juste avant.
        var t = try #require(lecture.transcription)
        t.repliques.insert(Replique(numero: 20, piste: .moi, voix: 0, debut: 35, fin: 38, texte: "Karim ?"), at: 3)
        lecture.corriger { (avant: inout Transcription) in avant = t }
        lecture.supprimer(try #require(lecture.passage(a: 35)))
        #expect(lecture.echos == 1)
    }

    @Test("Tous les passages visibles supprimés un à un : il ne reste rien, pas même une répétition restée seule")
    func toutSupprimer() throws {
        // La dernière répétition ne redit aucun passage écrit.
        let essai = avecRepetitions([(10, 12, 0.3), (14, 14.5, Seuils.retardEcho.upperBound), (60, 61, 0.1)]), lecture = essai.lecture()
        lecture.corriger { (t: inout Transcription) in t.repliques.removeAll { $0.piste == .autres && $0.debut == 60 } }
        while let r = lecture.transcription?.visibles.first { lecture.supprimer(r) }
        essai.catalogue.toutEnregistrer()
        #expect(try essai.rangement.transcription(Essai.id)?.repliques == [])
        let mots = try #require(try essai.rangement.mots(Essai.id))
        #expect(mots.moi.mots.isEmpty && mots.autres.mots.isEmpty)
    }

    @Test("Un passage supprimé quitte aussi les mots bruts, et la question dit ce qui reste dans le son")
    func motsDUnPassage() throws {
        let essai = Essai(), lecture = essai.lecture()
        let passage = try #require(lecture.transcription?.repliques.first { $0.numero == 4 })
        func restes() throws -> Int { try #require(try essai.rangement.mots(Essai.id)).autres.mots.count }
        #expect(try restes() > 0)
        let question = Confirmation.passage(passage, lecture)
        #expect(question.phrase.contains("Ces paroles restent dans le son, au plus tard jusqu'au 17 novembre."))
        question.action()
        #expect(try restes() == 0 && essai.catalogue.presences[Essai.id]?.son == true)

        // Sans attendre la date limite : le son part avec le passage.
        let autre = Essai(), tout = autre.lecture()
        try #require(Confirmation.passage(passage, tout).autre).action()
        #expect(autre.reunion.sonInutileLe != nil && !(tout.transcription?.repliques.contains { $0.numero == 4 } ?? true))

        let sansSon = Confirmation.passage(passage, Essai { $0.son = false }.lecture())
        #expect(sansSon.autre == nil && !sansSon.phrase.contains("son,"))
    }

    @Test("Une correction impose une nouvelle vérification et une copie immédiate reste un brouillon")
    func relectureApresCorrection() throws {
        let essai = Essai { $0.comptesRendus[1]?.reluLe = Exemples.jour }
        let l = essai.lecture()
        let revision = try #require(l.compteRendu?.revision)
        l.corriger(replique: 2, "Le jeudi.")
        #expect(l.depassee)
        let doc = l.document()
        #expect(doc.compteRendu?.aRevoir(pour: doc.reunion.revision) == true)
        l.marquerRelu()
        #expect(essai.reunion.sonInutileLe == nil)
        essai.catalogue.toutEnregistrer()
        #expect(l.depassee && essai.reunion.reluLe == nil)
        Confirmation.relecture(l).action()
        let rouvert = essai.lecture()
        #expect(!rouvert.depassee && essai.reunion.reluLe != nil)
        #expect(rouvert.compteRendu?.revision == revision)
        #expect(rouvert.compteRendu?.revisionRelue == essai.reunion.revision)
        rouvert.corriger(replique: 2, "Le vendredi.")
        essai.catalogue.toutEnregistrer()
        #expect(essai.lecture().depassee && essai.reunion.reluLe == nil)
    }

    @Test("Corriger la transcription marque le compte rendu comme dépassé")
    func depassee() {
        let essai = Essai()
        let lecture = essai.lecture()
        #expect(!lecture.depassee)
        lecture.corriger(replique: 2, "Non.")
        essai.catalogue.toutEnregistrer()
        #expect(lecture.depassee)
    }

    @Test("Incidents et paroles sans texte prennent leur place entre deux paroles")
    func ordre() {
        let essai = Essai {
            $0.reunion.incidents = [Incident(.veille, debut: Exemples.jour, fin: Exemples.jour + 480, position: 60)]
            $0.reunion.controle = Controle(
                parole: 320,
                aRelire: [
                    .init(.autres, Intervalle(70, 80), .sansTexte), .init(.autres, Intervalle(108, 118), .sansTexte),
                    .init(.autres, Intervalle(38, 49), .peuSur),
                ])
        }
        let lecture = essai.lecture()
        #expect(lecture.elements.map(\.position) == [0.4, 8.1, 15.1, 38, 50, 60, 70, 110, 211, 302, 378])
        // La seconde parole sans texte touche une parole écrite : elle y est signalée, pas répétée.
        #expect(lecture.signalements(lecture.passage(a: 110)!).count == 1)
        #expect(lecture.signalements(lecture.passage(a: 38)!) == ["Passage peu sûr : des mots peuvent être faux."])
        #expect(lecture.signalements(lecture.passage(a: 211)!).isEmpty)
    }

    @Test("Un incident dit quand il finit, « vers » dans la même minute, « à partir de » s'il dure encore")
    func phrasesDIncident() {
        // 14:05:00
        let debut = Exemples.jour
        func phrases(_ genre: Incident.Genre) -> [String] {
            [480, 20, nil].map { duree in Incident(genre, debut: debut, fin: duree.map { debut + $0 }, position: 0).phrase }
        }
        #expect(phrases(.pisteMuette(.autres)) == [
            "Aucun son reçu des participants à distance de 14:05 à 14:13.", "Aucun son reçu des participants à distance vers 14:05.",
            "Aucun son reçu des participants à distance à partir de 14:05.",
        ])
        #expect(phrases(.pisteMuette(.moi)) == [
            "Aucun son reçu du micro de 14:05 à 14:13.", "Aucun son reçu du micro vers 14:05.",
            "Aucun son reçu du micro à partir de 14:05.",
        ])
        #expect(phrases(.microAbsent) == ["de 14:05 à 14:13", "vers 14:05", "à partir de 14:05"].map {
            "Plus aucun micro \($0) : les voix autour du Mac n'ont pas été enregistrées."
        })
        // La même phrase pour la première réunion à distance et pour une de plus.
        #expect(phrases(.autreVisio).last == "Une réunion à distance a commencé. Tout le monde a été prévenu à 14:05.")
    }

    @Test("Un court silence du son du Mac noté par une ancienne version ne s'affiche plus, une vraie panne reste")
    func silencesDUneAncienneReunion() {
        func incidents(_ duree: Double?, _ genre: Incident.Genre = .pisteMuette(.autres), visio: Bool? = nil, aDistance: Bool = true) -> Int {
            let essai = Essai {
                $0.reunion.visio = visio
                $0.reunion.incidents = [Incident(genre, debut: Exemples.jour, fin: duree.map { Exemples.jour + $0 }, position: 1)]
                if !aDistance { $0.transcription!.repliques.removeAll { $0.piste == .autres } }
            }
            return essai.lecture().elements.count { if case .incident = $0 { true } else { false } }
        }
        #expect(incidents(12) == 0 && incidents(59) == 0)
        #expect(incidents(60) == 1 && incidents(nil) == 1)
        // Personne à distance : le silence du son du Mac n'est pas une panne, même long.
        #expect(incidents(600, aDistance: false) == 0 && incidents(600, visio: false, aDistance: false) == 0)
        #expect(incidents(600, visio: true, aDistance: false) == 1)
        // Appel trop court pour une réunion à distance : une voix y a pourtant été entendue, sa coupure se dit.
        #expect(incidents(60, visio: false) == 1)
        // Une panne du micro se dit toujours.
        #expect(incidents(12, .pisteMuette(.moi)) == 1)
    }

    @Test("Une parole corrigée à la main n'est plus signalée, même en revenant sur la fiche. Les autres le restent")
    func corrigeeNEstPlusSignalee() {
        let essai = Essai { $0.reunion.controle = Exemples.controleADouter }
        let lecture = essai.lecture()
        func signalee(_ instant: Double, _ l: Lecture) -> Bool { !l.signalements(l.passage(a: instant)!).isEmpty }
        #expect(signalee(38, lecture) && signalee(302, lecture))
        lecture.corriger(replique: 4, "Le site est prêt.")
        for fiche in [lecture, essai.lecture()] { #expect(!signalee(38, fiche) && signalee(302, fiche)) }
    }

    // MARK: Paroles peu sûres

    /// Une prise de parole de 4 s toutes les 5 s, dans un seul passage à relire.
    private func essaiPeuSur(_ confiances: [Float]) -> Essai {
        Essai(de: Exemples.contenuDeTable) {
            $0.transcription = Transcription(repliques: confiances.enumerated().map { rang, c in
                Replique(
                    numero: rang + 1, piste: .moi, voix: rang % 2 + 1, debut: Double(rang) * 5, fin: Double(rang) * 5 + 4,
                    texte: "Parole \(rang + 1).", confiance: c)
            })
            $0.controle = Controle(
                parole: 900, aRelire: [.init(.moi, Intervalle(0, Double(confiances.count) * 5), .peuSur)], pistesVides: [.autres], voix: 2)
        }
    }

    private static let peuSur = "Passage peu sûr : des mots peuvent être faux."
    private static let toutPeuSur = "Le son était difficile à comprendre : beaucoup de mots peuvent être faux."

    private func marques(_ l: Lecture) -> [Int] {
        (l.transcription?.visibles ?? []).filter { l.signalements($0) == [Self.peuSur] }.map(\.numero)
    }

    @Test("Un passage peu sûr ne marque que ses paroles les moins sûres, une sur trois au plus, et la correction n'en marque pas d'autres")
    func marquesPeuSures() {
        // Quatre paroles sous le seuil sur neuf : les trois moins sûres.
        let lecture = essaiPeuSur([0.99, 0.85, 0.99, 0.6, 0.97, 0.7, 0.95, 0.8, 0.99]).lecture()
        #expect(marques(lecture) == [4, 6, 8] && !lecture.sonDifficile)
        lecture.corriger(replique: 4, "Ce qui a été dit.")
        #expect(marques(lecture) == [6, 8])
        // Un passage à relire sans aucune parole sous le seuil ne marque rien, et une réunion très courte garde sa marque.
        #expect(marques(essaiPeuSur([0.99, 0.95, 0.93]).lecture()).isEmpty)
        #expect(marques(essaiPeuSur([0.99, 0.5]).lecture()) == [2])
    }

    @Test("Un son difficile partout se dit une fois en tête, et les paroles les moins sûres restent marquées, pendant la correction aussi")
    func sonDifficile() throws {
        let essai = essaiPeuSur([0.5, 0.9, 0.6, 0.7, 0.99, 0.8]), dossier = essai.rangement.dossier(essai.id)
        essai.contexte.aiguillage.onglet = .transcription
        func avis(_ l: Lecture) -> [String] {
            EcranInvisible(Fiche(l).racineDeFenetre()).textes.filter { $0.hasPrefix(Self.toutPeuSur) || $0 == Self.peuSur }
        }
        // Le son parti, la phrase ne dit pas de réécouter.
        #expect(avis(essai.lecture()) == [Self.toutPeuSur, Self.peuSur, Self.peuSur])
        try Disque.ecrire(Data([0]), dossier.url(.prepare(.moi)))
        defer { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
        let lecture = essai.lecture(), phrase = Self.toutPeuSur + " Relisez en écoutant."
        func ecoutes() -> [Int] { lecture.transcription!.visibles.filter { lecture.son($0, ouverte: false) != nil }.map(\.numero) }
        #expect(avis(lecture) == [phrase, Self.peuSur, Self.peuSur])
        #expect(marques(lecture) == [1, 3] && ecoutes() == [1, 3])
        // Tout s'écoute pendant la correction : seule la marque montre par où commencer.
        lecture.commencerLaCorrection()
        #expect(avis(lecture) == [phrase, Self.peuSur, Self.peuSur] && ecoutes().count == 6)
        // Une fois assez de paroles corrigées, il ne reste que les marques.
        for numero in [2, 4, 6] { lecture.corriger(replique: numero, "Corrigé.") }
        #expect(!lecture.sonDifficile && marques(lecture) == [1, 3])
    }

    @Test("Les passages à vérifier s'écoutent, et tous pendant la correction, sauf en visio. Celui qui joue peut toujours s'arrêter")
    func passagesAEcouter() throws {
        let seance = FausseSeance()
        let essai = Essai(seance: seance) { $0.reunion.controle = Exemples.controleADouter }
        let dossier = essai.rangement.dossier(Essai.id)
        for piste in Piste.allCases { try Disque.ecrire(Data([0]), dossier.url(.prepare(piste))) }
        defer { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
        let lecture = essai.lecture()
        var ecoutes: [Double] {
            lecture.transcription!.visibles.filter { lecture.son($0, ouverte: $0.debut == 110) != nil }.map(\.debut)
        }
        #expect(ecoutes == [38, 110, 302])
        lecture.commencerLaCorrection()
        #expect(ecoutes.count == lecture.transcription!.visibles.count)
        lecture.lecteur.basculer(lecture.son(lecture.passage(a: 211)!, ouverte: false)!)
        seance.visioEnCours = true
        #expect(ecoutes == [38, 110, 211, 302])
    }

    @Test("Écouter pendant une visio se dit avant, et un passage que le Mac ne lit pas se dit après")
    func avisDEcoute() {
        let seance = FausseSeance(visioEnCours: true)
        let contexte = Essai(seance: seance).contexte
        let lecture = Lecture(contexte, reunion: Essai.id, lecteur: LecteurDeSon { _ in throw CocoaError(.fileReadCorruptFile) })!
        let son = LecteurDeSon.Extrait(url: URL(filePath: "/moi.wav"), passage: Intervalle(0, 7))
        #expect(lecture.avisDEcoute(son) == ["Une réunion à distance est en cours : ses participants pourraient l'entendre."])
        #expect(lecture.avisDEcoute(nil).isEmpty)
        seance.visioEnCours = false
        #expect(lecture.avisDEcoute(son).isEmpty)
        lecture.lecteur.basculer(son)
        #expect(lecture.avisDEcoute(son) == ["Ce passage ne peut pas être lu."])
    }

    @Test("Les répétitions se comptent et s'affichent à la demande")
    func repetitions() {
        let lecture = Essai().lecture()
        #expect(lecture.echos == 1)
        #expect(lecture.elements.count == 9)
        lecture.avecEchos = true
        #expect(lecture.elements.count == 10)
    }

    // MARK: Relire, rédiger, supprimer

    @Test("Laisser la confirmation, la valider ou changer de version avant validation", arguments: [0, 1, 2])
    func confirmerLaFinDeRelecture(choix: Int) {
        let essai = Essai(), lecture = essai.lecture()
        let question = Confirmation.relecture(lecture)
        #expect(question.bouton == "Marquer comme relu et supprimer le son" && question.destructif)
        if choix == 2 { essai.catalogue.modifier(essai.id) { $0.revision += 1 } }
        if choix != 0 { question.action() }
        #expect((lecture.compteRendu?.reluLe != nil) == (choix == 1))
        #expect((essai.reunion.sonInutileLe != nil) == (choix == 1))
        #expect(essai.atelier.examinees.isEmpty == (choix != 1))
    }

    @Test("Marquer comme relu date la relecture et laisse partir le son")
    func relu() {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.marquerRelu()
        #expect(lecture.compteRendu?.reluLe != nil)
        #expect(EtapePreparation.suivante(essai.reunion, essai.catalogue.presences[Essai.id]!) == .supprimerSon)
        #expect(essai.atelier.examinees == [Essai.id])
        lecture.remettreEnBrouillon()
        #expect(lecture.compteRendu?.reluLe == nil)
    }

    @Test("Relecture refusée par le disque : le compte rendu reste un brouillon et le son reste. Un second clic suffit ensuite")
    func reluDisquePlein() {
        let essai = Essai()
        let lecture = essai.lecture()
        essai.rangement.simulerDisquePlein(true)
        lecture.marquerRelu()
        #expect(lecture.compteRendu?.reluLe == nil)
        #expect(essai.atelier.examinees.isEmpty)
        essai.rangement.simulerDisquePlein(false)
        essai.catalogue.reessayer()
        #expect(essai.reunion.reluLe == nil && essai.reunion.sonInutileLe == nil)
        lecture.marquerRelu()
        #expect(lecture.compteRendu?.reluLe != nil && essai.reunion.reluLe == lecture.compteRendu?.reluLe)
        #expect(essai.reunion.sonInutileLe != nil)
    }

    @Test("En attente de mémoire, reprendre est proposé, sauf pendant une alerte critique du Mac où cela ne ferait rien")
    func attenteDeMemoire() {
        let essai = Essai { $0.comptesRendus = [:] }
        essai.atelier.etats = [Essai.id: EtatPreparation(etape: .rediger, activite: .enAttente(.memoire))]
        let lecture = essai.lecture()
        #expect(lecture.redaction?.bouton == "Reprendre la préparation")
        essai.atelier.memoire = .critique
        #expect(lecture.redaction != nil && lecture.redaction?.bouton == nil)
    }

    @Test("Une nouvelle rédaction garde l'ancienne version et n'est demandée qu'une fois")
    func rediger() throws {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.rediger(.projet)
        #expect(essai.reunion.versionVoulue == 2)
        #expect(essai.reunion.modele == "projet")
        #expect(!lecture.peutRediger)
        #expect(lecture.compteRendu?.version == 1)

        try essai.rangement.enregistrer(version2, pour: Essai.id)
        essai.catalogue.relire(Essai.id)
        lecture.charger()
        #expect(lecture.compteRendu?.version == 2)
        lecture.montrer(version: 1)
        lecture.charger()
        #expect(lecture.compteRendu?.version == 1)
    }

    @Test("Une rédaction qui finit pendant une correction ne remplace pas le texte sous les doigts")
    func correctionPendantRedaction() throws {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.rediger(.projet)
        lecture.commencerLaCorrection()
        lecture.champ(\.resume).wrappedValue = "Ma correction."
        try essai.rangement.enregistrer(version2, pour: Essai.id)
        essai.catalogue.relire(Essai.id)
        lecture.charger()
        #expect(lecture.compteRendu?.resume == "Ma correction.")
    }

    @Test("Un compte rendu supprimé seul n'est pas réécrit, et la transcription reste")
    func supprimerLeCompteRendu() {
        let essai = Essai { $0.son = false }
        let lecture = essai.lecture()
        lecture.supprimerLaVersion()
        lecture.charger()
        #expect(lecture.compteRendu == nil)
        #expect(lecture.transcription != nil)
        #expect(EtapePreparation.suivante(essai.reunion, essai.catalogue.presences[Essai.id]!) == nil)
        #expect(lecture.peutRediger)
        lecture.rediger(.equipe)
        #expect(EtapePreparation.suivante(essai.reunion, essai.catalogue.presences[Essai.id]!) == .rediger)
    }

    @Test("Supprimer l'ancienne version ne renonce pas à celle qui se rédige")
    func supprimerPendantUneRedaction() {
        let essai = Essai { $0.son = false }
        let lecture = essai.lecture()
        lecture.rediger(.projet)
        lecture.supprimerLaVersion()
        #expect(EtapePreparation.suivante(essai.reunion, essai.catalogue.presences[Essai.id]!) == .rediger)
        #expect(essai.reunion.modele == "projet")
    }

    @Test("Sans texte, l'alerte prévient que les notes partent aussi")
    func supprimerDesNotes() {
        func phrase(_ notes: String) -> String {
            let essai = Essai { ($0.transcription, $0.comptesRendus, $0.notes) = (nil, [:], notes) }
            return Confirmation.supprimer(Essai.id, essai.contexte).phrase
        }
        #expect(phrase("À retenir").contains("Vos notes privées seront supprimées aussi."))
        #expect(!phrase(" ").contains("notes"))
    }

    @Test("Une réunion en cours d'enregistrement ne se supprime pas")
    func supprimerPendantEnregistrement() {
        let essai = Essai(seance: FausseSeance(.enregistre(Essai.id)))
        #expect(Confirmation.supprimer(Essai.id, essai.contexte).bouton == nil)
        let libre = Essai()
        libre.contexte.aiguillage.reunion = Essai.id
        Confirmation.supprimer(Essai.id, libre.contexte).action()
        #expect(libre.catalogue.reunions.isEmpty)
        #expect(libre.contexte.aiguillage.reunion == nil)
    }

    @Test("Une question de suppression restée ouverte ne touche pas à l'enregistrement qui a repris")
    func supprimerApresUneReprise() {
        let seance = FausseSeance(), essai = Essai(seance: seance) { $0.reunion.statut = .interrompue }
        let question = Confirmation.supprimer(Essai.id, essai.contexte)
        #expect(question.bouton != nil)
        for etat in [EtatSeance.demarrage(Essai.id), .enregistre(Essai.id), .arretPropose(Essai.id, .clic)] {
            seance.etat = etat
            question.action()
            #expect(essai.catalogue[Essai.id] != nil)
        }
        seance.etat = .repos
        question.action()
        #expect(essai.catalogue[Essai.id] == nil)
    }

    @Test("Supprimer une version dit que le résumé court et le résumé détaillé partent ensemble")
    func supprimerUneVersion() {
        for versions in [[1: Exemples.compteRendu], [1: Exemples.compteRendu, 2: version2]] {
            #expect(Confirmation.version(Essai { $0.comptesRendus = versions }.lecture()).phrase.contains("résumé court et détaillé"))
        }
    }

    @Test("Chaque onglet copie son contenu, sans ligne vide, et les notes seulement depuis leur onglet")
    func copier() {
        let essai = Essai()
        let lecture = essai.lecture()
        lecture.detaille = true
        lecture.ajouter(Ligne(texte: "", preuves: [], manuelle: true), \.decisions, annulation: nil)
        let attendus: [(Onglet, Contenu)] = [
            (.resume, .compteRendu(detaille: true)), (.taches, .taches), (.transcription, .transcription), (.notes, .notes),
        ]
        for (onglet, contenu) in attendus {
            essai.contexte.aiguillage.onglet = onglet
            lecture.copier()
            #expect(essai.exportateur.copie?.1 == contenu)
            #expect(essai.exportateur.copie?.0.notes == (onglet == .notes ? "Relancer Karim sur le certificat." : ""))
            #expect(essai.exportateur.copie?.0.compteRendu?.decisions.count == 2)
        }
    }

    @Test("Un mot ajouté deux fois est refusé, une nouvelle façon de l'écrire est ajoutée")
    func vocabulaire() {
        let catalogue = Essai().catalogue
        #expect(catalogue.apprendre(" Tilverne ", ecrit: "tilver ne") == nil)
        #expect(catalogue.apprendre("tilverne", ecrit: "tilver ne") == "Ce mot est déjà dans la liste.")
        #expect(catalogue.apprendre("Tilverne", ecrit: "") == "Ce mot est déjà dans la liste.")
        #expect(catalogue.apprendre("Tilverne", ecrit: "til verne") == nil)
        #expect(catalogue.reglages.vocabulaire == [Terme("Tilverne", variantes: ["tilver ne", "til verne"])])
    }

    @Test("Un mot que le disque refuse n'est pas annoncé comme ajouté")
    func vocabulaireRefuse() {
        let essai = Essai()
        essai.rangement.simulerDisquePlein(true)
        #expect(
            essai.catalogue.apprendre("Tilverne", ecrit: "") == "Ce mot n'est pas enregistré : le disque est plein. Libérez de la place.")
        essai.rangement.simulerDisquePlein(false)
        #expect(essai.catalogue.apprendre("Tilverne", ecrit: "") == nil)
        #expect(essai.catalogue.reglages.vocabulaire == [Terme("Tilverne")])
    }

    @Test("La durée s'écrit comme dans la liste, et seulement si elle est connue")
    func duree() {
        #expect([0.4, 59, 60, 461, 3734].map(Phrases.duree) == ["moins d'une minute", "moins d'une minute", "1 min", "8 min", "1 h 02"])
        var reunion = Exemples.prete
        #expect(Phrases.enTete(reunion).hasSuffix(", 8 min"))
        reunion.prises[0].duree = 0
        #expect(Phrases.enTete(reunion).hasSuffix(Horaire.heure(reunion.debut)))
    }
}
