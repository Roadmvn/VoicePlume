import AppKit
import Apparence
import Doublures
import EcransFiche
import Foundation
import Noyau
import SwiftUI

/// Partie droite de la fenêtre principale, à sa taille normale, puis la plus étroite possible : fenêtre de 900, liste de 340.
private let grande = CGSize(width: 820, height: 720)
private let petite = CGSize(width: 560, height: 600)

typealias Contenu = RangementEnMemoire.Contenu

/// Ce qui est fait de chaque état : une image, ou la lecture de ses textes par les essais.
@MainActor var dessin: (_ nom: String, _ taille: CGSize?, _ vue: () -> AnyView) throws -> Void = { _, _, _ in }

private func dessiner(_ nom: String, _ taille: CGSize? = nil, _ vue: () -> some View) throws {
    try dessin(nom, taille) { AnyView(vue()) }
}

private let aDistance: Contenu = {
    var c = Contenu(Exemples.prete)
    c.transcription = Exemples.transcription
    c.comptesRendus = [1: Exemples.compteRendu]
    c.mots = Exemples.mots
    c.separation = Exemples.separation
    c.controle = Exemples.controle
    c.notes = "Relancer Karim sur le certificat.\nDemander à Sophie le devis de la campagne avant vendredi."
    return c
}()

/// Quatre personnes autour du Mac.
private let aQuatre: Contenu = {
    var c = Exemples.contenuDeTable
    c.transcription = FauxAssembleur().changer(
        Exemples.transcriptionDeTable, .moi, variante: 1, Exemples.motsDeTable, Exemples.separationDeTable, vocabulaire: [])
    return c
}()

/// Trois personnes, le compte des voix n'est pas encore confirmé.
private let aTrois: Contenu = {
    var c = Exemples.contenuDeTable
    c.reunion.noms = [0: "Antoine"]
    return c
}()

/// Vingt-quatre prises de parole autour d'une table, dans un seul passage à relire. `confiances` se répètent.
private func peuSure(_ c: inout Contenu, confiances: [Float]) {
    let dites = c.transcription!.repliques
    c.transcription = Transcription(repliques: (0..<24).map { rang in
        let r = dites[rang % dites.count], debut = r.debut + 40 * Double(rang / dites.count)
        return Replique(
            numero: rang + 1, piste: .moi, voix: r.voix, debut: debut, fin: debut + r.fin - r.debut, texte: r.texte,
            confiance: confiances[rang % confiances.count])
    })
    c.controle = Controle(parole: 900, aRelire: [.init(.moi, Intervalle(0, 200), .peuSur)], pistesVides: [.autres], voix: 4)
    c.son = true
}

/// Une réunion à distance où deux personnes partagent le micro. Chaque piste peut distinguer une voix de plus.
let mixte: Contenu = {
    func micro(_ voix: [Int]) -> Variante {
        let passages = [Intervalle(0.4, 7.7), Intervalle(15.1, 27.3), Intervalle(211, 217), Intervalle(378, 388)]
        return Variante(
            tours: zip(voix, passages).map { Tour(voix: $0, $1.debut, $1.fin) }, extraits: Dictionary(zip(voix, passages)) { $1 })
    }
    var c = aDistance
    let separation = Separation(variantes: Exemples.separation.variantes, micro: [micro([1, 1, 2, 2]), micro([1, 3, 2, 2])])
    c.separation = separation
    func piste(_ piste: Piste) -> PisteTranscrite {
        let siennes = Exemples.transcription.repliques.filter { $0.piste == piste }
        return PisteTranscrite(mots: siennes.map { Mot($0.texte, $0.debut, $0.fin) }, paroles: siennes.map { Intervalle($0.debut, $0.fin) })
    }
    let mots = MotsTranscrits(moi: piste(.moi), autres: piste(.autres))
    c.mots = mots
    c.transcription = FauxAssembleur().changer(Exemples.transcription, .moi, variante: 0, mots, separation, vocabulaire: [])
    c.comptesRendus = [:]
    c.reunion.noms = [0: "Antoine"]
    return c
}()

