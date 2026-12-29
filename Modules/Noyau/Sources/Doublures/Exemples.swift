import Foundation
import Noyau

/// Réunion fictive « Ouverture de l'espace client », à distance, reprise de Essais/sons/equipe. Puis `table`, autour d'une table.
public enum Exemples {
    public static let jour = Date(timeIntervalSince1970: 1_794_315_900)
    public static let noms = [0: "Antoine", 1: "Karim", 2: "Sophie", 3: "Karine"]

    public static let prete = reunion("11111111-1111-1111-1111-111111111111", "Ouverture de l'espace client", 0, 461, noms: noms)
    public static let enPreparation = reunion("22222222-2222-2222-2222-222222222222", "Réunion du 11 novembre, 14:05", 1, 2880)
    public static let interrompue = reunion(
        "33333333-3333-3333-3333-333333333333", "Point budget", -4, 1920, statut: .interrompue)

    /// Trois personnes autour du Mac, rien sur le son du Mac.
    public static let table = reunion("44444444-4444-4444-4444-444444444444", "Préparation du salon", -1, 1320, visio: false)

    private static func reunion(
        _ id: String, _ titre: String, _ jours: Double, _ duree: Double, statut: Statut = .acceptee, visio: Bool? = true,
        noms: [Int: String] = [0: "Antoine"]
    ) -> Reunion {
        let debut = jour + jours * 86_400
        return Reunion(
            id: UUID(uuidString: id)!, titre: titre, debut: debut, statut: statut,
            prises: [PriseDeSon(numero: 1, debut: debut, prevenusLe: debut, duree: duree)], visio: visio, noms: noms)
    }

    /// Un court passage, entre le propriétaire du Mac et la voix 1.
    public static let mots = MotsTranscrits(
        moi: PisteTranscrite(
            mots: [Mot("Karim,", 34.6, 35.4), Mot("tu", 35.4, 35.7), Mot("commences", 35.7, 36.3), Mot("?", 36.3, 36.4)],
            paroles: [Intervalle(34.5, 36.6)]),
        autres: PisteTranscrite(
            mots: [
                Mot("Oui.", 38, 38.4), Mot("Le", 38.6, 38.8), Mot("site", 38.8, 39.1), Mot("est", 39.1, 39.3),
                Mot("presque", 39.3, 39.7), Mot("prêt.", 39.7, 40.2),
            ],
            paroles: [Intervalle(37.9, 40.4)]))

    /// Les trois voix de `transcription`. La seconde variante en entend une quatrième, dans le passage sur le certificat.
    public static let separation = Separation(variantes: [variante(certificat: 1), variante(certificat: 4)])

    private static func variante(certificat voix: Int) -> Variante {
        Variante(
            tours: [
                Tour(voix: 1, 8.1, 9.3), Tour(voix: 1, 37.9, 49), Tour(voix: 3, 49.9, 51.4), Tour(voix: voix, 110, 117),
                Tour(voix: 2, 302, 311),
            ],
            extraits: [voix: Intervalle(110, 117)].merging(
                [1: Intervalle(37.9, 45.9), 2: Intervalle(302, 310), 3: Intervalle(49.9, 51.4)]) { $1 })
    }

    public static let controle = Controle(parole: 320, voix: 3)
    public static let controleADouter = Controle(
        parole: 320, aRelire: [.init(.autres, Intervalle(38, 49), .peuSur), .init(.autres, Intervalle(300, 304), .voixMelees)], voix: 3)

    /// Réponses inventées, pour voir les écrans d'une version validée.
    public static let conformite = Conformite(
        version: "2027-01-15", responsable: "Société Exemple", contact: "donnees@exemple.test", notice: "https://exemple.test/notice",
        joursTranscription: 90, joursReunion: 365)

    public static let manifeste = ManifesteModeles(
        version: "exemple", transcription: "parakeet-v3", voix: "voix",
        redactions: [.init(chemin: "redaction/modele.gguf", macMinimumGo: 8, contexte: 16384, memoireMo: 4200, questions: true)],
        fichiers: [])

    public static let transcription = Transcription(repliques: [
        Replique(
            numero: 1, piste: .moi, voix: 0, debut: 0.4, fin: 7.7,
            texte: "Bonjour à tous. On a une petite dizaine de minutes pour préparer l'ouverture de l'espace client."),
        Replique(numero: 2, piste: .autres, voix: 1, debut: 8.1, fin: 9.3, texte: "Oui, très bien."),
        Replique(
            numero: 3, piste: .moi, voix: 0, debut: 15.1, fin: 27.3,
            texte: "Les clients de Tilverne pourront suivre leurs commandes et télécharger leurs factures.",
            remplacements: [Remplacement(origine: "tilver ne", mot: "Tilverne", place: 15)]),
        Replique(
            numero: 4, piste: .autres, voix: 1, debut: 38, fin: 49,
            texte: "Le site est presque prêt. Il reste le formulaire de livraison."),
        Replique(numero: 5, piste: .moi, voix: 0, debut: 38.1, fin: 48.8, texte: "Le site est presque prêt.", echo: true),
        Replique(numero: 6, piste: .autres, voix: 3, debut: 50, fin: 51.3, texte: "C'est grave, ou pas ?"),
        Replique(
            numero: 7, piste: .autres, voix: 1, debut: 110, fin: 117,
            texte: "Je renouvelle le certificat au plus tard vendredi 20 novembre."),
        Replique(
            numero: 8, piste: .moi, voix: 0, debut: 211, fin: 217,
            texte: "On valide le budget de 12 500 euros pour la campagne."),
        Replique(
            numero: 9, piste: .autres, voix: 2, debut: 302, fin: 311,
            texte: "Les clients d'avant 2020 pourront-ils retrouver leurs anciennes factures ?"),
        Replique(
            numero: 10, piste: .moi, voix: 0, debut: 378, fin: 388,
            texte: "On décale donc l'ouverture au mardi 1er décembre."),
    ])

