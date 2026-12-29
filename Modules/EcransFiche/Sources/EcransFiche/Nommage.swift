import Foundation
import Noyau

/// « Qui parle ? » : d'abord le nombre de voix, puis un nom pour chacune.
@MainActor @Observable
package final class Nommage: Identifiable {
    package struct Voix: Identifiable, Equatable {
        package let id: Int
        /// Une phrase dite par cette voix : elle suffit pour la reconnaître sans rien écouter.
        package let phrase: String
        /// `nil` : extrait supprimé.
        package let extrait: URL?
        /// Micro ou son du Mac. Celle où cette voix parle le plus, si des passages ont été corrigés à la main.
        package let piste: Piste
    }

    /// Proposition locale à la feuille. Elle ne modifie ni le catalogue ni la révision du compte rendu.
    package struct Apercu {
        package struct Passage: Identifiable {
            package let id: Int
            package let avant: Int?
            package let phrase: String
            package let debut: Double
            package let extrait: LecteurDeSon.Extrait?
        }

        let piste: Piste
        let revision: Int
        let transcription: Transcription
        let nombreAvant: Int
        package let passages: [Passage]
        var ecoutable: Bool { passages.contains { $0.extrait != nil } }
    }

    package enum Etape { case nombre, noms }

    package let id: UUID
    @ObservationIgnored let contexte: Contexte
    package let lecteur: LecteurDeSon

    private let monNom: String
    /// Toutes les voix, sauf le numéro 0 conservé par les anciennes réunions.
    package private(set) var voix: [Voix] = []
    /// Faux quand plusieurs personnes parlent dans le micro : la sienne est l'une de `voix`, et lui seul sait laquelle.
    package private(set) var proprietairePresent = false
    package private(set) var etape = Etape.noms
    package private(set) var recherche = false
    package private(set) var apercu: Apercu?
    package private(set) var souci: String?
    package var noms: [Int: String]

    /// La feuille telle qu'elle était avant un « Il manque quelqu'un ».
    private struct Avant {
        let transcription: Transcription
        let noms: [Int: String]
        let corrigees: Set<Piste>
        let revision: Int
        let versions: [Int]
    }

    /// Le plus récent en dernier. Perdu quand la feuille se ferme.
    private var avant: [Avant] = []
    /// Plus rien à annuler une fois les noms enregistrés : ils l'ont été pour les voix de l'écran.
    package var peutRevenir: Bool { !avant.isEmpty && !dejaValides && !fermee && apercu == nil }

    @ObservationIgnored private var fermee = false
    @ObservationIgnored private var transcription: Transcription?
    @ObservationIgnored private let mots: MotsTranscrits?
    @ObservationIgnored private let separation: Separation?
    /// Pistes où la personne a retapé un texte, rétabli un mot ou changé la personne d'un passage.
    @ObservationIgnored private var corrigees: Set<Piste> = []

    package init?(_ contexte: Contexte, reunion id: UUID, lecteur: LecteurDeSon = LecteurDeSon()) {
        guard let reunion = contexte.catalogue[id] else { return nil }
        self.id = id
        self.contexte = contexte
        self.lecteur = lecteur
        monNom = reunion.proprietaire(contexte.catalogue.reglages)
        noms = reunion.noms
        mots = try? contexte.rangement.mots(id)
        separation = try? contexte.rangement.separation(id)
        transcription = contexte.catalogue.transcription(id)
        if transcription?.voix.contains(0) == true { noms[0] = monNom }
        relever()
        corrigees = Set(pistesARedecouper.filter(estCorrigee))
        if reunion.nomsReglesLe == nil, peutAjouter { etape = .nombre }
    }

    package var pasEncoreSeparees: Bool { transcription == nil }
    /// La personne revient sur des noms qu'elle a déjà validés : fermer sans enregistrer ne doit rien y changer.
    package var dejaValides: Bool { contexte.catalogue[id]?.nomsReglesLe != nil }
    var extraitsPresents: Bool { voix.contains { $0.extrait != nil } }
    var dateLimite: Date { contexte.catalogue[id]?.sonAuPlusTard ?? .now }

    private nonisolated static func commun(_ r: Replique, _ i: Intervalle) -> Double {
        max(0, min(r.fin, i.fin) - max(r.debut, i.debut))
    }

    private func relever() {
        guard let transcription else { return }
        let dossier = contexte.rangement.dossier(id)
        var extraits: [Int: [(Piste, Intervalle)]] = [:]
        for piste in Piste.allCases {
            guard let variantes = separation?.variantes(piste), variantes.indices.contains(transcription.variante(piste)) else { continue }
            for (numero, passage) in variantes[transcription.variante(piste)].extraits where dossier.existe(.extrait(piste, passage)) {
                extraits[numero, default: []].append((piste, passage))
            }
        }
        proprietairePresent = transcription.voix.contains(0)
        voix = transcription.voix.filter { $0 != 0 }.map { numero in
            let repliques = transcription.visibles.filter { $0.voix == numero }
            let duree = repliques.reduce(into: [Piste: Double]()) { $0[$1.piste, default: 0] += $1.fin - $1.debut }
            // Une correction peut avoir déplacé la voix. Ne jamais associer une citation à un autre son.
            let candidats = (extraits[numero] ?? []).flatMap { piste, intervalle in
                repliques.filter { $0.piste == piste }.compactMap { r -> (Double, String, URL)? in
                    let duree = Self.commun(r, intervalle)
                    guard duree > 0 else { return nil }
                    return (duree, r.texte, dossier.url(.extrait(piste, intervalle)))
                }
            }
            let exemple = candidats.max { $0.0 < $1.0 }
            let texte = exemple?.1 ?? repliques.map(\.texte).first { $0.count >= 25 } ?? repliques.first?.texte ?? ""
            return Voix(
                id: numero, phrase: texte, extrait: exemple?.2,
                piste: duree[.moi, default: 0] > duree[.autres, default: 0] ? .moi : .autres)
        }
    }

    // MARK: Nombre de voix

    /// Pistes où une voix de plus peut être cherchée. Les deux : la personne dit laquelle.
    package var pistesARedecouper: [Piste] {
        guard !dejaValides, contexte.catalogue.presences[id]?.mots == true,
            mots != nil, let separation, let transcription else { return [] }
        return separation.pistesARedecouper(transcription)
    }

    package var peutAjouter: Bool { !pistesARedecouper.isEmpty }

    /// Des voix dans la pièce, la vôtre comprise, et à distance : « Il manque quelqu'un » dit alors de quel côté il cherche.
    package var desDeuxCotes: Bool { Set((transcription?.visibles ?? []).map(\.piste)).count > 1 }

    /// Redécouper une piste refait ses paroles à partir des mots bruts : ce que la personne y a corrigé est perdu.
    package var pistesOuCorrigerSePerd: [Piste] { pistesARedecouper.filter(corrigees.contains) }

    private func estCorrigee(_ piste: Piste) -> Bool {
        guard let mots, let separation, let transcription else { return false }
        let variantes = separation.variantes(piste)
        guard variantes.indices.contains(transcription.variante(piste)) else { return false }
        let decoupage = variantes[transcription.variante(piste)]
        let premiers = Dictionary(mots[piste].mots.map { ($0.debut, $0.milieu) }) { premier, _ in premier }
        return transcription.visibles.contains { r in
            guard r.piste == piste else { return false }
            // Tous les mots d'une prise de parole sont à la même voix : le premier suffit pour voir si la personne l'a changée.
            let trouvee = premiers[r.debut].flatMap(decoupage.voix(a:))
            return r.origineEstimee != nil || r.corrigee == true || r.motRetabli == true || trouvee.map { $0 != r.voix } ?? false
        }
    }

    package func confirmerLeNombre() {
        guard !recherche, apercu == nil else { return }
        souci = nil
        etape = .noms
    }

    package func preparerApercu(_ piste: Piste) async {
        guard let transcription, let mots, let separation, let reunion = contexte.catalogue[id],
            !fermee, !recherche, apercu == nil, pistesARedecouper.contains(piste),
            let premiere = separation.varianteSuivante(piste, transcription)
        else { return }
        recherche = true
        souci = nil
        defer { recherche = false }
        lecteur.arreter()
        let (assembleur, vocabulaire) = (contexte.assembleur, contexte.catalogue.reglages.vocabulaire)
        let variantes = separation.variantes(piste)
        let initiale = variantes[transcription.variante(piste)].nombreDeVoix
        let nombre = Set(transcription.visibles.filter { $0.piste == piste }.map(\.voix)).count
        // Une variante peut ne couper qu'un silence ou une phrase déjà supprimée.
        // Les personnes déjà ajoutées à la main comptent aussi dans le résultat affiché.
        let nouvelle = await Task.detached { () -> Transcription? in
            let gardes = mots.encoreDans(transcription)
            for i in premiere..<variantes.count where variantes[i].nombreDeVoix > initiale {
                let t = assembleur.changer(transcription, piste, variante: i, gardes, separation, vocabulaire: vocabulaire)
                let visibles = Set(t.visibles.filter { $0.piste == piste }.map(\.voix))
                if visibles.count > nombre { return t }
            }
            return nil
        }.value
        guard !fermee, !Task.isCancelled, contexte.catalogue[id] != nil else { return }
        guard valide(transcription, revision: reunion.revision) else { souci = Self.perime; return }
        guard let nouvelle else {
            souci = "Aucune voix supplémentaire dans les passages conservés. Vous pouvez attribuer des mots dans « Corriger »."
            return
        }
        let passages = exemples(piste, avant: transcription, apres: nouvelle)
        guard passages.count > nombre else { souci = Self.perime; return }
        apercu = Apercu(
            piste: piste, revision: reunion.revision, transcription: nouvelle, nombreAvant: nombre, passages: passages)
    }

    /// Une phrase par voix de la piste, d'abord les nouvelles voix. Si le son est encore là,
    /// écouter cette phrase. Sinon, proposer l'extrait de cette voix et privilégier le texte correspondant.
    private func exemples(_ piste: Piste, avant: Transcription, apres: Transcription) -> [Apercu.Passage] {
        let dossier = contexte.rangement.dossier(id)
        let son = contexte.catalogue.presences[id]?.son == true && dossier.existe(.prepare(piste))
        let variantes = separation?.variantes(piste) ?? []
        guard variantes.indices.contains(apres.variante(piste)) else { return [] }
        let extraits = variantes[apres.variante(piste)].extraits
        let originaux = avant.visibles.filter { $0.piste == piste }
        let connus = Set(originaux.map(\.voix))
        let groupes = Dictionary(grouping: apres.visibles.filter { $0.piste == piste }, by: \.voix)
        let numeros = groupes.keys.sorted { (connus.contains($0) ? 1 : 0, $0) < (connus.contains($1) ? 1 : 0, $1) }
        return numeros.compactMap { numero in
            let court = extraits[numero].flatMap { dossier.existe(.extrait(piste, $0)) ? $0 : nil }
            let phrases = groupes[numero] ?? []
            func duree(_ r: Replique) -> Double { court.map { Self.commun(r, $0) } ?? (r.fin - r.debut) }
            guard let r = phrases.max(by: { duree($0) < duree($1) }) else { return nil }
            let intervalle = Intervalle(r.debut, min(r.fin, r.debut + 8))
            let avant = originaux.filter { Self.commun($0, intervalle) > 0 }
                .max { Self.commun($0, intervalle) < Self.commun($1, intervalle) }?.voix
            let extrait: LecteurDeSon.Extrait?
            if son, intervalle.duree > 0 {
                extrait = LecteurDeSon.Extrait(url: dossier.url(.prepare(piste)), passage: intervalle)
            } else {
                extrait = court.flatMap {
                    Self.commun(r, $0) > 0 ? LecteurDeSon.Extrait(url: dossier.url(.extrait(piste, $0))) : nil
                }
            }
            return Apercu.Passage(id: numero, avant: avant, phrase: r.texte, debut: r.debut, extrait: extrait)
        }
    }

    private static let perime = "La réunion a changé ou les extraits ont expiré. Rouvrez la transcription pour vérifier les voix."

    private func valide(_ origine: Transcription, revision: Int) -> Bool {
        let catalogue = contexte.catalogue
        guard !dejaValides, catalogue[id] != nil, catalogue.presences[id]?.mots == true,
            catalogue.presences[id]?.transcription == true, catalogue.transcription(id) == origine,
            catalogue[id]?.revision == revision else { return false }
        return true
    }

    package func annulerApercu() {
        lecteur.arreter()
        apercu = nil
    }

    package func appliquerApercu() {
        guard !fermee, !recherche, let proposition = apercu, let transcription else { return }
        annulerApercu()
        guard valide(transcription, revision: proposition.revision) else { souci = Self.perime; return }
        avant.append(Avant(
            transcription: transcription, noms: noms, corrigees: corrigees, revision: proposition.revision, versions: versions))
        corrigees.remove(proposition.piste)
        remplacer(par: proposition.transcription)
    }

    /// Un clic à la fois. La transcription d'avant revient telle quelle, corrections comprises. Un nom écrit depuis reste si sa voix n'a
    /// pas bougé. Sur une voix coupée autrement, il passerait sur les paroles d'un autre : celui d'avant revient.
    package func revenirEnArriere() {
        guard peutRevenir, !recherche, let quittee = transcription, contexte.catalogue[id] != nil,
            contexte.catalogue.transcription(id) == quittee, let etat = avant.popLast() else { return }
        lecteur.arreter()
        let restees = quittee.voix.filter { quittee.memesParoles($0, dans: etat.transcription) }
        noms = restees.reduce(into: etat.noms) { $0[$1] = noms[$1] }
        corrigees = etat.corrigees
        remplacer(par: etat.transcription)
        // Un compte rendu qui a lu cette transcription n'est pas dépassé. S'il s'en écrit un, il a peut-être lu l'autre : dans le doute,
        // il le restera.
        guard !contexte.catalogue.transcriptionEnAttente(id),
            let reunion = contexte.catalogue[id], versions == etat.versions, reunion.versionVoulue <= versions.last ?? 0
        else { return }
        contexte.catalogue.modifier(id) { $0.revision = etat.revision }
    }

    private var versions: [Int] { contexte.catalogue.presences[id]?.versions ?? [] }

    private func remplacer(par nouvelle: Transcription) {
        transcription = nouvelle
        contexte.catalogue.corriger(nouvelle, pour: id)
        contexte.catalogue.toutEnregistrer()
        souci = contexte.catalogue.transcriptionEnAttente(id)
            ? "Le découpage est visible, mais il n’a pas encore été enregistré. Vérifiez la place disponible." : nil
        relever()
    }

    // MARK: Noms

    /// Dans l'ordre de l'écran. Un titre seulement quand il y a des voix à nommer des deux côtés.
    package var groupes: [(titre: String?, voix: [Voix])] {
        let groupes = [("À distance", Piste.autres), ("Dans la pièce", .moi)]
            .map { titre, piste in (titre: titre as String?, voix: voix.filter { $0.piste == piste }) }.filter { !$0.voix.isEmpty }
        return groupes.count > 1 ? groupes : groupes.map { (nil, $0.voix) }
    }

    /// Champ suivant. Les vôtres d'abord, puis ceux de `groupes`.
    package func voixApres(_ numero: Int) -> Int? {
        let ordre = groupes.flatMap(\.voix).map(\.id)
        return numero == 0 ? ordre.first : ordre.firstIndex(of: numero).flatMap { ordre.indices.contains($0 + 1) ? ordre[$0 + 1] : nil }
    }

    /// Deux voix au même nom ne font qu'une personne. L'écriture de la première sert pour toutes : « sophie » suit « Sophie ».
    package var nomsRetenus: [Int: String] {
        var ecritures: [String: String] = [:]
        return noms.keys.sorted().reduce(into: [:]) { sortie, numero in
            let nom = (noms[numero] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !nom.isEmpty else { return }
            let cle = nom.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            ecritures[cle] = ecritures[cle] ?? nom
            sortie[numero] = ecritures[cle]
        }
    }

    package func peutEtreMoi(_ voix: Voix) -> Bool { !proprietairePresent && voix.piste == .moi }

    package func cEstMoi(_ voix: Voix) {
        guard peutEtreMoi(voix), self.voix.contains(voix) else { return }
        noms[voix.id] = monNom
    }

    package func aMonNom(_ voix: Voix) -> Bool {
        nomsRetenus[voix.id]?.compare(
            monNom, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    package var regroupements: [String] {
        let retenus = nomsRetenus
        let numeros = (proprietairePresent ? [0] : []) + voix.map(\.id)
        return numeros.compactMap { premier in
            let memes = numeros.filter { retenus[$0] != nil && retenus[$0] == retenus[premier] }
            guard let nom = retenus[premier], memes.count > 1, memes[0] == premier else { return nil }
            let accord = premier == 0 ? "serez regroupés" : "seront regroupées"
            return Phrases.liste(memes.map(Self.etiquette)) + " \(accord) sous le nom \(nom)."
        }
    }

    static func etiquette(_ numero: Int) -> String { numero == 0 ? "Vous" : "Personne \(numero)" }

    package func fermer() {
        fermee = true
        annulerApercu()
        avant.removeAll()
    }

    /// « Plus tard » : les noms déjà écrits restent, les extraits aussi. « Annuler », sur des noms validés : rien ne change.
    @discardableResult
    package func remettre() -> Bool {
        let catalogue = contexte.catalogue
        if !fermee, !dejaValides, apercu == nil, !recherche, let reunion = catalogue[id], reunion.noms != nomsRetenus {
            lecteur.arreter()
            guard transcriptionEnregistree() else { return false }
            let retenus = nomsRetenus
            catalogue.modifier(id) { $0.noms = retenus }
            guard catalogue[id]?.noms == retenus else { souci = refusDesNoms; return false }
        }
        fermer()
        return true
    }

    var peutIgnorerLaSaisie: Bool {
        souci != nil && !dejaValides && !recherche && apercu == nil && contexte.catalogue[id]?.noms != nomsRetenus
    }

    private var refusDesNoms: String {
        "Les noms n'ont pas pu être enregistrés. "
            + (contexte.catalogue.problemes.contains(.disquePlein) ? "Libérez de la place sur le disque, puis recommencez." : "Recommencez.")
    }

    private func transcriptionEnregistree() -> Bool {
        souci = nil
        let catalogue = contexte.catalogue
        catalogue.toutEnregistrer()
        guard !catalogue.transcriptionEnAttente(id) else {
            souci = "La transcription attend d’être enregistrée. Les extraits sont conservés. Libérez de la place si nécessaire et réessayez."
            return false
        }
        guard let transcription, catalogue.transcription(id) == transcription else { souci = Self.perime; return false }
        return true
    }

    /// Vrai quand tout est fini. Les extraits partent seulement une fois les noms écrits sur le disque.
    package func enregistrer() -> Bool {
        guard !fermee, apercu == nil, !recherche, contexte.catalogue[id] != nil else { return false }
        lecteur.arreter()
        guard transcriptionEnregistree() else { return false }
        let (catalogue, retenus, date) = (contexte.catalogue, nomsRetenus, Date.now)
        catalogue.modifier(id) {
            $0.noms = retenus
            $0.nomsReglesLe = date
        }
        guard catalogue[id]?.nomsReglesLe == date else {
            souci = refusDesNoms
            return false
        }
        let supprimes = (try? contexte.rangement.supprimer(.voix, de: id)) != nil
        catalogue.relire(id)
        contexte.atelier.examiner(id)
        if !supprimes {
            souci = "Les noms sont enregistrés, mais les extraits n'ont pas pu être supprimés. Réessayez."
        }
        return supprimes
    }
}

extension Transcription {
    /// Cette voix dit la même chose dans les deux découpages. Quelques mots changent presque toujours de voix : neuf dixièmes de ses
    /// paroles suffisent, d'un côté comme de l'autre. Mesuré sur 157 voix ajoutées puis annulées : 204 noms gardés sur 377, aucun sur
    /// une autre personne. Exiger les mêmes mots n'en garde que 98. Quatre cinquièmes en gardent 268, dont un sur une autre personne.
    fileprivate func memesParoles(_ voix: Int, dans autre: Transcription) -> Bool {
        let (ici, la) = (visibles.filter { $0.voix == voix }, autre.visibles.filter { $0.voix == voix })
        func duree(_ repliques: [Replique]) -> Double { repliques.reduce(0) { $0 + $1.fin - $1.debut } }
        let communes = ici.reduce(0.0) { somme, r in
            somme + la.reduce(0) { $0 + ($1.piste == r.piste ? max(0, min(r.fin, $1.fin) - max(r.debut, $1.debut)) : 0) }
        }
        return communes > 0 && communes >= 0.9 * max(duree(ici), duree(la))
    }
}

extension Separation {
    /// Premier découpage de cette piste qui distingue plus de voix que celui de l'écran.
    func varianteSuivante(_ piste: Piste, _ t: Transcription) -> Int? {
        let (variantes, actuelle) = (variantes(piste), t.variante(piste))
        guard variantes.indices.contains(actuelle) else { return nil }
        return variantes.indices.first { $0 > actuelle && variantes[$0].nombreDeVoix > variantes[actuelle].nombreDeVoix }
    }

    func pistesARedecouper(_ t: Transcription) -> [Piste] {
        Piste.allCases.filter { piste in
            t.visibles.contains { $0.piste == piste } && varianteSuivante(piste, t) != nil && t.fragmentsIncomplets(piste).isEmpty
        }
    }
}