private func contexte(
    de depart: Contenu = aDistance, visio: Bool = false, atelier: FauxAtelier = FauxAtelier(),
    _ changer: (inout Contenu) -> Void = { _ in }
) -> Contexte {
    var c = depart
    changer(&c)
    var reglages = Reglages()
    reglages.nom = "Antoine"
    return .exemple(
        seance: FausseSeance(visioEnCours: visio), atelier: atelier, rangement: RangementEnMemoire([c], reglages: reglages))
}

private func fiche(_ c: Contexte, _ onglet: Onglet = .resume, _ preparer: (Lecture) -> Void = { _ in }) -> some View {
    c.aiguillage.onglet = onglet
    let lecture = Lecture(c, reunion: c.catalogue.reunions[0].id)!
    lecture.charger()
    preparer(lecture)
    return Fiche(lecture)
}

/// À effacer une fois les états montrés.
private var dossiersPoses: [URL] = []

/// Petits fichiers muets : assez pour que les boutons d'écoute s'affichent.
private func poserLesSons(_ c: Contexte) {
    let id = c.catalogue.reunions[0].id
    let dossier = c.rangement.dossier(id)
    dossiersPoses.append(dossier.url.deletingLastPathComponent())
    let extraits = Piste.allCases.flatMap { piste in
        ((try? c.rangement.separation(id))?.variantes(piste) ?? []).flatMap(\.extraits.values)
            .map { DossierReunion.Fichier.extrait(piste, $0) }
    }
    for fichier in extraits + [.prepare(.moi), .prepare(.autres)] { try? Disque.ecrire(Data([0]), dossier.url(fichier)) }
}

private func preparation(_ activite: EtatPreparation.Activite, _ etape: EtapePreparation = .rediger) -> FauxAtelier {
    FauxAtelier([Exemples.prete.id: EtatPreparation(etape: etape, activite: activite)])
}

/// Textes longs, voix sans nom et noms à rallonge.
private func longue(_ c: inout Contenu) {
    c.reunion.titre = "Point trimestriel sur l'ouverture de l'espace client, la refonte du site public et la reprise des anciennes factures"
    c.reunion.noms = [0: "Antoine Martin-Delacourt", 1: "Karim Benali", 2: "Marie-Sophie de Villeneuve"]
    c.comptesRendus[1]!.resume = String(
        repeating: "L'équipe prépare l'ouverture de l'espace client et revoit le calendrier avec ⟦2⟧ et ⟦3⟧. ", count: 6)
    let suite = "⟦1⟧ garde le formulaire actuel jusqu'à la fin des essais, puis le remplace par la version simplifiée dès que les "
        + "trois clients pilotes ont donné leur accord écrit."
    c.comptesRendus[1]!.decisions = (0..<9).map { rang -> Ligne in
        let preuves: [Double] = rang == 3 ? [110, 211, 302, 378] : [Double(rang) * 40 + 38]
        return Ligne(texte: "Décision \(rang + 1) : \(suite)", preuves: preuves, aVerifier: rang % 4 == 1)
    }
    c.comptesRendus[1]!.taches = (0..<7).map {
        Tache(
            action: "Préparer avec ⟦2⟧ la liste complète des clients qui n'ont pas encore reçu leur accès, puis la relire ensemble",
            responsable: $0 % 2 == 0 ? .voix(2) : .nonPrecise,
            echeance: "avant la réunion de lancement, au plus tard le vendredi 20 novembre en fin de journée", preuves: [110],
            aVerifier: $0 == 2)
    }
}

