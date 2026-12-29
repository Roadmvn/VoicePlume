import Foundation
import Noyau

// Ce que chaque écran montre, déduit du catalogue, de la file et de la séance. Aucune vue ici.

/// Partie droite de la fenêtre.
enum Droite: Equatable {
    /// Le dossier des réunions manque : le bandeau dit tout.
    case rien
    case vide, aucuneSelection
    case abimee(UUID)
    case enregistrement(Reunion)
    case retrouvee(Reunion)
    case refusee(Reunion)
    /// Le disque a refusé de supprimer cette réunion.
    case suppressionRefusee(Reunion)
    case avancement(Reunion, EtatPreparation)
    case fiche(UUID)
}

/// Où en est vraiment le son d'une réunion au statut `enregistrement`. Seule la séance le sait.
enum Captation: Equatable {
    case demarrage, enCours
    /// Le son ne s'écrit plus, mais la fiche n'a pas pu être mise à jour, par exemple sur un disque plein.
    case arretee
}

/// Troisième ligne d'une réunion dans la liste. Rien une fois la réunion relue et les voix nommées.
enum EtatDeLigne: Equatable {
    case demarrage, enregistrement
    case preparation(etape: Int, sur: Int)
    case attente(Attente)
    case voixANommer, nomsAVerifier, brouillon, interrompue, ficheEnAttente, refus, suppression, illisible, preparationArretee
    /// Le son est parti avant d'être transcrit : il ne reste que les notes.
    case sansTexte

    var texte: String {
        switch self {
        case .demarrage: "Démarrage…"
        case .enregistrement: "Enregistrement en cours"
        case .preparation(let etape, let total): "Préparation : étape \(etape) sur \(total)"
        case .attente(.tour): "En attente"
        case .attente(.preparationDuMac): "En attente de la préparation du Mac"
        case .attente(.enregistrement): "En pause"
        case .attente(.visio): "Attend la fin d'une réunion à distance"
        case .attente(.memoire): "En attente de mémoire"
        case .voixANommer: "Voix à nommer"
        case .nomsAVerifier: "Noms à vérifier"
        case .brouillon: "Brouillon à relire"
        case .interrompue: "Enregistrement interrompu"
        case .ficheEnAttente: "Son gardé, fiche en attente"
        case .refus: "Refus à traiter"
        case .suppression: "Suppression inachevée"
        case .illisible: "Réunion illisible"
        case .preparationArretee: "Préparation interrompue"
        case .sansTexte: "Son supprimé, jamais transcrit"
        }
    }
}

struct GroupeDeReunions: Identifiable, Equatable {
    let titre: String
    var reunions: [Reunion]
    /// Pas le titre : une réunion datée du futur, après un changement d'heure du Mac, peut couper un mois en deux groupes.
    var id: UUID { reunions[0].id }

    /// `reunions` : la plus récente d'abord, comme dans le catalogue.
    static func former(_ reunions: [Reunion], maintenant: Date) -> [GroupeDeReunions] {
        reunions.reduce(into: []) { groupes, r in
            let titre = Dates.groupe(r.debut, maintenant: maintenant)
            if groupes.last?.titre == titre {
                groupes[groupes.count - 1].reunions.append(r)
            } else {
                groupes.append(GroupeDeReunions(titre: titre, reunions: [r]))
            }
        }
    }
}

/// Le seul bandeau affiché, le plus grave d'abord : ce qui se passe, ce qui est gardé, ce qu'il faut faire.
enum Alerte: Equatable {
    case dossier, suppression
    /// La personne n'a plus besoin du son de cette réunion, mais il est encore là.
    case son(UUID)
    case installation, installationAbimee, disque, ecriture, autorisation
    case preparationDuMac(CodeEchec)

