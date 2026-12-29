import Foundation
import Noyau
import SwiftUI

/// Ce que la fiche montre d'une réunion et ce qu'on peut y changer. Une seule par fiche ouverte, commune aux quatre onglets :
/// une correction ne dépend donc pas de l'onglet affiché.
@MainActor @Observable
package final class Lecture {
    package let id: UUID
    @ObservationIgnored let contexte: Contexte
    @ObservationIgnored private let initiale: Reunion

    private(set) var chargee = false
    package private(set) var transcription: Transcription?
    package private(set) var compteRendu: CompteRendu?
    /// `nil` une fois les noms validés : ce fichier part avec les extraits.
    private(set) var separation: Separation?
    /// Pistes dont le son peut encore être écouté.
    private(set) var ecoutables: Set<Piste> = []
    /// Voix citées quelque part. Reste juste quand la transcription est supprimée.
    private(set) var voix: [Int] = []
    /// Numéros des prises de parole marquées comme peu sûres.
    private(set) var marquees: Set<Int> = []
    private(set) var sonDifficile = false

    package var detaille: Bool {
        get { contexte.aiguillage.detaille }
        set { contexte.aiguillage.detaille = newValue }
    }
    package private(set) var enCorrection = false
    package var avecEchos = false
    /// Onglet d'où vient la personne quand elle a cliqué sur une heure.
    private(set) var retour: Onglet?
    private var origine: UUID?
    /// Ligne à retrouver après une écoute ou depuis le rappel des tâches à vérifier.
    var cibleDeLecture: UUID?
    let lecteur: LecteurDeSon

    package init?(_ contexte: Contexte, reunion id: UUID, lecteur: LecteurDeSon = LecteurDeSon()) {
        guard let reunion = contexte.catalogue[id] else { return nil }
        self.id = id
        self.contexte = contexte
        self.lecteur = lecteur
        initiale = reunion
    }

    var catalogue: Catalogue { contexte.catalogue }
    package var reunion: Reunion { catalogue[id] ?? initiale }
    var presence: Presence {
        catalogue.presences[id] ?? Presence(son: false, voix: false, mots: false, transcription: false, versions: [])
    }
    var etiquettes: Etiquettes { Etiquettes(reunion.noms) }
    package var participants: [String] { etiquettes.participants(transcription?.voix ?? voix) }
    var preparation: EtatPreparation? { contexte.atelier.etats[id] }

    /// Le Mac refuse d'écrire : les dernières corrections attendent dans le catalogue.
    package var ecritureRefusee: Bool {
        !catalogue.problemes.isDisjoint(with: [.disquePlein, .ecritureImpossible, .dossierIntrouvable])
    }

    // MARK: Lire

    /// Tout ce qui oblige à relire les fichiers. « Qui parle ? » peut avoir changé la transcription quand sa fenêtre se ferme.
    struct Cle: Equatable {
        let presence: Presence
        let version: Int?
        let nommage: Bool
    }

    var cle: Cle {
        Cle(
            presence: presence, version: reunion.versionAffichee,
            nommage: contexte.aiguillage.demande == .nommerLesVoix(id))
    }

    package func charger() {
        // Un dossier injoignable un instant ne vide pas l'écran : un texte n'en part que si son fichier est parti.
        transcription = presence.transcription ? catalogue.transcription(id) ?? transcription : nil
        let affiche = compteRendu.flatMap { presence.versions.contains($0.version) ? $0 : nil }
        // Pendant la correction, une ligne vidée pour être retapée n'est plus dans le fichier.
        compteRendu = enCorrection && affiche != nil ? affiche : catalogue.compteRendu(id) ?? affiche
        separation = try? contexte.rangement.separation(id)
        let dossier = contexte.rangement.dossier(id)
        ecoutables = presence.son ? Set(Piste.allCases.filter { dossier.existe(.prepare($0)) }) : []
        releverLesVoix()
        releverLesDoutes()
        chargee = true
    }

    func releverLesVoix() {
        voix = Set((transcription?.voix ?? []) + reunion.noms.keys + (compteRendu?.voixCitees ?? [])).sorted()
    }

    /// Les prises de parole peu sûres, au plus une sur trois : les moins sûres. Une marque partout n'est plus lue par personne.
    /// Mesuré sur huit réunions d'essai : un mot faux sur trois dans celles qui la portent, un sur quatorze dans les autres.
    /// Corrigée, une prise de parole garde son rang : sinon une autre prendrait sa marque.
    private func releverLesDoutes() {
        let visibles = transcription?.visibles ?? [], controle = reunion.controle
        let peuSures = visibles.filter { controle?.estPeuSure($0) == true }
        marquees = Set(peuSures.sorted { $0.confiance < $1.confiance }.prefix(max(1, visibles.count / 3)).map(\.numero))
        sonDifficile = 2 * peuSures.count { $0.corrigee != true } > visibles.count
    }

    /// Prise de parole visible à cet instant. `nil` : l'heure s'affiche sans être cliquable.
    package func passage(a instant: Double) -> Replique? {
        transcription.flatMap { Transcription(variante: $0.variante, repliques: $0.visibles).replique(a: instant) }
    }

    struct Verification: Identifiable {
        let id: UUID
        let onglet: Onglet
        let libelle: String
    }

    /// Une entrée par rubrique non vide, dans l’ordre des lignes à l’écran.
    var verifications: [Verification] {
        guard let c = compteRendu?.propre else { return [] }
        var questions: [Verification] = []
        func ajouter(_ lignes: [UUID], _ onglet: Onglet, _ nom: String) {
            guard let premiere = lignes.first else { return }
            let libelle = Phrases.compter(lignes.count, nom, nom + "s")
            questions.append(Verification(id: premiere, onglet: onglet, libelle: libelle))
        }
        ajouter(c.decisions.filter(\.aVerifier).parHeure(\.preuves).map(\.id), .resume, "décision")
        ajouter(c.questions.filter(\.aVerifier).parHeure(\.preuves).map(\.id), .resume, "question")
        ajouter(c.taches.filter(\.aVerifier).parHeure(\.preuves).map(\.id), .taches, "tâche")
        return questions
    }

    var rappelDesVerifications: String? {
        var elements = verifications.map(\.libelle)
        guard let dernier = elements.popLast() else { return nil }
        return (elements.isEmpty ? "" : elements.joined(separator: ", ") + " et ") + dernier + " à vérifier"
    }

    func verifier(_ rubrique: Verification) {
        cibleDeLecture = rubrique.id
        contexte.aiguillage.onglet = rubrique.onglet
    }

    package func ouvrir(_ instant: Double, depuis ligne: UUID? = nil) {
        origine = ligne
        let depart = contexte.aiguillage.onglet
        contexte.aiguillage.instant = instant
        contexte.aiguillage.onglet = .transcription
        retour = depart
    }

    func revenir() {
        if let retour {
            cibleDeLecture = origine
            contexte.aiguillage.onglet = retour
        }
    }

    /// Un onglet choisi à la main oublie le passage ouvert.
    package func ongletChange() {
        guard contexte.aiguillage.onglet != .transcription else { return }
        contexte.aiguillage.instant = nil
        retour = nil
        origine = nil
        lecteur.arreter()
    }

    /// Après la fermeture, Cmd Z n'a plus rien à changer ici.
    package func fermer(_ annulation: UndoManager?) {
        lecteur.arreter()
        annulation?.removeAllActions(withTarget: catalogue)
    }

    // MARK: Corriger

    package func commencerLaCorrection() {
        // Une nouvelle rédaction peut arriver pendant la frappe : la personne garde sous les yeux la version qu'elle corrige.
        if redactionAttendue, let version = compteRendu?.version { catalogue.modifier(id) { $0.versionAffichee = version } }
        enCorrection = true
    }

    package func terminerLaCorrection() {
        enCorrection = false
        compteRendu = compteRendu?.propre
    }

    /// Rend ce que le champ doit montrer : un titre effacé redevient le titre par défaut, un titre que le disque refuse reste tapé.
    @discardableResult
    package func renommer(_ titre: String) -> String {
        let propre = titre.trimmingCharacters(in: .whitespacesAndNewlines)
        let nouveau = propre.isEmpty ? Horaire.titreParDefaut(reunion.debut) : propre
        // Le champ se ferme aussi quand la réunion vient d'être supprimée.
        if nouveau != reunion.titre, catalogue[id] != nil { catalogue.modifier(id) { $0.titre = nouveau } }
        return nouveau
    }

    package func corriger(_ changement: (inout CompteRendu) -> Void) {
        guard var nouveau = compteRendu else { return }
        changement(&nouveau)
        // Un champ qui se ferme renvoie son texte, même inchangé. Le catalogue croirait que la personne garde un texte qu'elle a supprimé
        // et que le disque a retenu.
        guard nouveau != compteRendu else { return }
        compteRendu = nouveau
        // Une ligne ajoutée et pas encore remplie reste à l'écran, jamais dans le fichier.
        catalogue.corriger(nouveau.propre, pour: id)
    }

    package func corriger(_ changement: (inout Transcription) -> Void) {
        guard var nouvelle = transcription else { return }
        changement(&nouvelle)
        guard nouvelle != transcription else { return }
        transcription = nouvelle
        releverLesDoutes()
        catalogue.corriger(nouvelle, pour: id)
    }

    /// Champ où l'on lit des noms et où l'on enregistre des marques.
    package func champ(_ texte: WritableKeyPath<CompteRendu, String> & Sendable) -> Binding<String> {
        Binding { [self] in
            etiquettes.afficher(compteRendu?[keyPath: texte] ?? "")
        } set: { [self] saisi in
            corriger { [self] (c: inout CompteRendu) in retaper(&c[keyPath: texte], saisi) }
        }
    }

    package func champ<E: Identifiable>(
        _ liste: WritableKeyPath<CompteRendu, [E]> & Sendable, _ element: E.ID, _ texte: WritableKeyPath<E, String> & Sendable
    ) -> Binding<String> where E.ID: Sendable {
        Binding { [self] in
            etiquettes.afficher(compteRendu?[keyPath: liste].first { $0.id == element }?[keyPath: texte] ?? "")
        } set: { [self] saisi in
            changer(liste, element) { [self] in retaper(&$0[keyPath: texte], saisi) }
        }
    }

    /// Rendu tel qu'il s'affichait, un texte garde ses marques : deux voix au même nom échangeraient la leur.
    func retaper(_ texte: inout String, _ saisi: String) {
        if saisi != etiquettes.afficher(texte) { texte = etiquettes.poser(saisi, voix: voix) }
    }

    package func changer<E: Identifiable>(
        _ liste: WritableKeyPath<CompteRendu, [E]>, _ element: E.ID, _ changement: (inout E) -> Void
    ) {
        corriger { (c: inout CompteRendu) in
            if let rang = c[keyPath: liste].firstIndex(where: { $0.id == element }) { changement(&c[keyPath: liste][rang]) }
        }
    }

    /// Un choix fait d'un clic, annulable avec Cmd Z. Le reste de la ligne a pu être corrigé depuis : il n'est pas touché.
    package func choisir<E: Identifiable, V: Sendable>(
        _ valeur: V, _ champ: WritableKeyPath<E, V> & Sendable, _ element: E.ID, _ liste: WritableKeyPath<CompteRendu, [E]> & Sendable,
        annulation: UndoManager?
    ) where E.ID: Sendable {
        guard let avant = compteRendu?[keyPath: liste].first(where: { $0.id == element })?[keyPath: champ] else { return }
        changer(liste, element) { $0[keyPath: champ] = valeur }
        surAnnulation(annulation) { $0.choisir(avant, champ, element, liste, annulation: $1) }
    }

    /// Ajout et retrait s'annulent l'un l'autre avec Cmd Z.
    package func ajouter<E: Identifiable>(
        _ element: E, _ liste: WritableKeyPath<CompteRendu, [E]> & Sendable, rang: Int? = nil, annulation: UndoManager?
    ) where E: Sendable, E.ID: Sendable {
        corriger { (c: inout CompteRendu) in
            c[keyPath: liste].insert(element, at: min(rang ?? .max, c[keyPath: liste].count))
        }
        surAnnulation(annulation) { $0.retirer(element.id, liste, annulation: $1) }
    }

    package func retirer<E: Identifiable>(
        _ id: E.ID, _ liste: WritableKeyPath<CompteRendu, [E]> & Sendable, annulation: UndoManager?
    ) where E: Sendable, E.ID: Sendable {
        guard let compteRendu, let rang = compteRendu[keyPath: liste].firstIndex(where: { $0.id == id }) else { return }
        let (version, element) = (compteRendu.version, compteRendu[keyPath: liste][rang])
        corriger { (c: inout CompteRendu) in _ = c[keyPath: liste].remove(at: rang) }
        surAnnulation(annulation) {
            // La ligne ne revient pas dans une autre version, ouverte entre-temps.
            if $0.compteRendu?.version == version { $0.ajouter(element, liste, rang: rang, annulation: $1) }
        }
    }

    /// `UndoManager` ne retient pas sa cible : viser cette fiche ferait planter l'application au premier Cmd Z après sa fermeture.
    func surAnnulation(_ annulation: UndoManager?, _ geste: @escaping @MainActor (Lecture, UndoManager?) -> Void) {
        // Un champ resté actif garderait le prochain Cmd Z pour sa propre frappe.
        if let fenetre = NSApp?.keyWindow, fenetre.firstResponder is NSText { fenetre.makeFirstResponder(nil) }
        annulation?.registerUndo(withTarget: catalogue) { [weak self, weak annulation] _ in
            MainActor.assumeIsolated { if let self { geste(self, annulation) } }
        }
    }

    // MARK: Relire

    /// Le son ne sert plus à rien une fois le compte rendu relu : il part aussitôt. L'un ne va pas sans l'autre.
    package func marquerRelu() {
        let revision = reunion.revision
        guard compteRendu != nil, !catalogue.transcriptionEnAttente(id) else { return }
        corriger { (c: inout CompteRendu) in
            c.reluLe = .now
            c.revisionRelue = revision
        }
        // La relecture d'abord sur le disque : la suppression du son est sans retour.
        catalogue.toutEnregistrer()
        if ecritureRefusee { remettreEnBrouillon() } else { supprimerLeSon() }
    }

    package func remettreEnBrouillon() {
        corriger { (c: inout CompteRendu) in (c.reluLe, c.revisionRelue) = (nil, nil) }
    }

    package func supprimerLeSon() {
        lecteur.arreter()
        catalogue.jeterLeSon(id)
        contexte.atelier.examiner(id)
    }

    var phraseDuSon: String? {
        // Pas un mot d'écrit : il n'y a rien à relire, seulement une date.
        if presence.son, reunion.sonInutileLe == nil, compteRendu == nil, transcription?.visibles.isEmpty == true {
            return "Le son est gardé jusqu'au \(Horaire.jourEtMois(reunion.sonAuPlusTard)) au plus tard."
        }
        return reunion.sonEnMots(presence, redige: compteRendu != nil || redactionPrevue)
    }

    // MARK: Rédiger à nouveau

    var redactionAttendue: Bool { reunion.versionVoulue > (presence.versions.last ?? 0) }
    /// Attendue, et ce Mac sait la faire.
    var redactionPrevue: Bool { redactionAttendue && contexte.atelier.redactionPossible }

    /// Rien à proposer sans texte à lire, sans modèle installé, quand une rédaction est déjà demandée ou ne peut pas être notée.
    package var peutRediger: Bool {
        !(transcription?.visibles.isEmpty ?? true) && contexte.atelier.redactionPossible && !redactionAttendue && !tropCourte
            && !ecritureRefusee
    }

    var tropCourte: Bool { reunion.controle.map { $0.parole < Seuils.paroleMinimale } ?? false }
    package var depassee: Bool {
        compteRendu.map { catalogue.transcriptionEnAttente(id) || $0.aRevoir(pour: reunion.revision) } ?? false
    }

    package func rediger(_ modele: ModeleCompteRendu) {
        let version = (presence.versions.last ?? 0) + 1
        // Le moteur lit le fichier : les dernières corrections doivent y être.
        catalogue.toutEnregistrer()
        catalogue.modifier(id) {
            $0.modele = modele.id
            $0.versionVoulue = version
            $0.versionAffichee = nil
        }
        contexte.atelier.examiner(id)
    }

    package func montrer(version: Int?) { catalogue.modifier(id) { $0.versionAffichee = version } }

    // MARK: Supprimer

    package func supprimerLaVersion() {
        guard let version = compteRendu?.version else { return }
        let attendue = redactionAttendue
        enCorrection = false
        catalogue.supprimerCompteRendu(id, version: version)
        // Supprimer l'ancienne version ne renonce pas à celle qui se rédige.
        if attendue { rediger(.trouver(reunion.modele)) } else { contexte.atelier.examiner(id) }
    }

    package func supprimerLaTranscription() {
        enCorrection = false
        lecteur.arreter()
        catalogue.supprimerTranscription(id)
        contexte.atelier.examiner(id)
    }

    // MARK: Copier et exporter

    /// Ce que montre l'écran. Les notes privées n'y entrent que sur demande.
    package func document(avecNotes: Bool = false) -> DocumentReunion {
        var fiche = reunion
        // Une correction visible peut attendre le disque. Ne jamais présenter sa synthèse comme déjà relue.
        if catalogue.transcriptionEnAttente(id) { fiche.revision += 1 }
        return DocumentReunion(
            reunion: fiche, transcription: transcription, compteRendu: compteRendu?.propre,
            notes: avecNotes ? catalogue.notes[id] ?? "" : "", proprietaire: reunion.proprietaire(catalogue.reglages))
    }

    package func copier() {
        let contenu: Contenu =
            switch contexte.aiguillage.onglet {
            case .resume: .compteRendu(detaille: detaille)
            case .taches: .taches
            case .transcription: .transcription
            case .notes: .notes
            }
        contexte.exportateur.copier(document(avecNotes: contenu == .notes), contenu)
    }
}