/// Quinze cents prises de parole de longueurs inégales : l'heure ouverte est loin du début.
private func tresLongue(_ c: inout Contenu) {
    let phrase = "On garde le formulaire actuel jusqu'à la fin des essais, puis on passe à la version simplifiée. "
    c.transcription = Transcription(
        repliques: (0..<1500).map {
            Replique(
                numero: $0 + 1, piste: $0 % 4 == 0 ? .moi : .autres, voix: $0 % 4, debut: Double($0) * 4, fin: Double($0) * 4 + 3.9,
                texte: "Parole \($0 + 1). " + String(repeating: phrase, count: $0 % 5))
        })
}

/// Tous les signalements d'une transcription difficile.
private func difficile(_ c: inout Contenu) {
    c.son = true
    c.reunion.noms = [0: "Antoine"]
    c.reunion.controle = Controle(
        parole: 320,
        aRelire: [
            .init(.autres, Intervalle(38, 49), .peuSur), .init(.autres, Intervalle(50, 51), .voixMelees),
            .init(.autres, Intervalle(80, 96), .sansTexte),
        ])
    let debut = Exemples.jour
    c.reunion.incidents = [
        Incident(.micro(nom: "Casque"), debut: debut + 30, position: 30),
        Incident(.veille, debut: debut + 420, fin: debut + 900, position: 100),
        Incident(.rappel, debut: debut + 960, position: 200),
        Incident(.pisteMuette(.autres), debut: debut + 1010, fin: debut + 1500, position: 210),
        // Une ancienne version notait un silence de 12 secondes : il ne s'affiche pas.
        Incident(.pisteMuette(.autres), debut: debut + 1510, fin: debut + 1522, position: 212),
        Incident(.microAbsent, debut: debut + 1560, fin: debut + 1575, position: 213),
        Incident(.autreVisio, debut: debut + 1600, position: 214),
        Incident(.coupure, debut: debut + 1700, position: 400),
    ]
}

/// Tient l'état « en cours d'écoute » sans ouvrir la sortie du Mac.
nonisolated final class SonMuet: LecteurDeSon.Son {
    let duration: TimeInterval = 60
    var currentTime: TimeInterval = 0
    func play() -> Bool { true }
    func stop() {}
}

private func oublierLesSons() {
    for dossier in dossiersPoses { try? FileManager.default.removeItem(at: dossier) }
}

func images() throws {
    defer { oublierLesSons() }
    try imagesDuResume()
    try imagesDesTaches()
    try imagesDeTranscription()
    try imagesDesNotes()
    try imagesDesVoix()
    try imagesDeTable()
    try dessiner("21-export") { OptionsExport(choix: ChoixExport(contexte().catalogue.presences[Exemples.prete.id]!, detaille: true)) }
    try dessiner("21-export-taches") {
        OptionsExport(choix: ChoixExport(contexte().catalogue.presences[Exemples.prete.id]!, partie: .taches))
    }
    try dessiner("21-export-transcription") {
        OptionsExport(choix: ChoixExport(contexte().catalogue.presences[Exemples.prete.id]!, partie: .transcription))
    }
}

