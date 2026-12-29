import Doublures
import Foundation
import Noyau

@testable import EcransFiche

/// Contexte d'exemple dont on garde les pièces utiles à la vérification.
@MainActor
struct Essai {
    static let id = Exemples.prete.id
    /// Une réunion à distance, son compte rendu et ses notes.
    static var aDistance: RangementEnMemoire.Contenu {
        var contenu = RangementEnMemoire.Contenu(Exemples.prete)
        contenu.transcription = Exemples.transcription
        contenu.comptesRendus = [1: Exemples.compteRendu]
        contenu.mots = Exemples.mots
        contenu.separation = Exemples.separation
        contenu.notes = "Relancer Karim sur le certificat."
        contenu.son = true
        return contenu
    }

    let id: UUID
    let contexte: Contexte
    let rangement: RangementEnMemoire
    let atelier = FauxAtelier()
    let exportateur = ExportateurTemoin()

    init(
        seance: any Seance = FausseSeance(), assembleur: any Assembleur = FauxAssembleur(),
        de depart: RangementEnMemoire.Contenu = Essai.aDistance, _ changer: (inout RangementEnMemoire.Contenu) -> Void = { _ in }
    ) {
        var contenu = depart
        changer(&contenu)
        id = contenu.reunion.id
        var reglages = Reglages()
        reglages.nom = "Antoine"
        rangement = RangementEnMemoire([contenu], reglages: reglages)
        contexte = Contexte(
            catalogue: Catalogue(rangement), aiguillage: Aiguillage(), seance: seance, atelier: atelier,
            enregistreur: FauxEnregistreur(), autorisations: FaussesAutorisations(), recherche: FausseRecherche(),
            assembleur: assembleur, exportateur: exportateur, gestes: FauxGestes(), usage: .essai)
    }

    var catalogue: Catalogue { contexte.catalogue }
    var reunion: Reunion { catalogue[id]! }

    func lecture() -> Lecture {
        let l = Lecture(contexte, reunion: id, lecteur: LecteurDeSon { _ in FauxSon() })!
        l.charger()
        return l
    }

    func nommage() -> Nommage { Nommage(contexte, reunion: id, lecteur: LecteurDeSon { _ in FauxSon() })! }
}

let version2 = CompteRendu(
    version: 2, modele: "projet", revision: 1, creeLe: Exemples.jour + 1800, resume: "Seconde version.", sujets: [], decisions: [],
    questions: [], taches: [])

/// Écrit en clair ce qui arriverait dans le document.
@MainActor
final class ExportateurTemoin: Exportateur {
    private(set) var copie: (DocumentReunion, Contenu)?
    var enLigne: Set<String> = []

    func word(_ d: DocumentReunion, _ contenu: Contenu) throws -> Data {
        let mention = TextesConformite.mention(reluLe: d.compteRendu?.reluLe, par: d.proprietaire)
        return Data([mention, "\(contenu)", d.compteRendu?.resume ?? "", d.notes].joined(separator: "\n").utf8)
    }

    func nomDeFichier(_ reunion: Reunion) -> String { reunion.titre }
    func copier(_ document: DocumentReunion, _ contenu: Contenu) { copie = (document, contenu) }
    func copier(texte: String) {}
    func sortDuMac(_ dossier: URL) -> Bool { enLigne.contains(dossier.lastPathComponent) }
}

/// Un assembleur d'essai ne sert qu'à changer le découpage des voix.
protocol AssembleurDEssai: Assembleur {}

extension AssembleurDEssai {
    func repetitions(_ mots: MotsTranscrits, son: SonPrepare) throws -> [Intervalle] { [] }

    func completer(_ mots: MotsTranscrits, repetitions: [Intervalle]) -> MotsTranscrits { mots }

    func reunir(
        distance: VoixSeparees, micro: VoixSeparees, _ mots: MotsTranscrits, repetitions: [Intervalle]
    ) -> Separation { Exemples.separation }

    func assembler(_ mots: MotsTranscrits, _ separation: Separation, vocabulaire: [Terme]) -> Transcription { Exemples.transcription }

    func controler(_ mots: MotsTranscrits, _ separation: Separation, _ transcription: Transcription) -> Controle { Exemples.controle }
}

/// Refait la parole des autres avec les mots reçus, comme le vrai.
struct AssembleurParMots: AssembleurDEssai {
    func changer(
        _ transcription: Transcription, _ piste: Piste, variante: Int, _ mots: MotsTranscrits, _ separation: Separation,
        vocabulaire: [Terme]
    ) -> Transcription {
        let refaites = mots.autres.mots.enumerated().map { index, mot in
            Replique(
                numero: 100 + index, piste: piste, voix: separation.variantes(piste)[variante].voix(a: mot.milieu) ?? 1,
                debut: mot.debut, fin: mot.fin, texte: mot.texte)
        }
        return Transcription(variante: variante, repliques: transcription.repliques.filter { $0.piste == .moi } + refaites)
    }
}

final class FauxSon: LecteurDeSon.Son {
    let duration: TimeInterval
    var currentTime: TimeInterval = 0
    private(set) var joue = false

    init(duree: TimeInterval = 600) { duration = duree }

    func play() -> Bool {
        joue = true
        return true
    }

    func stop() { joue = false }
}

/// Annule à la demande, sans attendre la fin d'un tour de la boucle d'événements.
@MainActor
func annulable(_ geste: (UndoManager) -> Void) -> UndoManager {
    let annulation = UndoManager()
    annulation.groupsByEvent = false
    annulation.beginUndoGrouping()
    geste(annulation)
    annulation.endUndoGrouping()
    return annulation
}