    var phrase: String {
        switch self {
        case .dossier:
            "Vos réunions sont introuvables sur ce Mac. Ne créez pas de nouvelle réunion et prévenez la personne "
                + "qui a installé l'application."
        case .suppression: "Une suppression n'a pas abouti : des fichiers restent sur ce Mac. L'application réessaiera aussi toute seule."
        case .son: "Le son n'a pas pu être supprimé : il est encore sur ce Mac."
        case .installation:
            "Installation incomplète. Vous pouvez lire vos réunions, mais pas en enregistrer. Prévenez la personne "
                + "qui a installé l'application."
        case .installationAbimee:
            "Installation abîmée. Vous pouvez lire vos réunions, mais pas en enregistrer. Prévenez la personne "
                + "qui a installé l'application."
        case .disque: "Le disque est plein. Pour enregistrer une réunion ou garder vos corrections, libérez de la place puis cliquez sur « Réessayer »."
        case .ecriture:
            "Vos dernières modifications n'ont pas pu être enregistrées. Le reste est gardé. Laissez l'application ouverte, "
                + "puis réessayez."
        case .autorisation: "Autorisez l’accès au micro pour enregistrer."
        case .preparationDuMac(let code):
            "La préparation de ce Mac n'a pas abouti. Vos enregistrements sont gardés. "
                + (code == .disquePlein ? "Libérez de la place" : "Fermez les applications inutiles") + ", puis réessayez."
        }
    }

    var bouton: String {
        switch self {
        case .dossier, .installation, .installationAbimee: "Vérifier à nouveau"
        case .suppression: "Réessayer la suppression"
        case .son: "Supprimer le son"
        case .disque, .ecriture, .preparationDuMac: "Réessayer"
        case .autorisation: "Autoriser le micro"
        }
    }

    /// Dans ce cas, enregistrer n'est pas proposé.
    var empecheEnregistrer: Bool {
        switch self {
        case .dossier, .installation, .installationAbimee, .disque, .autorisation: true
        case .suppression, .son, .ecriture, .preparationDuMac: false
        }
    }
}

extension EtatSeance {
    /// Ni enregistrement, ni question en attente d'une réponse.
    var libre: Bool {
        switch self {
        case .repos, .proposee: true
        default: false
        }
    }
}

extension Reunion {
    /// La réunion continue peut-être encore : enregistrer la suite a un sens.
    func coupeeDepuisPeu(_ maintenant: Date) -> Bool { maintenant.timeIntervalSince(fin) < Seuils.suiteProposee }

    /// Date à laquelle une coupure restée sans réponse est préparée. Même calcul que `Purge.pour`.
    var prepareeSansReponse: Date { fin.addingTimeInterval(Double(Seuils.joursAvantPreparation) * 86_400) }
}

@MainActor
extension Contexte {
    var aucuneReunion: Bool { catalogue.reunions.isEmpty && catalogue.illisibles.isEmpty }

    // MARK: Partie droite

    var droite: Droite {
        guard let id = aiguillage.reunion, catalogue[id] != nil || catalogue.illisibles.contains(id) else {
            if catalogue.problemes.contains(.dossierIntrouvable) { return .rien }
            return aucuneReunion ? .vide : .aucuneSelection
        }
        guard let r = catalogue[id], !catalogue.illisibles.contains(id) else { return .abimee(id) }
        switch r.statut {
        case .enregistrement: return .enregistrement(r)
        case .interrompue: return .retrouvee(r)
        case .refusee: return .refusee(r)
        case .aSupprimer: return .suppressionRefusee(r)
        case .acceptee: break
        }
        // L'avancement tient la place du compte rendu. Les autres onglets, ou une ancienne version, sont dans la fiche.
        // Un son à supprimer ne prépare rien : le bandeau de la fenêtre le dit.
        guard aiguillage.onglet == .resume, let p = preparation(r), p.etape != .supprimerSon,
            let presence = catalogue.presences[id], presence.versions.isEmpty,
            !presence.transcription || etapes(r).contains(.rediger)
        else { return .fiche(id) }
        return .avancement(r, p)
    }