private func imagesDuResume() throws {
    try dessiner("13-brouillon", grande) { fiche(contexte()) }
    try dessiner("13-brouillon-petite", petite) { fiche(contexte()) }
    try dessiner("13-brouillon-avec-son", grande) { fiche(contexte { $0.son = true }) }
    // Le dernier sujet n'a pas d'heure : sa marge reste vide.
    func detaillee(_ c: inout Contenu) {
        c.comptesRendus[1]!.sujets.append(Sujet(titre: "Suite", texte: "Le prochain point aura lieu après l'ouverture."))
    }
    try dessiner("13-detaillee", grande) { fiche(contexte(detaillee)) { $0.detaille = true } }
    try dessiner("13-detaillee-correction", petite) {
        fiche(contexte(detaillee)) {
            $0.detaille = true
            $0.commencerLaCorrection()
        }
    }
    try dessiner("13-ecriture-refusee", petite) {
        let c = contexte { $0.son = true }
        return fiche(c) { _ in c.catalogue.signaler(.disquePlein) }
    }
    try dessiner("13-relu", grande) { fiche(contexte { $0.comptesRendus[1]!.reluLe = Exemples.jour + 4500 }) }
    try dessiner("13-modele-projet", grande) {
        fiche(
            contexte {
                var c = CompteRendu(
                    version: 2, modele: "projet", revision: 1, creeLe: Exemples.jour + 7200, resume: Exemples.compteRendu.resume,
                    sujets: Exemples.compteRendu.sujets, decisions: Exemples.compteRendu.decisions,
                    questions: [], taches: Exemples.compteRendu.taches)
                c.decisions.append(Ligne(texte: "La page d'accueil garde son texte actuel.", preuves: [], manuelle: true))
                c.decisions[1].aVerifier = true
                $0.comptesRendus[2] = c
                $0.reunion.versionVoulue = 2
            })
    }
    try dessiner("13-correction", grande) { fiche(contexte()) { $0.commencerLaCorrection() } }
    try dessiner("13-correction-disque-plein", petite) {
        let c = contexte()
        return fiche(c) {
            $0.commencerLaCorrection()
            c.catalogue.signaler(.disquePlein)
        }
    }
    try dessiner("13-depassee", grande) { fiche(contexte { $0.reunion.revision = 2 }) }
    try dessiner("13-nouvelle-redaction", grande) {
        fiche(contexte(atelier: preparation(.enCours(part: 0.3, resteSecondes: nil))) { $0.reunion.versionVoulue = 2 })
    }
    try dessiner("13-redaction-echouee", grande) {
        fiche(contexte(atelier: preparation(.arretee(.interrompu))) { $0.reunion.versionVoulue = 2 })
    }
    try dessiner("13-longue", grande) { fiche(contexte(longue)) }
    try dessiner("13-longue-petite", petite) { fiche(contexte(longue)) }
    try dessiner("13-rien-releve", petite) {
        fiche(
            contexte {
                $0.comptesRendus[1]!.resume = ""
                $0.comptesRendus[1]!.decisions = []
                $0.comptesRendus[1]!.questions = []
                $0.comptesRendus[1]!.taches = []
            })
    }
    try dessiner("13-sans-compte-rendu", petite) {
        fiche(
            contexte {
                $0.comptesRendus = [:]
                $0.reunion.versionVoulue = 0
            })
    }
    try dessiner("13-attente-memoire", petite) {
        fiche(contexte(atelier: preparation(.enAttente(.memoire))) { $0.comptesRendus = [:] })
    }
    try dessiner("13-attente-visio", petite) { fiche(contexte(atelier: preparation(.enAttente(.visio))) { $0.comptesRendus = [:] }) }
    try dessiner("13-trop-courte", petite) {
        fiche(
            contexte {
                $0.comptesRendus = [:]
                $0.reunion.versionVoulue = 0
                $0.controle = Controle(parole: 20)
            })
    }
    try dessiner("13-sans-transcription", petite) { fiche(contexte { $0.transcription = nil }) }
}

private func imagesDesTaches() throws {
    try dessiner("14-taches", grande) {
        fiche(
            contexte {
                $0.comptesRendus[1]!.taches += [
                    Tache(action: "Appeler les trois clients pilotes", responsable: .voix(1), echeance: nil, preuves: [378]),
                    Tache(
                        action: "Relire le guide de prise en main", responsable: .nom("Paul"), echeance: "lundi", preuves: [],
                        manuelle: true),
                ]
            }, .taches)
    }
    try dessiner("14-taches-longues-petite", petite) { fiche(contexte(longue), .taches) }
    try dessiner("14-correction", petite) {
        fiche(contexte { $0.comptesRendus[1]!.taches[1].responsable = .nom("Paul") }, .taches) { $0.commencerLaCorrection() }
    }
    try dessiner("14-aucune", petite) { fiche(contexte { $0.comptesRendus[1]!.taches = [] }, .taches) }
    try dessiner("14-attente-visio", petite) {
        fiche(contexte(atelier: preparation(.enAttente(.visio))) { $0.comptesRendus = [:] }, .taches)
    }
    try dessiner("14-attente-memoire-critique", petite) {
        let atelier = preparation(.enAttente(.memoire))
        atelier.memoire = .critique
        return fiche(contexte(atelier: atelier) { $0.comptesRendus = [:] }, .taches)
    }
    try dessiner("14-en-cours", petite) {
        fiche(contexte(atelier: preparation(.enCours(part: 0.2, resteSecondes: nil))) { $0.comptesRendus = [:] }, .taches)
    }
}