extension CompteRendu {
    /// Sans les lignes laissées vides ni les espaces autour d'un nom tapé.
    var propre: CompteRendu {
        var c = self
        c.decisions.removeAll { $0.texte.estVide }
        c.questions.removeAll { $0.texte.estVide }
        c.taches.removeAll { $0.action.estVide }
        for rang in c.taches.indices {
            if case .nom(let n) = c.taches[rang].responsable {
                c.taches[rang].responsable = .nom(n.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return c
    }

    var voixCitees: [Int] {
        let textes = [resume] + sujets.flatMap { [$0.titre, $0.texte] } + (decisions + questions).map(\.texte)
            + taches.flatMap { [$0.action, $0.echeance ?? ""] }
        return textes.flatMap { $0.matches(of: /⟦(\d{1,4})⟧/).compactMap { Int($0.output.1) } }
            + taches.compactMap { if case .voix(let n) = $0.responsable { n } else { nil } }
    }
}

extension Reunion {
    /// Nom à porter dans les documents. À défaut, celui de la session du Mac.
    func proprietaire(_ reglages: Reglages) -> String {
        noms[0].flatMap { $0.estVide ? nil : $0 } ?? reglages.proprietaire
    }
}

extension String {
    var estVide: Bool { allSatisfy(\.isWhitespace) }
}
