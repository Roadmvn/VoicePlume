import AppKit
import Noyau

/// Ce qui serait interrompu ou perdu en quittant maintenant.
struct QuestionDeSortie: Equatable {
    let titre: String
    let phrase: String
    let rester: String
    let quitter: String

    /// `limite` : date à laquelle le son part, transcrit ou non. Sans elle, la promesse serait fausse au retour d'un long congé.
    static func enregistrement(redige: Bool, limite: Date) -> QuestionDeSortie {
        QuestionDeSortie(
            titre: "Un enregistrement est en cours",
            phrase: "Si vous quittez, il s'arrête. \(redige ? "Le compte rendu" : "La transcription") se préparera à la prochaine ouverture. "
                + rouvrir(limite),
            rester: "Continuer l'enregistrement", quitter: "Arrêter et quitter")
    }
    static let modifications = QuestionDeSortie(
        titre: "Vos dernières modifications ne sont pas enregistrées",
        phrase: "Ce Mac a refusé de les écrire. Si vous quittez, vous pouvez les perdre.", rester: "Rester", quitter: "Quitter quand même")

    /// `enCours` : un moteur travaille. Sinon la préparation attend. `limite` : `nil` si toutes les réunions ont déjà leur texte.
    static func preparation(enCours: Bool, redige: Bool, limite: Date?) -> QuestionDeSortie {
        let nom = redige ? "Un compte rendu" : "Une transcription"
        return QuestionDeSortie(
            titre: enCours ? "\(nom) se prépare" : "\(nom) reste à préparer",
            phrase: "La préparation reprendra à la prochaine ouverture." + (limite.map { " \(rouvrir($0))" } ?? ""),
            rester: "Rester", quitter: "Quitter")
    }

    /// La préparation s'est arrêtée sur un échec avant d'avoir écrit le texte. Rouvrir l'application ne la relance pas.
    static func arretee(_ r: Reunion) -> QuestionDeSortie {
        QuestionDeSortie(
            titre: "«\u{A0}\(r.titre)\u{A0}» n'est pas transcrite",
            phrase: "Sa préparation s'est arrêtée et ne reprendra pas seule. Cliquez sur Rester, puis sur Réessayer dans cette réunion. "
                + "Sinon, le son sera supprimé le \(Horaire.jourEtMois(r.sonAuPlusTard)), sans transcription.",
            rester: "Rester", quitter: "Quitter")
    }

    private static func rouvrir(_ limite: Date) -> String {
        "Rouvrez l'application avant le \(Horaire.jourEtMois(limite)) : ce jour-là, le son est supprimé, même sans transcription."
    }

    /// La touche Retour choisit de rester.
    @MainActor var fenetre: NSAlert {
        let a = NSAlert()
        a.messageText = titre
        a.informativeText = phrase
        a.addButton(withTitle: rester)
        a.addButton(withTitle: quitter)
        return a
    }
}

extension Application {
    /// `nil` : rien à perdre, l'application se ferme sans rien demander.
    var questionDeSortie: QuestionDeSortie? {
        let catalogue = contexte.catalogue, atelier = contexte.atelier
        switch contexte.seance.etat {
        case .enregistre(let id), .arretPropose(let id, _):
            return .enregistrement(redige: atelier.redactionPossible, limite: catalogue[id]?.sonAuPlusTard ?? .now)
        default: break
        }
        catalogue.toutEnregistrer()
        let refus: Set<Probleme> = [.dossierIntrouvable, .disquePlein, .ecritureImpossible]
        // Le disque a pu se libérer depuis : seul un nouvel essai le dit.
        if !catalogue.problemes.isDisjoint(with: refus) { catalogue.reessayer() }
        if !catalogue.problemes.isDisjoint(with: refus) { return .modifications }
        return preparationInachevee
    }

    private var preparationInachevee: QuestionDeSortie? {
        let catalogue = contexte.catalogue, atelier = contexte.atelier
        let aFaire = catalogue.reunions.compactMap { r in atelier.etats[r.id].map { (reunion: r, etat: $0) } }
            .filter { $0.etat.etape != .supprimerSon }
        // Ces réunions perdent tout si le son part avant elles.
        let urgente = aFaire.map(\.reunion).filter { catalogue.presences[$0.id]?.transcription != true }.min { $0.debut < $1.debut }
        let enCours = aFaire.contains { if case .enCours = $0.etat.activite { true } else { false } }
        let attend = aFaire.contains { if case .enAttente = $0.etat.activite { true } else { false } }
        if enCours || attend { return .preparation(enCours: enCours, redige: atelier.redactionPossible, limite: urgente?.sonAuPlusTard) }
        return urgente.map(QuestionDeSortie.arretee)
    }
}

extension NSAppleEventDescriptor {
    /// La session se ferme, ou le Mac redémarre ou s'éteint : personne n'est là pour répondre, et une question bloquerait tout.
    var fermeLeMac: Bool {
        let raison = AEKeyword(kAEQuitReason)
        let code = (attributeDescriptor(forKeyword: raison) ?? paramDescriptor(forKeyword: raison))?.enumCodeValue
        return [kAELogOut, kAEReallyLogOut, kAERestart, kAEShutDown, kAEShowRestartDialog, kAEShowShutdownDialog]
            .contains { code == OSType($0) }
    }

    /// Ouverte par macOS avec la session, et non par la personne.
    var ouvreAvecLaSession: Bool {
        paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}