private func imagesDeTranscription() throws {
    try dessiner("15-transcription", grande) {
        fiche(contexte { $0.reunion.sonSupprimeLe = Exemples.jour + 3420 }, .transcription)
    }
    try dessiner("15-passage-ouvert", grande) {
        let c = contexte { $0.son = true }
        poserLesSons(c)
        return fiche(c) { $0.ouvrir(378) }
    }
    try dessiner("15-difficile", CGSize(width: 820, height: 1150)) {
        let c = contexte(difficile)
        poserLesSons(c)
        return fiche(c, .transcription) { $0.avecEchos = true }
    }
    try dessiner("15-difficile-petite", petite) { fiche(contexte(difficile), .transcription) }
    // La parole de 00:38, peu sûre, vient d'être corrigée : elle n'est plus signalée et s'écoute toujours.
    try dessiner("15-difficile-correction", grande) {
        let c = contexte(difficile)
        poserLesSons(c)
        return fiche(c, .transcription) {
            $0.commencerLaCorrection()
            $0.corriger(replique: 4, "Le site est prêt. Il reste le formulaire de livraison.")
        }
    }
    try dessiner("15-correction", grande) { fiche(contexte(), .transcription) { $0.commencerLaCorrection() } }
    try dessiner("15-correction-voix-sans-nom", petite) {
        fiche(contexte { $0.reunion.noms = [0: "Antoine"] }, .transcription) { $0.commencerLaCorrection() }
    }
    try dessiner("15-heure-et-demie", grande) { fiche(contexte(tresLongue)) { $0.ouvrir(4321) } }
    try dessiner("15-visio-en-cours", petite) {
        let c = contexte(visio: true) { $0.son = true }
        poserLesSons(c)
        return fiche(c) { $0.ouvrir(38) }
    }
    try dessiner("15-visio-non-recue", petite) {
        fiche(
            contexte {
                $0.son = true
                $0.controle = Controle(parole: 100, pistesVides: [.autres])
                $0.transcription = Transcription(repliques: Exemples.transcription.repliques.filter { $0.voix == 0 && !$0.echo })
            }, .transcription)
    }
    try dessiner("15-ancienne-sans-son-du-mac", petite) {
        fiche(
            contexte {
                $0.reunion.visio = nil
                $0.controle = Controle(parole: 100, pistesVides: [.autres])
                $0.transcription = Transcription(repliques: Exemples.transcription.repliques.filter { $0.voix == 0 && !$0.echo })
                $0.reunion.incidents = [
                    Incident(.pisteMuette(.autres), debut: Exemples.jour + 60, fin: Exemples.jour + 900, position: 10),
                ]
            }, .transcription)
    }
    try dessiner("15-en-cours", petite) {
        fiche(
            contexte(atelier: preparation(.enCours(part: 0.4, resteSecondes: 120), .separer)) {
                $0.comptesRendus = [:]
                $0.transcription = nil
            }, .transcription)
    }
    try dessiner("15-preparation-arretee", petite) {
        fiche(
            contexte(atelier: preparation(.arretee(.interrompu), .transcrire)) {
                $0.comptesRendus = [:]
                $0.transcription = nil
            }, .transcription)
    }
    try dessiner("15-aucune-parole", petite) {
        fiche(
            contexte {
                ($0.transcription, $0.comptesRendus, $0.reunion.versionVoulue) = (Transcription(repliques: []), [:], 0)
                $0.son = true
            }, .transcription)
    }
    try dessiner("15-supprimee", petite) { fiche(contexte { $0.transcription = nil }, .transcription) }
    try dessiner("15-mot-remplace") { DetailDesRemplacements(replique: Exemples.transcription.repliques[2]) { _ in } }
    try dessiner("15-mot-sans-place") {
        DetailDesRemplacements(
            replique: Replique(
                numero: 1, piste: .moi, voix: 0, debut: 0, fin: 4, texte: "Tilverne attend le devis de Tilverne.",
                remplacements: [Remplacement(origine: "tilver ne", mot: "Tilverne")])) { _ in }
    }
    try dessiner("15-vocabulaire") { AjoutAuVocabulaire(contexte().catalogue) {} }
}