    public static let compteRendu = CompteRendu(
        version: 1, modele: ModeleCompteRendu.equipe.id, revision: 1, creeLe: jour + 900,
        resume: "L'équipe prépare l'ouverture de l'espace client. La date passe au 1er décembre, "
            + "pour laisser à ⟦1⟧ le temps de renouveler le certificat du site.",
        sujets: [
            Sujet(titre: "État du site", texte: "Le site est presque prêt. ⟦1⟧ teste encore le formulaire de livraison.", debut: 38),
            Sujet(titre: "Budget", texte: "La campagne de lancement coûte 12 500 euros.", debut: 211),
        ],
        decisions: [
            Ligne(texte: "Le budget de la campagne de lancement est validé à 12 500 euros.", preuves: [211]),
            Ligne(texte: "L'espace client ouvre le mardi 1er décembre.", preuves: [378]),
        ],
        questions: [
            Ligne(texte: "Les clients d'avant 2020 pourront-ils retrouver leurs anciennes factures ?", preuves: [302]),
        ],
        taches: [
            Tache(
                action: "Renouveler le certificat du site", responsable: .voix(1),
                echeance: "au plus tard vendredi 20 novembre", preuves: [110]),
            Tache(action: "Mettre à jour les mentions légales du site", responsable: .nonPrecise, echeance: nil, preuves: [302], aVerifier: true),
        ])
}

/// `Exemples.table`. Ses mots, ses voix et ses répliques viennent des mêmes phrases.
extension Exemples {
    /// `ensuite` : la voix de la seconde variante, qui entend une quatrième personne.
    private static let phrasesDeTable: [(voix: Int, ensuite: Int, debut: Double, texte: String)] = [
        (1, 1, 2, "Bonjour à tous. On commence par le salon de janvier, puis le planning."),
        (2, 2, 9, "Le stand est réservé, il manque seulement la commande des affiches."),
        (3, 3, 16, "Je commande les affiches avant jeudi."),
        (1, 1, 21, "Parfait. Pour le planning, on garde la réunion du lundi ?"),
        (2, 2, 28, "Oui, mais plutôt à dix heures."),
        (1, 4, 33, "D'accord, la réunion passe à dix heures."),
    ]

    private static func motsDe(_ texte: String, _ debut: Double) -> [Mot] {
        texte.split(separator: " ").enumerated().map { rang, mot in
            Mot(String(mot), debut + 0.4 * Double(rang), debut + 0.4 * Double(rang + 1))
        }
    }

    public static let motsDeTable: MotsTranscrits = {
        let phrases = phrasesDeTable.map { motsDe($0.texte, $0.debut) }
        return MotsTranscrits(
            moi: PisteTranscrite(mots: phrases.flatMap(\.self), paroles: phrases.map { Intervalle($0[0].debut, $0.last!.fin) }),
            autres: .vide)
    }()

    /// Trois voix au micro, puis quatre.
    public static let separationDeTable: Separation = {
        func variante(_ voix: [Int]) -> Variante {
            let tours = zip(voix, motsDeTable.moi.paroles).map { Tour(voix: $0, $1.debut, $1.fin) }
            return Variante(
                tours: tours,
                extraits: Dictionary(tours.map { ($0.voix, Intervalle($0.debut, $0.fin)) }) { $0.duree >= $1.duree ? $0 : $1 })
        }
        return Separation(
            variantes: VoixSeparees.vide.variantes, micro: [variante(phrasesDeTable.map(\.voix)), variante(phrasesDeTable.map(\.ensuite))],
            superpositionsMicro: [], repetitions: [])
    }()

    public static let transcriptionDeTable = Transcription(
        repliques: zip(phrasesDeTable, motsDeTable.moi.paroles).enumerated().map { rang, p in
            Replique(numero: rang + 1, piste: .moi, voix: p.0.voix, debut: p.1.debut, fin: p.1.fin, texte: p.0.texte)
        })

    public static let controleDeTable = Controle(parole: 900, pistesVides: [.autres], voix: 3)

    /// Tout ce que la préparation laisse avant le compte rendu, son compris.
    public static let contenuDeTable: RangementEnMemoire.Contenu = {
        var c = RangementEnMemoire.Contenu(table)
        (c.mots, c.separation, c.transcription, c.controle) = (motsDeTable, separationDeTable, transcriptionDeTable, controleDeTable)
        c.son = true
        return c
    }()
}