    /// Étapes de calcul montrées à l'écran. La suppression du son a sa propre ligne : elle attend la personne.
    func etapes(_ r: Reunion) -> [EtapePreparation] {
        atelier.redactionPossible && r.versionVoulue > 0 ? [.transcrire, .separer, .rediger] : [.transcrire, .separer]
    }

    /// `nil` : plus rien à préparer. Entre un clic et l'examen par la file, la réunion est simplement en attente.
    func preparation(_ r: Reunion) -> EtatPreparation? {
        if let e = atelier.etats[r.id] { return e }
        guard let p = catalogue.presences[r.id], !p.transcription, let etape = EtapePreparation.suivante(r, p) else { return nil }
        return EtatPreparation(etape: etape, activite: .enAttente(.tour))
    }

    /// La file supprime le son dès que la personne n'en a plus besoin : s'il est encore là, la suppression a échoué.
    func sonNonSupprime(_ id: UUID) -> Bool {
        if let e = atelier.etats[id], e.etape == .supprimerSon, case .arretee = e.activite { return true }
        guard let p = catalogue.presences[id] else { return false }
        return p.son && p.transcription && catalogue[id]?.sonInutileLe != nil
    }

    func captation(_ id: UUID) -> Captation {
        switch seance.etat {
        case .demarrage(id): .demarrage
        case .enregistre(id), .arretPropose(id, _): .enCours
        default: .arretee
        }
    }

    /// Sans extrait à écouter, ou avec le propriétaire du Mac pour seule voix, il n'y a personne à nommer.
    func voixANommer(_ r: Reunion) -> Bool {
        guard let p = catalogue.presences[r.id], p.transcription, p.voix, r.nomsReglesLe == nil else { return false }
        return r.controle?.aDesVoixANommer != false
    }

    /// « Plus tard » conserve les noms saisis sans les valider. Le nom du propriétaire seul ne suffit pas.
    func nomsCommences(_ r: Reunion) -> Bool {
        r.noms.contains { $0.key != 0 && !$0.value.allSatisfy(\.isWhitespace) }
    }

    // MARK: Liste

    func etatDeLigne(_ r: Reunion) -> EtatDeLigne? {
        switch r.statut {
        case .enregistrement:
            return switch captation(r.id) {
            case .demarrage: .demarrage
            case .enCours: .enregistrement
            case .arretee: .ficheEnAttente
            }
        case .interrompue: return .interrompue
        case .refusee: return .refus
        case .aSupprimer: return .suppression
        case .acceptee: break
        }
        if catalogue.illisibles.contains(r.id) { return .illisible }
        if let p = preparation(r) {
            switch p.activite {
            case .arretee: return p.etape == .supprimerSon ? .suppression : .preparationArretee
            case .enAttente(let attente): return .attente(attente)
            case .enCours:
                let etapes = etapes(r)
                if let rang = etapes.firstIndex(of: p.etape) { return .preparation(etape: rang + 1, sur: etapes.count) }
            }
        }
        if let p = catalogue.presences[r.id], r.sonPerdu(p) != nil { return .sansTexte }
        if voixANommer(r) { return nomsCommences(r) ? .nomsAVerifier : .voixANommer }
        return r.reluLe == nil && catalogue.presences[r.id]?.versions.isEmpty == false ? .brouillon : nil
    }

    /// Réunions abîmées dont même la fiche est illisible. Les autres gardent leur ligne et leur titre.
    var sansFiche: [UUID] { catalogue.illisibles.filter { catalogue[$0] == nil } }

    /// À la réouverture, la fenêtre s'ouvre sur la réunion qui attend une réponse.
    func ouvrirCeQuiAttend() {
        guard aiguillage.reunion == nil else { return }
        aiguillage.reunion = catalogue.reunions.first { [.interrompue, .refusee].contains($0.statut) }?.id
    }

    /// Un titre vide ne remplace rien.
    func renommer(_ id: UUID, _ titre: String) {
        let titre = titre.trimmingCharacters(in: .whitespacesAndNewlines)
        if !titre.isEmpty, titre != catalogue[id]?.titre { catalogue.modifier(id) { $0.titre = titre } }
    }