private func imagesDesNotes() throws {
    try dessiner("16-notes", grande) { fiche(contexte(), .notes) }
    try dessiner("16-notes-vides", petite) { fiche(contexte { $0.notes = "" }, .notes) }
    try dessiner("16-notes-disque-plein", petite) {
        let c = contexte()
        return fiche(c, .notes) { _ in c.catalogue.signaler(.disquePlein) }
    }
}

private func feuille(_ c: Contexte, _ preparer: (Nommage) -> Void = { _ in }) -> some View {
    let n = Nommage(c, reunion: c.catalogue.reunions[0].id, lecteur: LecteurDeSon { _ in SonMuet() })!
    preparer(n)
    return QuiParle(n) { _ in }
}

private func avecSons(
    _ depart: Contenu = aDistance, visio: Bool = false, _ changer: (inout Contenu) -> Void = { $0.reunion.noms = [0: "Antoine"] }
) -> Contexte {
    let c = contexte(de: depart, visio: visio, changer)
    poserLesSons(c)
    return c
}

/// « Il manque quelqu'un » a trouvé une voix : la feuille permet de revenir en arrière. La recherche se fait hors du fil principal :
/// seul le programme de dessin, qui tient la boucle d'événements, peut l'attendre.
func imagesDuRetour() throws {
    defer { oublierLesSons() }
    func ajouter(_ n: Nommage, _ piste: Piste, appliquer: Bool = true) {
        Task { await n.preparerApercu(piste) }
        let limite = Date.now + 10
        while n.apercu == nil, n.souci == nil, Date.now < limite { RunLoop.main.run(until: .now + 0.01) }
        precondition(n.apercu != nil, n.souci ?? "Aperçu introuvable")
        if appliquer { n.appliquerApercu() }
    }
    try dessiner("17-apercu") { feuille(avecSons(aTrois)) { ajouter($0, .moi, appliquer: false) } }
    try dessiner("17-retour-nombre") { feuille(avecSons(aTrois)) { ajouter($0, .moi) } }
    try dessiner("17-retour-deux-pistes") { feuille(avecSons(mixte)) { ajouter($0, .autres) } }
    try dessiner("17-retour-noms") {
        feuille(avecSons(aTrois)) {
            ajouter($0, .moi)
            $0.confirmerLeNombre()
            $0.noms[1] = "Karim"
        }
    }
}

