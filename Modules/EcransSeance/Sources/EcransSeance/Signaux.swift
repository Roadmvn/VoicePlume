import Noyau

/// Ce que l'enregistreur signale pendant la réunion, et la seule alerte à montrer.
package struct Signaux: Equatable {
    private struct Passager: Equatable {
        let texte: String
        let jusqua: Int
    }

    private struct Disque: Equatable {
        var minutes: Int
        let arret: Int
    }

    private enum Relance: Equatable {
        case enCours(jusqua: Int)
        case sansEffet
    }

    /// L'écoute du son du Mac est ouverte. Cela ne dit pas que macOS le livre : voir `macEntendu`.
    package private(set) var macOuvert = false
    /// Un son du Mac est déjà arrivé dans cette prise.
    private(set) var macEntendu = false
    /// Plus aucun micro.
    private(set) var microAbsent = false
    private(set) var autreSon: String?
    private(set) var micro: Micro?
    private var muettes: Set<Piste> = []
    private var relance: Relance?
    private var disque: Disque?
    private var passager: Passager?

    /// `maintenant` : battements de la séance, une seconde chacun. `branches` : micros encore présents.
    mutating func recevoir(_ evenement: EvenementCapture, maintenant: Int, branches: [Micro]) {
        switch evenement {
        case .ecoute(let e):
            macOuvert = e != .microSeul
            if !macOuvert { macEntendu = false }
        case .autreSon(let application): autreSon = application
        case .micro(let nouveau):
            if let ancien = micro, ancien != nouveau {
                let suite = "L'enregistrement continue avec «\u{A0}\(nouveau.nom)\u{A0}»."
                let debranche = !branches.contains { $0.id == ancien.id }
                passager = Passager(
                    texte: debranche ? "«\u{A0}\(ancien.nom)\u{A0}» débranché. \(suite)" : suite, jusqua: maintenant + 8)
            }
            (micro, microAbsent) = (nouveau, false)
            muettes.remove(.moi)
        case .microAbsent: microAbsent = true
        case .pisteMuette(let piste, _):
            muettes.insert(piste)
            if piste == .autres { macEntendu = false }
        case .pisteRetablie(let piste): muettes.remove(piste)
        case .veille(let debut, let fin):
            passager = Passager(
                texte: "Le Mac était en veille de \(Horaire.heure(debut)) à \(Horaire.heure(fin)). "
                    + "Rien n'a été enregistré pendant ce temps.",
                jusqua: maintenant + 30)
        case .disquePresquePlein(let minutes): disque = Disque(minutes: minutes, arret: maintenant + minutes * 60)
        case .demarre, .arretForce: break
        }
    }

    /// Un son du Mac changerait ce que dit l'écran.
    var macAttendu: Bool { !macEntendu || relance != nil }

    mutating func entendreLeMac() {
        (macEntendu, relance) = (true, nil)
        muettes.remove(.autres)
    }

    mutating func oublierLaRelance() { relance = nil }

    /// Une minute : le temps de répondre à macOS, et que quelqu'un parle.
    mutating func relancer(maintenant: Int) { relance = .enCours(jusqua: maintenant + Int(Seuils.visioMuette)) }

    /// Une piste ouverte ne livre rien : l'écran ne doit pas la dire enregistrée.
    var pisteMuette: Bool { !muettes.isEmpty || relance != nil }

    /// Une application attend du son, et le Mac n'en livre aucun.
    var macMuet: Bool { muettes.contains(.autres) }

    /// Rien n'arrive du micro : qu'il se taise ne dit pas que la salle se tait.
    var microEnPanne: Bool { microAbsent || muettes.contains(.moi) }

    var disquePresquePlein: Bool { disque != nil }

    /// L'enregistreur ne dit pas quand la place revient.
    mutating func oublierLeDisque() { disque = nil }

    mutating func vieillir(maintenant: Int) {
        if let d = disque { disque?.minutes = max(1, (d.arret - maintenant + 59) / 60) }
        if let p = passager, maintenant >= p.jusqua { passager = nil }
        if case .enCours(let jusqua) = relance, maintenant >= jusqua { relance = .sansEffet }
    }

    /// Une seule à la fois, la plus grave d'abord : la voix perdue, puis l'arrêt qui approche, puis le reste.
    /// `visioSansSon` : une visio est en cours et le son du Mac n'est pas enregistré. `aPrevenir` : il l'est, et ses participants ne
    /// le savent peut-être pas.
    func alerte(
        memoire: PressionMemoire, _ problemes: Set<Probleme>, visioSansSon: Bool, aPrevenir: Alerte?, sousUneQuestion: Bool
    ) -> Alerte? {
        if microAbsent { return .microAbsent }
        // Une relance garde la même réponse jusqu'à un son ou la fin de l'appel, même si l'enregistreur redit que la piste est muette.
        if let relance { return relance == .sansEffet ? .visioBloquee : .visioRelancee }
        if macMuet { return .visioMuette }
        if visioSansSon { return .visioSansSon }
        if let disque { return .disque(minutes: disque.minutes) }
        if problemes.contains(.disquePlein) { return .ecritureRefusee(disquePlein: true) }
        if !problemes.isDisjoint(with: [.ecritureImpossible, .dossierIntrouvable]) { return .ecritureRefusee(disquePlein: false) }
        if muettes.contains(.moi) { return .microMuet }
        // Quelques secondes, puis l'alerte qui attend un clic revient. Sous une question, ces lignes en déplaceraient les boutons
        // pendant que la personne vise.
        if let passager, !sousUneQuestion { return .information(passager.texte) }
        return aPrevenir ?? (memoire == .normale ? nil : .memoire)
    }
}

