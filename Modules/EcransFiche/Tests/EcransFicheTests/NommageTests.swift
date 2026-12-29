import Doublures
import EcranInvisible
import Foundation
import Noyau
import Testing
@testable import rendu_fiche

@testable import EcransFiche

@MainActor @Suite("Qui parle ?")
struct NommageTests {
    @Test("Renommer une voix met à jour le résumé, les tâches et la transcription, sans nouvelle rédaction")
    func renommer() {
        let essai = Essai()
        let lecture = essai.lecture()
        let nommage = essai.nommage()
        nommage.noms[1] = "Nadia"
        #expect(nommage.enregistrer())
        lecture.charger()

        #expect(lecture.champ(\.resume).wrappedValue.contains("laisser à Nadia le temps"))
        #expect(lecture.quiEtQuand(lecture.compteRendu!.taches[0]) == "Nadia, au plus tard vendredi 20 novembre")
        #expect(lecture.etiquettes.nom(lecture.transcription!.repliques[1].voix) == "Nadia")
        #expect(lecture.participants == ["Antoine", "Nadia", "Sophie", "Karine"])
        #expect(essai.reunion.versionVoulue == 1)
        #expect(!lecture.depassee)
    }

    @Test("Deux voix au même nom ne font qu'une personne, et la feuille le dit avant")
    func regrouper() {
        let essai = Essai()
        let nommage = essai.nommage()
        nommage.noms = [0: "Antoine", 1: "Sophie", 2: "", 3: " sophie "]
        #expect(nommage.regroupements == ["Personne 1 et Personne 3 seront regroupées sous le nom Sophie."])
        #expect(nommage.enregistrer())
        #expect(essai.reunion.noms == [0: "Antoine", 1: "Sophie", 3: "Sophie"])
        let lecture = essai.lecture()
        #expect(lecture.participants == ["Antoine", "Sophie", "Personne 2"])
        #expect(lecture.personnes == [0, 1, 2])
        #expect(lecture.voixSansNom == 1)
    }

    @Test("Aperçu sans son, puis abandon sans écriture ni perte de noms", arguments: [false, true])
    func apercuSansValider(fermer: Bool) async throws {
        let essai = Essai(), n = essai.nommage()
        let depart = essai.reunion
        n.noms[1] = "Nom en cours"
        await n.preparerApercu(.autres)
        let proposition = try #require(n.apercu)
        #expect(proposition.passages.map(\.id).sorted() == [1, 2, 3, 4])
        #expect(proposition.passages.allSatisfy { $0.extrait == nil })
        #expect(n.voix.map(\.id) == [1, 2, 3] && !n.peutRevenir)
        #expect(!n.enregistrer() && essai.reunion == depart)
        let ecran = EcranInvisible(QuiParle(n) { _ in })
        #expect(ecran.textes.contains { $0.contains("Aucun extrait") })
        #expect(!ecran.noms(.button).contains("Enregistrer les noms"))
        if fermer { n.remettre() } else { try ecran.cliquer("Annuler") }
        #expect(n.apercu == nil && !n.peutRevenir && n.noms[1] == "Nom en cours")
        #expect(essai.lecture().transcription == Exemples.transcription && essai.reunion == depart)
        #expect(essai.catalogue.presences[essai.id]?.mots == true)
    }