private func imagesDesVoix() throws {
    try dessiner("17-nombre") { feuille(avecSons()) }
    try dessiner("17-nombre-apres-corrections") {
        feuille(avecSons { $0.reunion.noms = [0: "Antoine"]; $0.transcription!.repliques[3].corriger("Le site est prêt.") })
    }
    try dessiner("17-noms") {
        feuille(avecSons()) {
            $0.confirmerLeNombre()
            $0.noms[1] = "Karim"
        }
    }
    try dessiner("17-ecoute") {
        let c = avecSons()
        return feuille(c) {
            $0.confirmerLeNombre()
            $0.lecteur.basculer(LecteurDeSon.Extrait(url: $0.voix[1].extrait!))
        }
    }
    try dessiner("17-regroupement-visio") {
        feuille(avecSons(visio: true)) {
            $0.confirmerLeNombre()
            $0.noms[1] = "Sophie"
            $0.noms[3] = "sophie"
        }
    }
    try dessiner("17-extraits-supprimes") {
        feuille(contexte { ($0.mots, $0.separation, $0.reunion.nomsReglesLe) = (nil, nil, Exemples.jour) })
    }
    try dessiner("17-nombreuses") {
        feuille(
            contexte {
                ($0.mots, $0.separation, $0.reunion.nomsReglesLe) = (nil, nil, Exemples.jour)
                $0.transcription = Transcription(
                    repliques: (1...9).map {
                        Replique(
                            numero: $0, piste: .autres, voix: $0, debut: Double($0) * 10, fin: Double($0) * 10 + 8,
                            texte: "Je prends la suite du dossier et je vous envoie le point complet demain matin.")
                    })
            })
    }
    try dessiner("17-disque-plein") {
        let c = avecSons()
        return feuille(c) {
            $0.confirmerLeNombre()
            (c.rangement as? RangementEnMemoire)?.simulerDisquePlein(true)
            _ = $0.enregistrer()
        }
    }
    try dessiner("17-extraits-refuses") {
        let c = avecSons()
        return feuille(c) {
            $0.confirmerLeNombre()
            (c.rangement as? RangementEnMemoire)?.refuserDeSupprimer(.extraits)
            _ = $0.enregistrer()
        }
    }
    try dessiner("17-seul") {
        feuille(contexte { $0.transcription = Transcription(repliques: [Exemples.transcription.repliques[0]]) })
    }
}

/// Autour d'une table, puis dans une pièce avec des personnes à distance.
private func imagesDeTable() throws {
    /// Une seule voix trouvée au micro. Le découpage suivant en distingue deux.
    func seule(_ c: inout Contenu) {
        let micro = Exemples.separationDeTable.micro!
        c.separation = Separation(
            variantes: Exemples.separationDeTable.variantes,
            micro: [Variante(tours: micro[0].tours.map { Tour(voix: 1, $0.debut, $0.fin) }, extraits: [:])] + micro)
        c.transcription = FauxAssembleur().changer(
            Exemples.transcriptionDeTable, .moi, variante: 0, Exemples.motsDeTable, c.separation!, vocabulaire: [])
        c.reunion.noms = [:]
        c.reunion.nomsReglesLe = nil
        c.reunion.participantsPrevus = 2
        c.comptesRendus = [:]
        c.controle = Controle(parole: 900, pistesVides: [.autres], voix: 1)
    }
    /// Aucun autre découpage : rien à chercher.
    func seuleSansSuite(_ c: inout Contenu) {
        seule(&c)
        c.separation = Separation(variantes: Exemples.separationDeTable.variantes, micro: Array(c.separation!.micro!.prefix(1)))
    }
    try dessiner("15-table", grande) { fiche(contexte(de: aQuatre), .transcription) }
    try dessiner("15-table-peu-sure", grande) { fiche(avecSons(aQuatre) { peuSure(&$0, confiances: [0.99, 0.97, 0.62, 0.95, 0.71, 0.98]) }, .transcription) }
    try dessiner("15-table-son-difficile", CGSize(width: 820, height: 1150)) {
        fiche(avecSons(aQuatre) { peuSure(&$0, confiances: [0.88, 0.81, 0.55, 0.9, 0.62, 0.96]) }, .transcription)
    }
    try dessiner("15-table-son-difficile-petite", petite) {
        fiche(avecSons(aQuatre) { peuSure(&$0, confiances: [0.88, 0.81, 0.55, 0.9, 0.62, 0.96]) }, .transcription)
    }
    try dessiner("15-table-son-difficile-correction", grande) {
        fiche(avecSons(aQuatre) { peuSure(&$0, confiances: [0.88, 0.81, 0.55, 0.9, 0.62, 0.96]) }, .transcription) { $0.commencerLaCorrection() }
    }
    try dessiner("15-table-nommee", petite) {
        fiche(
            contexte(de: aQuatre) {
                $0.reunion.noms = [0: "Antoine", 1: "Antoine", 2: "Karim", 3: "Sophie", 4: "Luc"]
                $0.reunion.nomsReglesLe = Exemples.jour
            }, .transcription)
    }
    try dessiner("15-table-correction", petite) { fiche(contexte(de: aQuatre), .transcription) { $0.commencerLaCorrection() } }
    try dessiner("15-une-seule-voix", petite) { fiche(contexte(de: aQuatre, seule), .transcription) }
    try dessiner("15-une-seule-voix-sans-suite", petite) { fiche(contexte(de: aQuatre, seuleSansSuite), .transcription) }
    try dessiner("15-table-micro-muet", petite) {
        fiche(
            contexte(de: aQuatre) {
                $0.controle = Controle(parole: 0, pistesVides: [.moi, .autres])
                $0.transcription = Transcription(repliques: [])
                $0.son = true
            }, .transcription)
    }
    try dessiner("17-table-nombre") { feuille(avecSons(aQuatre) { $0.transcription = Exemples.transcriptionDeTable }) }
    try dessiner("17-table-noms") { feuille(avecSons(aQuatre)) { $0.confirmerLeNombre() } }
    try dessiner("17-table-moi") {
        feuille(avecSons(aQuatre)) {
            $0.confirmerLeNombre()
            $0.cEstMoi($0.voix[0])
            $0.noms[2] = "Karim"
        }
    }
    try dessiner("17-table-deux-fois-moi") {
        feuille(avecSons(aQuatre)) {
            $0.confirmerLeNombre()
            $0.cEstMoi($0.voix[0])
            $0.cEstMoi($0.voix[2])
        }
    }
    try dessiner("17-une-seule-voix") { feuille(avecSons(aQuatre, seule)) }
    try dessiner("17-une-seule-voix-confirmee") { feuille(avecSons(aQuatre, seule)) { $0.confirmerLeNombre() } }
    try dessiner("17-deux-pistes-nombre") { feuille(avecSons(mixte)) }
    try dessiner("17-deux-pistes-noms") { feuille(avecSons(mixte)) { $0.confirmerLeNombre() } }
}