package enum Alerte: Equatable {
    case microAbsent, visioMuette, visioSansSon, visioRelancee, visioBloquee, visioAPrevenir, microMuet, memoire
    /// Le son du Mac s'est ouvert après le début de l'appel.
    case visioEntendue
    case disque(minutes: Int)
    /// Les notes, le titre et les personnes prévenues ne s'écrivent plus. Le son, lui, a sa place réservée.
    case ecritureRefusee(disquePlein: Bool)
    case information(String)

    package var phrase: String {
        switch self {
        case .microAbsent: "Plus aucun micro : les voix autour de vous ne sont plus enregistrées. Branchez un micro."
        case .visioMuette:
            "Aucun son reçu des participants à distance depuis une minute. "
                + "Si quelqu'un parle en ce moment, sa voix n'est pas enregistrée."
        case .visioSansSon: "Une réunion à distance est en cours, mais seul le micro est enregistré."
        case .visioRelancee: "Écoute relancée. Si votre Mac le demande, cliquez sur Autoriser."
        case .visioBloquee:
            "Toujours aucun son des participants à distance. Le micro, lui, est enregistré. Vérifiez l'autorisation après la réunion."
        case .visioAPrevenir: "Un appel a commencé. Prévenez les participants que vous enregistrez."
        case .visioEntendue: "Le son du Mac est maintenant reçu. Prévenez les participants à distance."
        case .microMuet: "Le micro ne reçoit aucun son."
        case .memoire: "Ce Mac manque de mémoire. Fermez les applications inutiles."
        case .disque(let minutes):
            "Disque presque plein. L'enregistrement s'arrêtera dans environ \(minutes) \(minutes > 1 ? "minutes" : "minute")."
        case .ecritureRefusee(let disquePlein):
            "Vos notes ne sont plus gardées, ni l'heure à laquelle vous prévenez une personne : "
                + (disquePlein ? "le disque est plein. Libérez de la place." : "ce Mac refuse de les écrire.")
                + " Le son, lui, continue d'être enregistré."
        case .information(let texte): texte
        }
    }

    package var bouton: String? {
        switch self {
        case .visioMuette: "Relancer l'écoute"
        case .visioSansSon: "Enregistrer aussi le son du Mac"
        case .visioAPrevenir, .visioEntendue: "C'est fait"
        case .microMuet: "Changer de micro"
        case .ecritureRefusee: "Réessayer"
        default: nil
        }
    }
}