    // MARK: Bandeau

    /// La plus grave d'abord. Le bandeau montre la première, les autres comptent aussi pour savoir si enregistrer est possible.
    /// `affichee` : réunion montrée à droite.
    func alertes(_ micro: EtatMicro, affichee: UUID? = nil) -> [Alerte] {
        let problemes = catalogue.problemes
        // La page d'une réunion qui résiste le dit déjà, avec son bouton.
        let dejaDit = affichee.flatMap { catalogue[$0]?.statut } == .aSupprimer
        // Le son du Mac, lui, est facultatif.
        let refuse = micro == .jamaisDemande || micro == .refuse
        let panne: Alerte? = if case .arrete(let code) = atelier.mac { .preparationDuMac(code) } else { nil }
        let presentes: [Alerte?] = [
            problemes.contains(.dossierIntrouvable) ? .dossier : nil,
            problemes.contains(.suppressionImpossible) && !dejaDit ? .suppression : nil,
            affichee.flatMap { sonNonSupprime($0) ? .son($0) : nil },
            problemes.contains(.modelesManquants) ? .installation : nil,
            problemes.contains(.modelesAbimes) ? .installationAbimee : nil,
            problemes.contains(.disquePlein) ? .disque : nil,
            problemes.contains(.ecritureImpossible) ? .ecriture : nil,
            refuse && seance.etat.libre ? .autorisation : nil, panne,
        ]
        return presentes.compactMap(\.self)
    }

    /// Si seul le micro manque, la fiche peut ouvrir le rappel sur la bonne réunion.
    func microAReautoriser(_ micro: EtatMicro) -> Bool {
        guard case .retrouvee(let r) = droite, r.duree > 0, catalogue.presences[r.id]?.son == true,
            catalogue.reglages.accueil >= 5, seance.etat.libre else { return false }
        return alertes(micro).filter(\.empecheEnregistrer) == [.autorisation]
    }

    func reparer(_ alerte: Alerte) {
        switch alerte {
        case .dossier, .suppression, .disque, .ecriture:
            catalogue.reessayer()
            // La file s'arrête quand le dossier ou la place manque : elle repart ici sans attendre la prochaine purge.
            atelier.demarrer()
        case .son(let id): supprimerLeSon(id)
        case .installation, .installationAbimee, .preparationDuMac: atelier.demarrer()
        case .autorisation:
            // Comme depuis la barre de menus : une fois finies les cinq pages du premier lancement, une autorisation perdue se
            // redonne dans le panneau du rappel.
            if catalogue.reglages.accueil < 5 { aiguillage.ouvrirMiseEnPlace() } else { seance.demander(suiteDe: nil) }
        }
    }

    // MARK: Réponses de la personne

    /// La réunion coupée, ou ce qui précède un refus, part à la préparation.
    func preparer(_ id: UUID) {
        catalogue.modifier(id) { $0.statut = .acceptee }
        atelier.examiner(id)
    }

    /// Rien à transcrire : le son part, les notes restent.
    func garderLesNotes(_ id: UUID) {
        catalogue.supprimerTranscription(id)
        // La suppression a échoué : la réunion garde son action, et le bandeau dit pourquoi.
        guard catalogue.presences[id]?.son != true else { return }
        catalogue.modifier(id) {
            $0.statut = .acceptee
            $0.versionVoulue = 0
        }
        atelier.examiner(id)
        aiguillage.montrer(id, .notes)
    }

    func supprimerLeSon(_ id: UUID) {
        // Après un échec, la file attend une demande explicite.
        let encore = sonNonSupprime(id)
        catalogue.jeterLeSon(id)
        if encore { atelier.reessayer(id) } else { atelier.examiner(id) }
    }

    func lireLaTranscription(_ id: UUID) { aiguillage.montrer(id, .transcription) }
}