/// Les alertes de macOS ne se dessinent pas hors d'une fenêtre visible : mêmes textes, dans une alerte jamais affichée.
func imagesDesAlertes() throws {
    let id = Exemples.prete.id
    let c = contexte { $0.son = true }
    let lecture = Lecture(c, reunion: id)!
    lecture.charger()
    let confirmations: [(String, Confirmation)] = [
        ("reunion", .supprimer(id, c)), ("passage", .passage(lecture.transcription!.repliques[0], lecture)),
        ("version", .version(lecture)), ("transcription", .transcription(lecture)), ("son", .son(lecture)),
        ("rediger", .rediger(.projet, lecture)),
        ("enregistrement", .supprimer(id, contexte { ($0.transcription, $0.comptesRendus) = (nil, [:]) })),
    ]
    var alertes = [("sortie-du-mac", AlerteExport.sortieDuMac.fenetre), ("export-rate", AlerteExport.exportRate.fenetre)]
    for (nom, confirmation) in confirmations {
        let alerte = NSAlert()
        alerte.messageText = confirmation.titre
        alerte.informativeText = confirmation.phrase
        alerte.addButton(withTitle: "Annuler")
        if let bouton = confirmation.bouton { alerte.addButton(withTitle: bouton).hasDestructiveAction = confirmation.destructif }
        alertes.append((nom, alerte))
    }
    for (nom, alerte) in alertes where "21-alerte-\(nom)".hasPrefix(filtre) {
        alerte.window.appearance = NSAppearance(named: .aqua)
        alerte.layout()
        guard let vue = alerte.window.contentView else { continue }
        try photographier(vue, "21-alerte-\(nom)", vue.frame.size, 0.1)
    }
}