    @Test("On peut écouter la voix proposée avant d'appliquer, puis annuler le changement")
    func apercuAvecSon() async throws {
        let essai = Essai(seance: FausseSeance(visioEnCours: true))
        let dossier = essai.rangement.dossier(essai.id)
        defer { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
        let passage = try #require(Exemples.separation.variantes[1].extraits[4])
        let url = dossier.url(.extrait(.autres, passage))
        try Disque.ecrire(Data([0]), url)
        let n = essai.nommage()
        await n.preparerApercu(.autres)
        let ecran = EcranInvisible(QuiParle(n) { _ in })
        #expect(ecran.textes.contains(Phrases.ecouteADistance))
        try ecran.cliquer("Écouter l'extrait de Personne 4")
        #expect(n.lecteur.enCours?.url == url && essai.lecture().transcription == Exemples.transcription)
        n.annulerApercu()
        #expect(n.lecteur.enCours == nil && n.apercu == nil)
        await n.preparerApercu(.autres)
        try EcranInvisible(QuiParle(n) { _ in }).cliquer("Appliquer le découpage")
        #expect(n.apercu == nil && n.peutRevenir && essai.lecture().transcription?.variante == 1)
        n.revenirEnArriere()
        #expect(essai.lecture().transcription == Exemples.transcription)
    }

    @Test("Pas de réécriture après correction, purge ou suppression pendant l'aperçu", arguments: [0, 1, 2])
    func apercuPerime(_ cas: Int) async throws {
        let essai = Essai(), n = essai.nommage()
        await n.preparerApercu(.autres)
        try #require(n.apercu != nil)
        switch cas {
        case 0:
            essai.lecture().corriger(replique: 1, "Nouveau texte")
            essai.catalogue.toutEnregistrer()
        case 1:
            try essai.rangement.supprimer(.voix, de: essai.id)
            essai.catalogue.relire(essai.id)
        default: essai.catalogue.supprimer(essai.id)
        }
        n.appliquerApercu()
        #expect(n.apercu == nil && !n.peutRevenir && essai.catalogue.illisibles.isEmpty)
        if cas == 2 { #expect(essai.catalogue[essai.id] == nil) }
        else {
            #expect(essai.lecture().transcription?.variante == 0)
            if cas == 0 { #expect(essai.lecture().transcription?.repliques.first?.texte == "Nouveau texte") }
        }
    }

    @Test("Une personne ajoutée à la main compte déjà dans le nombre visible", arguments: [1, 2])
    func preserverLesVoixManuelles(_ ajouts: Int) async throws {
        let essai = seulAuMicro(), lecture = essai.lecture()
        for r in lecture.transcription!.visibles.prefix(ajouts) {
            lecture.attribuer(r, a: lecture.voixNouvelle, partout: false, annulation: nil)
        }
        let n = essai.nommage()
        #expect(n.voix.count == 1 + ajouts)
        await n.preparerApercu(.moi)
        n.appliquerApercu()
        #expect(n.apercu == nil && n.souci != nil && essai.lecture().transcription == lecture.transcription)
    }

    @Test("Une variante sans gain est ignorée si la suivante retrouve une personne")
    func sauterUneVariante() async throws {
        let essai = autourDUneTable(
            [("A", 0, 3), ("B", 3, 5), ("C", 5, 8)],
            [[(1, 0, 8)], [(1, 0, 5), (2, 5, 8)], [(1, 0, 3), (2, 3, 5), (3, 5, 8)]])
        let l = essai.lecture(), r = try #require(l.transcription?.visibles.first)
        l.attribuer(r, a: l.voixNouvelle, partout: false, annulation: nil)
        let n = essai.nommage()
        await n.preparerApercu(.moi)
        #expect(n.apercu?.passages.count == 3 && n.voix.count == 2)
        n.appliquerApercu()
        #expect(essai.lecture().transcription?.varianteMicro == 2)
    }

    @Test("Un tour sans parole ne suffit pas à proposer une voix supplémentaire")
    func rienDePlus() async {
        let essai = Essai {
            $0.transcription?.repliques.removeAll { $0.debut == 110 }
        }
        let n = essai.nommage(), t = essai.lecture().transcription
        await n.preparerApercu(.autres)
        #expect(n.apercu == nil && n.souci != nil && t == essai.lecture().transcription)
    }

    @Test("« Il manque quelqu'un » garde les noms, montre la voix en plus et marque le compte rendu comme dépassé")
    func ilManqueQuelquun() async {
        let essai = Essai()
        let nommage = essai.nommage()
        #expect(nommage.etape == .nombre)
        #expect(nommage.voix.map(\.id) == [1, 2, 3])
        await nommage.ajouterUneVoix(.autres)
        #expect(nommage.voix.map(\.id) == [1, 2, 3, 4])
        #expect(nommage.noms == Exemples.noms)
        #expect(!nommage.peutAjouter)

        let lecture = essai.lecture()
        #expect(lecture.transcription?.variante == 1)
        #expect(lecture.etiquettes.nom(1) == "Karim")
        #expect(lecture.depassee)
        nommage.confirmerLeNombre()
        #expect(nommage.etape == .noms)
    }

    @Test("Un passage supprimé ne revient pas quand le découpage des voix est refait")
    func passageSupprime() async {
        let essai = Essai(assembleur: AssembleurParMots()) {
            $0.transcription?.repliques.removeAll { $0.voix == 2 || $0.voix == 3 }
            // Le dernier mot commence un peu avant sa prise de parole : il en fait quand même partie.
            $0.mots = MotsTranscrits(
                moi: .vide,
                autres: PisteTranscrite(
                    mots: [Mot("Oui.", 8.1, 9.3), Mot("Formulaire", 38, 40), Mot("secret.", 48, 49), Mot("Certificat.", 109.9, 117)],
                    paroles: []))
        }
        let lecture = essai.lecture()
        lecture.supprimer(lecture.passage(a: 38)!)
        await essai.nommage().ajouterUneVoix(.autres)
        #expect(essai.lecture().transcription?.variante == 1)
        #expect(essai.lecture().transcription?.repliques.filter { $0.piste == .autres }.map(\.texte) == ["Oui.", "Certificat."])
    }

    @Test("Feuille refermée pendant la recherche d'une voix : rien ne change, même si la réunion est supprimée", arguments: [false, true])
    func fermerPendantLaRecherche(supprimer: Bool) async {
        let essai = Essai()
        let nommage = essai.nommage()
        let recherche = Task { await nommage.preparerApercu(.autres) }
        while !nommage.recherche { await Task.yield() }
        nommage.remettre()
        if supprimer { essai.catalogue.supprimer(Essai.id) }
        await recherche.value
        #expect(!nommage.recherche)
        if supprimer {
            // Écrire dans une réunion disparue la ferait passer pour abîmée.
            #expect(essai.catalogue.illisibles.isEmpty)
        } else {
            #expect(essai.lecture().transcription == Exemples.transcription)
        }
    }

    @Test("À la validation, les extraits et les mots bruts partent, et la file est prévenue")
    func valider() {
        let essai = Essai()
        #expect(essai.catalogue.presences[Essai.id]?.voix == true)
        #expect(essai.nommage().enregistrer())
        #expect(essai.catalogue.presences[Essai.id]?.voix == false)
        #expect(essai.reunion.nomsReglesLe != nil)
        #expect(essai.atelier.examinees == [Essai.id])
        // Les noms restent modifiables ensuite, sans reposer la question du nombre.
        #expect(essai.nommage().etape == .noms)
    }

    @Test("Si le texte seul est refusé, les noms et extraits attendent également")
    func refusDuDecoupage() async throws {
        let essai = Essai(), n = essai.nommage()
        await n.preparerApercu(.autres)
        essai.rangement.refuserLaTranscription(true)
        n.appliquerApercu()
        #expect(essai.catalogue.transcriptionEnAttente(essai.id) && !n.enregistrer())
        #expect(essai.reunion.nomsReglesLe == nil && essai.catalogue.presences[essai.id]?.voix == true)
        #expect(try essai.rangement.transcription(essai.id) == Exemples.transcription)
        essai.rangement.refuserLaTranscription(false)
        #expect(n.enregistrer())
        #expect(try essai.rangement.transcription(essai.id)?.variante == 1)
        #expect(!essai.catalogue.transcriptionEnAttente(essai.id) && essai.catalogue.presences[essai.id]?.voix == false)
    }

    @Test("Noms refusés par le disque : les extraits restent et la feuille le dit")
    func disquePlein() {
        let essai = Essai()
        let nommage = essai.nommage()
        essai.rangement.simulerDisquePlein(true)
        #expect(!nommage.enregistrer())
        // La phrase distingue les noms refusés des extraits restés après des noms enregistrés.
        #expect(nommage.souci?.hasPrefix("Les noms n'ont pas pu être enregistrés.") == true)
        #expect(essai.reunion.nomsReglesLe == nil)
        essai.rangement.simulerDisquePlein(false)
        #expect(nommage.enregistrer())
        #expect(nommage.souci == nil)
    }

    @Test("Extraits que le disque refuse de supprimer : les noms sont gardés, la feuille le dit, et recommencer suffit")
    func extraitsRefuses() {
        let essai = Essai()
        let nommage = essai.nommage()
        nommage.noms[1] = "Nadia"
        essai.rangement.refuserDeSupprimer(.extraits)
        #expect(!nommage.enregistrer())
        #expect(nommage.souci == "Les noms sont enregistrés, mais les extraits n'ont pas pu être supprimés. Réessayez.")
        #expect(essai.reunion.noms[1] == "Nadia")
        #expect(essai.catalogue.presences[Essai.id]?.voix == true)
        essai.rangement.refuserDeSupprimer(nil)
        #expect(nommage.enregistrer())
        #expect(nommage.souci == nil)
        #expect(essai.catalogue.presences[Essai.id]?.voix == false)
    }

    @Test("Plus tard : les noms déjà écrits et les extraits restent")
    func plusTard() {
        let essai = Essai()
        let nommage = essai.nommage()
        nommage.noms[2] = "Nadia"
        nommage.remettre()
        #expect(essai.reunion.noms[2] == "Nadia")
        #expect(essai.reunion.nomsReglesLe == nil)
        #expect(essai.catalogue.presences[Essai.id]?.voix == true)
    }

    @Test("Plus tard garde la feuille et les noms si le disque les refuse", arguments: [false, true])
    func plusTardRefuse(transcription: Bool) async throws {
        let essai = Essai(), n = essai.nommage()
        if transcription {
            await n.preparerApercu(.autres)
            essai.rangement.refuserLaTranscription(true)
            n.appliquerApercu()
        } else {
            essai.rangement.simulerDisquePlein(true)
        }
        n.confirmerLeNombre()
        let voix = try #require(n.voix.first?.id)
        n.noms[voix] = "Lou"
        var ferme = false
        let ecran = EcranInvisible(QuiParle(n) { _ in ferme = true })
        try ecran.cliquer("Plus tard")
        #expect(!ferme && n.souci != nil && n.noms[voix] == "Lou")
        #expect(essai.reunion.noms[voix] != "Lou" && !n.dejaValides)
        #expect(essai.catalogue.presences[essai.id]?.voix == true)
        essai.rangement.refuserLaTranscription(false)
        essai.rangement.simulerDisquePlein(false)
        try ecran.cliquer("Plus tard")
        #expect(ferme && essai.nommage().noms[voix] == "Lou")
        #expect(essai.catalogue.presences[essai.id]?.voix == true && !n.dejaValides)
    }

    @Test("Annuler un découpage sans pouvoir écrire ne rétablit pas la révision sur disque")
    func annulationRefusee() async throws {
        let essai = Essai(), n = essai.nommage(), depart = essai.reunion.revision
        await n.ajouterUneVoix(.autres)
        let version = essai.reunion.revision
        try #require(version > depart)
        essai.rangement.refuserLaTranscription(true)
        n.revenirEnArriere()
        #expect(essai.catalogue.transcriptionEnAttente(essai.id))
        #expect(essai.reunion.revision == version && n.souci != nil)
        #expect(try essai.rangement.transcription(essai.id)?.variante == 1)
        essai.rangement.refuserLaTranscription(false)
        essai.catalogue.toutEnregistrer()
        #expect(try essai.rangement.transcription(essai.id)?.variante == 0)
        #expect(!essai.catalogue.transcriptionEnAttente(essai.id))
    }

    @Test("Sur des noms déjà validés, Échap et « Annuler » ne changent rien")
    func annuler() throws {
        let essai = Essai { $0.reunion.nomsReglesLe = Exemples.jour }, nommage = essai.nommage()
        nommage.noms[1] = "Kar"
        nommage.noms[2] = ""
        let boutons = EcranInvisible(QuiParle(nommage) { _ in }).noms(.button)
        #expect(boutons.contains("Annuler") && !boutons.contains("Plus tard"))
        nommage.remettre()
        #expect(essai.reunion.noms == Exemples.noms)
        #expect(EcranInvisible(QuiParle(Essai().nommage()) { _ in }).noms(.button).contains("Plus tard"))
    }

    @Test("La question sur le nombre de voix se répond sans se tromper de sens")
    func questionDuNombre() {
        let ecran = EcranInvisible(QuiParle(Essai().nommage()) { _ in })
        #expect(ecran.textes.contains { $0.hasSuffix("Manque-t-il quelqu'un ?") })
        #expect(Set(ecran.noms(.button)).isSuperset(of: ["Il manque quelqu'un à distance", "Nommer les voix"]))
    }

    @Test("Seule la voix du Mac : aucune question")
    func seul() {
        let essai = Essai { $0.transcription = Transcription(repliques: Exemples.transcription.repliques.filter { $0.voix == 0 }) }
        #expect(essai.nommage().voix.isEmpty)
        #expect(!essai.nommage().pasEncoreSeparees)
        #expect(Essai { $0.transcription = nil }.nommage().pasEncoreSeparees)
    }

    // MARK: Autour d'une table

    /// Une seule voix au micro, puis deux dans le découpage suivant.
    private func seulAuMicro() -> Essai {
        Essai(de: Exemples.contenuDeTable) {
            $0.reunion.noms = [:]
            func micro(_ voix: [Int]) -> Variante {
                Variante(tours: zip(voix, Exemples.motsDeTable.moi.paroles).map { Tour(voix: $0, $1.debut, $1.fin) }, extraits: [:])
            }
            let separation = Separation(
                variantes: Exemples.separationDeTable.variantes, micro: [micro([1, 1, 1, 1, 1, 1]), micro([1, 2, 1, 1, 2, 1])])
            $0.separation = separation
            $0.transcription = FauxAssembleur().changer(
                Exemples.transcriptionDeTable, .moi, variante: 0, Exemples.motsDeTable, separation, vocabulaire: [])
        }
    }

    @Test("Trois personnes au micro : aucune n'est supposée être la vôtre, et « C'est moi » écrit votre nom sur la bonne")
    func cEstMoi() throws {
        let essai = Essai(de: Exemples.contenuDeTable), nommage = essai.nommage()
        nommage.confirmerLeNombre()
        #expect(nommage.voix.map(\.id) == [1, 2, 3] && nommage.voix.allSatisfy { $0.piste == .moi })
        #expect(nommage.groupes.map(\.titre) == [nil])
        #expect(nommage.regroupements.isEmpty)
        #expect(!EcranInvisible(QuiParle(nommage) { _ in }).textes.contains("Vous"))

        try EcranInvisible(QuiParle(nommage) { _ in }).cliquer("C'est moi, Personne 2")
        #expect(nommage.noms[2] == "Antoine" && nommage.noms[1] == nil)
        // La voix 0 n'existe pas ici : elle ne peut être regroupée avec aucune autre.
        #expect(nommage.regroupements.isEmpty)
        let ecran = EcranInvisible(QuiParle(nommage) { _ in })
        #expect(ecran.textes.contains("C'est vous"))
        #expect(ecran.noms(.button).filter { $0.hasPrefix("C'est moi") } == ["C'est moi, Personne 1", "C'est moi, Personne 3"])

        nommage.noms[1] = "Karim"
        #expect(nommage.enregistrer())
        let lecture = essai.lecture()
        #expect(lecture.participants == ["Karim", "Antoine", "Personne 3"])
        // « Relu par » reste le propriétaire du Mac.
        #expect(lecture.document().proprietaire == "Antoine")
    }

    @Test("Des personnes des deux côtés : « C'est moi » n'est proposé que sur les voix de la pièce")
    func jamaisMoiADistance() {
        let nommage = Essai(de: mixte).nommage()
        nommage.confirmerLeNombre()
        let boutons = EcranInvisible(QuiParle(nommage) { _ in }).noms(.button)
        #expect(boutons.filter { $0.hasPrefix("C'est moi") } == ["C'est moi, Personne 4", "C'est moi, Personne 5"])
    }

    @Test("Pendant une réunion à distance, la feuille prévient avant d'écouter, et seulement s'il y a un extrait à écouter")
    func ecouterPendantUneReunionADistance() throws {
        let seance = FausseSeance(visioEnCours: true), essai = Essai(seance: seance)
        let dossier = essai.rangement.dossier(Essai.id), passage = try #require(Exemples.separation.variantes[0].extraits[1])
        defer { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
        func previent() -> Bool {
            let nommage = essai.nommage()
            nommage.confirmerLeNombre()
            return EcranInvisible(QuiParle(nommage) { _ in }).textes
                .contains("Une réunion à distance est en cours : ses participants pourraient l'entendre.")
        }
        #expect(!previent())
        try Disque.ecrire(Data([0]), dossier.url(.extrait(.autres, passage)))
        #expect(previent())
        seance.visioEnCours = false
        #expect(!previent())
    }

    @Test("Deux voix qui sont toutes les deux la vôtre se regroupent, et la feuille le dit")
    func deuxFoisMoi() {
        let nommage = Essai(de: Exemples.contenuDeTable).nommage()
        for rang in [0, 2] { nommage.cEstMoi(nommage.voix[rang]) }
        #expect(nommage.regroupements == ["Personne 1 et Personne 3 seront regroupées sous le nom Antoine."])
    }

    @Test("Seul au micro à distance, votre voix est connue : pas de « C'est moi », et un nom en double le dit")
    func proprietaireConnu() {
        let nommage = Essai().nommage()
        nommage.confirmerLeNombre()
        let ecran = EcranInvisible(QuiParle(nommage) { _ in })
        #expect(ecran.textes.contains("Vous") && !ecran.textes.contains("Dans la pièce"))
        #expect(!ecran.noms(.button).contains { $0.hasPrefix("C'est moi") })
        nommage.noms = [0: "Antoine", 1: "Antoine", 2: "Sophie"]
        #expect(nommage.regroupements == ["Vous et Personne 1 serez regroupés sous le nom Antoine."])
    }

    @Test("Une seule voix trouvée : la feuille propose d'en chercher une autre, puis deux voix sont à nommer")
    func uneSeuleVoix() async {
        let essai = seulAuMicro(), nommage = essai.nommage()
        #expect(nommage.etape == .nombre && nommage.voix.map(\.id) == [1])
        let ecran = EcranInvisible(QuiParle(nommage) { _ in })
        #expect(ecran.textes.contains("Une seule voix trouvée. Manque-t-il quelqu'un ?"))
        #expect(!ecran.textes.contains { $0.contains("réunir deux voix") || $0.contains("écouter les extraits") })
        #expect(ecran.noms(.button).contains("Nommer la voix"))
        #expect(ecran.noms(.button).contains("Il manque quelqu'un"))
        await nommage.ajouterUneVoix(.moi)
        #expect(nommage.voix.map(\.id) == [2, 3] && !nommage.proprietairePresent)
        #expect(essai.lecture().transcription?.varianteMicro == 1 && essai.lecture().transcription?.variante == 0)
    }

    @Test("Une voix au micro reste anonyme jusqu’au choix explicite de la personne")
    func seulEtSur() throws {
        let essai = seulAuMicro()
        essai.nommage().remettre()
        #expect(essai.reunion.noms.isEmpty)
        #expect(essai.lecture().participants == ["Personne 1"] && essai.lecture().personnes == [1])
        #expect(essai.lecture().comparaisonParticipants == nil)
        essai.catalogue.modifier(essai.id) { $0.participantsPrevus = 2 }
        #expect(essai.lecture().comparaisonParticipants?.hasPrefix("2 participants prévus, 1 personne") == true)
        let nommage = essai.nommage()
        nommage.confirmerLeNombre()
        let ecran = EcranInvisible(QuiParle(nommage) { _ in })
        try ecran.cliquer("C'est moi, Personne 1")
        #expect(nommage.enregistrer())
        #expect(essai.reunion.noms == [1: "Antoine"])
        #expect(essai.lecture().participants == ["Antoine"])
    }

    @Test("On peut nommer une autre personne seule sans enregistrer le nom du propriétaire")
    func seulSansMoi() {
        let essai = seulAuMicro()
        let nommage = essai.nommage()
        nommage.confirmerLeNombre()
        nommage.noms[1] = "Lou"
        #expect(nommage.enregistrer())
        #expect(essai.reunion.noms == [1: "Lou"] && essai.lecture().participants == ["Lou"])
        #expect(!essai.nommage().nomsRetenus.keys.contains(0))
    }

    @Test("Des personnes des deux côtés : la feuille demande où il manque quelqu'un, et ne redécoupe que ce côté", arguments: Piste.allCases)
    func deuxPistes(piste: Piste) async throws {
        let essai = Essai(de: mixte), nommage = essai.nommage()
        #expect(nommage.groupes.map(\.titre) == ["À distance", "Dans la pièce"])
        #expect(nommage.groupes.map { $0.voix.map(\.id) } == [[1, 2, 3], [4, 5]])
        #expect([0, 1, 3, 4, 5].map(nommage.voixApres) == [1, 2, 4, 5, nil])
        let boutons = EcranInvisible(QuiParle(nommage) { _ in }).noms(.button)
        #expect(Set(boutons).isSuperset(of: ["Il manque quelqu'un dans la pièce", "Il manque quelqu'un à distance"]))
        #expect(!boutons.contains("Il manque quelqu'un"))

        // Une correction faite de l'autre côté reste.
        let autre = try #require(essai.lecture().transcription?.visibles.first { $0.piste != piste })
        let lecture = essai.lecture()
        lecture.corriger(replique: autre.numero, "Corrigé.")
        essai.catalogue.toutEnregistrer()
        let suite = essai.nommage()
        await suite.ajouterUneVoix(piste)
        #expect(suite.voix.count == 6 && suite.pistesARedecouper == Piste.allCases.filter { $0 != piste })
        let t = try #require(essai.lecture().transcription)
        #expect(t.variante(piste) == 1 && t.variante(autre.piste) == 0)
        #expect(t.repliques.first { $0.numero == autre.numero }?.texte == "Corrigé.")
        // Il ne reste qu'un côté où chercher : un seul bouton, qui dit toujours lequel.
        let restants = EcranInvisible(QuiParle(suite) { _ in }).noms(.button).filter { $0.hasPrefix("Il manque quelqu'un") }
        #expect(restants == ["Il manque quelqu'un " + (piste == .moi ? "à distance" : "dans la pièce")])
    }

    // MARK: Corrections perdues et retour en arrière

    /// Ce que la personne peut corriger dans une piste, et qu'un nouveau découpage efface.
    enum Retouche: CaseIterable {
        case texte, personne, mot
    }

    private func retoucher(_ essai: Essai, _ piste: Piste, _ retouche: Retouche) throws {
        let lecture = essai.lecture()
        let r = try #require(lecture.transcription?.visibles.first { $0.piste == piste && (retouche != .mot || !$0.remplacements.isEmpty) })
        switch retouche {
        case .texte: lecture.corriger(replique: r.numero, "Corrigé.")
        case .personne:
            let autre = try #require(lecture.transcription?.visibles.first { $0.piste == piste && $0.voix != r.voix })
            lecture.attribuer(r, a: autre.voix, partout: false, annulation: nil)
        case .mot: lecture.retablir(r.remplacements[0], dans: r, annulation: nil)
        }
    }

    @Test("Seule une correction faite dans la piste à redécouper fait craindre de la perdre", arguments: Retouche.allCases)
    func avertissementDesCorrections(retouche: Retouche) throws {
        // Une réunion renommée, un passage supprimé ou une ancienne révision ne sont pas des corrections.
        let essai = Essai(de: mixte) { $0.reunion.revision = 3 }, lecture = essai.lecture()
        lecture.supprimer(lecture.passage(a: 302)!)
        #expect(essai.nommage().pistesOuCorrigerSePerd.isEmpty)
        func avertissements() -> [String] {
            EcranInvisible(QuiParle(essai.nommage()) { _ in }).textes.filter { $0.contains("ne change rien avant votre accord") }
        }
        #expect(avertissements().isEmpty)

        try retoucher(essai, .moi, retouche)
        #expect(essai.nommage().pistesOuCorrigerSePerd == [.moi])
        #expect(avertissements().count == 1 && avertissements()[0].contains("«\u{A0}Il manque quelqu'un dans la pièce\u{A0}»"))
    }

    @Test("Un clic par curiosité se défait : textes, personnes et mots rétablis reviennent, et le compte rendu n'est pas dépassé")
    func revenirEnArriere() async throws {
        let essai = Essai(de: mixte) { $0.comptesRendus = [1: Exemples.compteRendu] }
        for retouche in Retouche.allCases { try retoucher(essai, .moi, retouche) }
        essai.catalogue.toutEnregistrer()
        essai.catalogue.modifier(essai.id) { ($0.revision, $0.noms) = (1, [0: "Antoine", 4: "Sophie"]) }
        let depart = try #require(essai.lecture().transcription), nommage = essai.nommage()
        #expect(!nommage.peutRevenir)
        await nommage.ajouterUneVoix(.moi)
        #expect(essai.lecture().transcription != depart && essai.lecture().depassee && nommage.pistesOuCorrigerSePerd.isEmpty)
        // Elle écoute les voix, écrit deux noms, et comprend que la voix trouvée n'était pas quelqu'un.
        nommage.confirmerLeNombre()
        nommage.noms[4] = "Karine"
        let ajoutee = try #require(nommage.voix.map(\.id).last)
        nommage.noms[ajoutee] = "Nadia"
        try EcranInvisible(QuiParle(nommage) { _ in }).cliquer("Annuler la voix ajoutée")

        #expect(essai.lecture().transcription == depart && !essai.lecture().depassee)
        #expect(!nommage.peutRevenir && nommage.pistesOuCorrigerSePerd == [.moi])
        #expect(!EcranInvisible(QuiParle(nommage) { _ in }).noms(.button).contains("Annuler la voix ajoutée"))
        nommage.remettre()
        // La voix 4 n'a pas bougé. « Nadia » part avec la voix ajoutée.
        #expect(essai.reunion.noms == [0: "Antoine", 4: "Karine"])
    }

    @Test("Deux clics, un de chaque côté : chaque retour défait le dernier", arguments: [[Piste.moi, .autres], [.autres, .moi]])
    func deuxRetours(ordre: [Piste]) async throws {
        let essai = Essai(de: mixte)
        for piste in Piste.allCases { try retoucher(essai, piste, .texte) }
        let depart = try #require(essai.lecture().transcription), nommage = essai.nommage()
        await nommage.ajouterUneVoix(ordre[0])
        let milieu = try #require(essai.lecture().transcription)
        await nommage.ajouterUneVoix(ordre[1])
        #expect(try #require(essai.lecture().transcription) != milieu && !nommage.peutAjouter)
        nommage.revenirEnArriere()
        #expect(essai.lecture().transcription == milieu && nommage.peutRevenir)
        nommage.revenirEnArriere()
        #expect(essai.lecture().transcription == depart && !nommage.peutRevenir)
    }

    @Test("La voix ajoutée ne s'annule plus une fois la feuille fermée puis rouverte, ou les noms enregistrés")
    func plusRienAAnnuler() async {
        let essai = Essai(), nommage = essai.nommage()
        func propose() -> Bool { EcranInvisible(QuiParle(nommage) { _ in }).noms(.button).contains("Annuler la voix ajoutée") }
        await nommage.ajouterUneVoix(.autres)
        #expect(propose())
        nommage.remettre()
        #expect(!essai.nommage().peutRevenir && essai.lecture().transcription?.variante == 1)
        // La feuille reste ouverte quand les extraits n'ont pas pu être supprimés.
        essai.rangement.refuserDeSupprimer(.extraits)
        #expect(!nommage.enregistrer() && !propose())
    }

    @Test("Un compte rendu écrit entre le clic et le retour reste dépassé")
    func compteRenduEcritEntreTemps() async throws {
        let essai = Essai(), nommage = essai.nommage()
        await nommage.ajouterUneVoix(.autres)
        try essai.rangement.enregistrer(version2, pour: Essai.id)
        essai.catalogue.relire(Essai.id)
        nommage.revenirEnArriere()
        #expect(essai.lecture().compteRendu?.version == 2 && essai.lecture().depassee)
    }

    // MARK: Cinq personnes

    private typealias Phrase = (qui: String, debut: Double, fin: Double)
    private typealias Decoupage = [(voix: Int, debut: Double, fin: Double)]

    /// La première minute d'une réunion d'essai : ce que chacun a dit, puis les trois découpages du vrai calcul des voix, à la seconde.
    /// Le premier confond Inès et Léa. Le deuxième trouve Inès. Le troisième coupe Léa, qui parle avant Inès.
    private static let phrases: [Phrase] = [
        ("Bruno", 1, 8), ("Léa", 9, 11), ("Samir", 12, 14), ("Bruno", 16, 21), ("Léa", 22, 29), ("Victor", 29, 35), ("Samir", 36, 38),
        ("Léa", 39, 44), ("Inès", 45, 50), ("Bruno", 51, 53),
    ]
    private static let decoupages: [Decoupage] = [
        [(1, 1, 8), (2, 8, 11), (1, 12, 21), (2, 22, 29), (3, 29, 38), (2, 39, 50), (1, 51, 53)],
        [(1, 1, 8), (2, 8, 11), (1, 12, 21), (2, 22, 29), (3, 29, 38), (2, 39, 44), (5, 44, 50), (1, 51, 53)],
        [(1, 1, 8), (5, 8, 11), (1, 12, 21), (2, 22, 29), (3, 29, 38), (2, 39, 44), (6, 44, 50), (1, 51, 53)],
    ]

    private func aCinq() -> Essai { autourDUneTable(Self.phrases, Self.decoupages) }

    private func autourDUneTable(_ phrases: [Phrase], _ decoupages: [Decoupage]) -> Essai {
        Essai(de: Exemples.contenuDeTable) {
            let separation = Separation(
                variantes: VoixSeparees.vide.variantes,
                micro: decoupages.map { d in Variante(tours: d.map { Tour(voix: $0.voix, $0.debut, $0.fin) }, extraits: [:]) })
            let mots = phrases.map { Mot($0.qui, $0.debut, $0.fin) }
            $0.separation = separation
            $0.mots = MotsTranscrits(moi: PisteTranscrite(mots: mots, paroles: []), autres: .vide)
            $0.transcription = FauxAssembleur().changer(
                Transcription(repliques: phrases.enumerated().map { rang, p in
                    Replique(numero: rang + 1, piste: .moi, voix: 0, debut: p.debut, fin: p.fin, texte: p.qui)
                }), .moi, variante: 0, $0.mots!, separation, vocabulaire: [])
        }
    }

    /// Qui parle le plus sous chaque numéro.
    private func quiParle(_ t: Transcription) -> [Int: String] {
        Dictionary(grouping: t.repliques, by: \.voix).mapValues { siennes in
            var durees: [String: Double] = [:]
            for r in siennes { durees[r.texte, default: 0] += r.fin - r.debut }
            return durees.max { ($0.value, $0.key) < ($1.value, $1.key) }!.key
        }
    }

    @Test("Cinq personnes : un nom écrit entre deux « Il manque quelqu'un » reste sur la même personne, ou disparaît")
    func unNomNeChangePasDePersonne() async throws {
        let essai = aCinq()
        for clic in 1...2 {
            let saisie = essai.nommage(), qui = quiParle(try #require(essai.lecture().transcription))
            for voix in saisie.voix where saisie.noms[voix.id] == nil { saisie.noms[voix.id] = qui[voix.id] }
            saisie.remettre()
            await essai.nommage().ajouterUneVoix(.moi)
            let t = try #require(essai.lecture().transcription), apres = quiParle(t)
            #expect(t.varianteMicro == clic)
            for (voix, personne) in apres { #expect(essai.reunion.noms[voix] ?? personne == personne, "clic \(clic), voix \(voix)") }
        }
        // Tous ceux qui avaient une voix à eux l'ont gardée, avec leur nom.
        #expect(Set(essai.lecture().participants) == ["Bruno", "Léa", "Victor", "Inès", "Personne 5"])
    }

    @Test("Annuler la voix ajoutée garde les noms des voix qui n'ont pas bougé, sans quitter la page. Les autres retrouvent le leur")
    func annulerGardeLesNoms() async throws {
        let nommage = aCinq().nommage()
        nommage.noms[2] = "Inès"
        await nommage.ajouterUneVoix(.moi)
        await nommage.ajouterUneVoix(.moi)
        nommage.confirmerLeNombre()
        #expect(nommage.voix.map(\.id) == [1, 2, 3, 4, 5])
        nommage.noms.merge([1: "Bruno", 2: "Léa", 3: "Victor", 4: "Inès", 5: "Léa"]) { $1 }
        func annuler() throws { try EcranInvisible(QuiParle(nommage) { _ in }).cliquer("Annuler la voix ajoutée") }
        // La voix 5 avait pris à Léa un septième de ses paroles.
        try annuler()
        #expect(nommage.voix.map(\.id) == [1, 2, 3, 4] && nommage.etape == .noms)
        #expect(nommage.nomsRetenus == [0: "Antoine", 1: "Bruno", 2: "Inès", 3: "Victor", 4: "Inès"])
        nommage.noms[2] = "Léa"
        // Sans la voix 4, les paroles d'Inès et de Léa sont de nouveau sous la voix 2.
        try annuler()
        #expect(nommage.voix.map(\.id) == [1, 2, 3] && !nommage.peutRevenir)
        #expect(nommage.nomsRetenus == [0: "Antoine", 1: "Bruno", 2: "Inès", 3: "Victor"])
    }

    @Test("En annulant, quelques mots passés d'une voix à l'autre ne font pas perdre leurs noms. Une phrase entière, si", arguments: [1.0, 4])
    func motsPassesDUneVoixALAutre(secondes: Double) async {
        // Le deuxième découpage distingue Nadia de Karim, et donne à Léa les derniers mots de Bruno.
        let fin = 80 + secondes
        let nommage = autourDUneTable(
            [("Bruno", 0, 20), ("Léa", 25, 45), ("Karim", 50, 60), ("Nadia", 65, 75), ("Bruno", 80, fin)],
            [
                [(1, 0, 20), (2, 25, 45), (3, 50, 75), (1, 80, fin)],
                [(1, 0, 20), (2, 25, 45), (3, 50, 60), (4, 65, 75), (2, 80, fin)],
            ]).nommage()
        await nommage.ajouterUneVoix(.moi)
        nommage.noms.merge([1: "Bruno", 2: "Léa", 3: "Karim", 4: "Nadia"]) { $1 }
        nommage.revenirEnArriere()
        #expect(nommage.voix.map(\.id) == [1, 2, 3])
        #expect(nommage.nomsRetenus == (secondes == 1 ? [0: "Antoine", 1: "Bruno", 2: "Léa"] : [0: "Antoine"]))
    }

    @Test("Cinq personnes : une tâche écrite avant un autre « Il manque quelqu'un » n'est jamais donnée à quelqu'un d'autre")
    func uneTacheNeChangePasDePersonne() async throws {
        let essai = aCinq()
        await essai.nommage().ajouterUneVoix(.moi)
        // Une tâche par voix, écrite avant qu'aucune ait un nom.
        let qui = quiParle(try #require(essai.lecture().transcription))
        try essai.rangement.enregistrer(
            CompteRendu(
                version: 1, modele: "equipe", revision: 2, creeLe: Exemples.jour, resume: "", sujets: [], decisions: [], questions: [],
                taches: qui.map { Tache(action: $0.value, responsable: .voix($0.key), echeance: nil, preuves: []) }), pour: essai.id)
        essai.catalogue.relire(essai.id)

        let nommage = essai.nommage()
        await nommage.ajouterUneVoix(.moi)
        let apres = quiParle(try #require(essai.lecture().transcription))
        for voix in nommage.voix { nommage.noms[voix.id] = apres[voix.id] }
        #expect(nommage.enregistrer())
        let lecture = essai.lecture(), taches = try #require(lecture.compteRendu?.taches)
        #expect(taches.count == 4)
        for t in taches { #expect(lecture.etiquettes.nom(t.responsable) == t.action) }
    }

    @Test("L'extrait d'une voix du micro vient de la piste du micro")
    func extraitsDuMicro() throws {
        let essai = Essai(de: Exemples.contenuDeTable), dossier = essai.rangement.dossier(essai.id)
        let passage = try #require(Exemples.separationDeTable.micro?[0].extraits[2])
        try Disque.ecrire(Data([0]), dossier.url(.extrait(.moi, passage)))
        defer { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
        #expect(essai.nommage().voix.map(\.extrait) == [nil, dossier.url(.extrait(.moi, passage)), nil])
    }

    @Test("La phrase accompagne le bon extrait, même quand sa voix a déjà parlé", arguments: [true, false])
    func extraitPlusTardif(correspond: Bool) throws {
        let passage = correspond ? Intervalle(110, 117) : Intervalle(250, 258)
        let essai = Essai {
            let variante = Variante(tours: Exemples.separation.variantes[0].tours, extraits: [1: passage])
            $0.separation = Separation(variantes: [variante])
        }
        let dossier = essai.rangement.dossier(Essai.id)
        try Disque.ecrire(Data([0]), dossier.url(.extrait(.autres, passage)))
        defer { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
        let voix = try #require(essai.nommage().voix.first { $0.id == 1 })
        #expect((voix.extrait != nil) == correspond)
        if correspond { #expect(voix.phrase == Exemples.transcription.repliques.first { $0.numero == 7 }?.texte) }
    }

    @Test("L'extrait vient du regroupement affiché, et la phrase est celle de la voix")
    func extraits() throws {
        let essai = Essai()
        let dossier = essai.rangement.dossier(Essai.id), passage = try #require(Exemples.separation.variantes[0].extraits[1])
        try Disque.ecrire(Data([0]), dossier.url(.extrait(.autres, passage)))
        defer { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
        let voix = essai.nommage().voix
        #expect(voix[0].extrait == dossier.url(.extrait(.autres, passage)))
        #expect(voix[0].phrase == "Le site est presque prêt. Il reste le formulaire de livraison.")
        #expect(voix[1].extrait == nil)
    }
}

// Les tests du retour portent sur un choix déjà appliqué.
private extension Nommage {
    func ajouterUneVoix(_ piste: Piste) async {
        await preparerApercu(piste)
        appliquerApercu()
    }
}
