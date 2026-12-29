import Foundation
import Observation

// Ce que les écrans partagent. Tout vit sur le fil principal.

// MARK: Enregistrement en cours

public enum CauseArret: Sendable, Equatable {
    case clic
    /// Seulement après une réunion à distance, comme les deux cas suivants : autour d'une table, une application qui prend ou lâche le
    /// micro ne demande rien. Tant que quelqu'un parle, l'enregistrement continue.
    case visioTerminee
    /// Une autre visio commence, et le son du Mac est enregistré. Ses participants ne sont peut-être pas prévenus : sans accord,
    /// l'enregistrement s'arrête et rien d'elle n'est gardé.
    case autreVisio
    /// L'application de la première visio reprend le micro après un moment : la même réunion, ou la suivante. Seule la personne le
    /// sait. Sans réponse, rien ne s'arrête.
    case visioReprise
    /// Plus personne ne parle depuis `Seuils.silenceProlonge`, à distance ou autour d'une table.
    case silence
}

public enum EtatSeance: Sendable, Equatable {
    case repos
    case proposee(application: String)
    /// « Avez-vous prévenu tout le monde ? » Seul passage vers l'enregistrement.
    case rappel(suiteDe: UUID?)
    case demarrage(UUID)
    case enregistre(UUID)
    /// L'enregistrement continue pendant la question.
    case arretPropose(UUID, CauseArret)
    case refus(UUID)
}

@MainActor
public protocol Seance: AnyObject, Observable {
    var etat: EtatSeance { get }
    /// Une visio utilise le micro en ce moment.
    var visioEnCours: Bool { get }
    /// Ouvre le rappel. `suiteDe` : réunion coupée à continuer, dans une nouvelle prise.
    func demander(suiteDe reunion: UUID?)
    /// Ouvre la question de fin.
    func demanderArret()
    /// Arrête aussitôt, puis demande quoi garder.
    func refuser()
    /// Arrêt sans question, avant de quitter l'application.
    func arreter() async
}

// MARK: Préparation des comptes rendus

public enum PressionMemoire: Sendable, Equatable {
    case normale, forte, critique
}

public enum Attente: Sendable, Equatable {
    /// Une autre réunion passe avant.
    case tour
    /// Les modèles se préparent, à l'installation ou après une mise à jour.
    case preparationDuMac
    case enregistrement
    /// Une visio tient le micro, même si elle n'est pas enregistrée. `Atelier.insister` passe outre.
    case visio
    /// Pas assez de place pour ouvrir le modèle (`Machine.aLaPlace`), ou alerte de macOS.
    case memoire
}

public struct EtatPreparation: Sendable, Equatable {
    public enum Activite: Sendable, Equatable {
        case enAttente(Attente)
        /// `resteSecondes` : seulement si ce Mac a déjà mesuré cette étape.
        case enCours(part: Double, resteSecondes: Double?)
        case arretee(CodeEchec)
    }

    /// Les étapes précédentes sont finies, sauf la suppression du son, qui peut attendre la personne : voir `Presence.son`.
    public let etape: EtapePreparation
    public let activite: Activite

    public init(etape: EtapePreparation, activite: Activite) {
        self.etape = etape
        self.activite = activite
    }
}

public enum EtatDuMac: Sendable, Equatable {
    case aPreparer, enPreparation, pret
    case arrete(CodeEchec)
}

/// Une seule file, un seul moteur à la fois, aucun pendant un enregistrement, aucune rédaction pendant une visio.
/// Un écran ne donne pas d'ordre à la file : il change la fiche par `Catalogue`, puis appelle `examiner`.
/// Pose `Catalogue.avantSuppression` pour lâcher la réunion qu'un moteur est en train de lire.
@MainActor
public protocol Atelier: AnyObject, Observable {
    /// Réunions auxquelles il reste une étape. Une réunion prête n'y est plus.
    var etats: [UUID: EtatPreparation] { get }
    var memoire: PressionMemoire { get }
    var mac: EtatDuMac { get }
    /// Faux tant qu'aucun modèle de rédaction n'est installé : la préparation s'arrête à la transcription.
    var redactionPossible: Bool { get }
    /// Faux = le bouton de question n'est pas affiché.
    var questionsPossibles: Bool { get }
    /// `nil` = une question peut partir tout de suite. Une visio non enregistrée ne la retient pas : c'est la personne qui demande.
    var attenteQuestion: Attente? { get }

    /// Au lancement et après chaque purge : reprend toute réunion à laquelle il manque une étape, prépare le Mac si nécessaire.
    func demarrer()
    /// À appeler quand le statut, les noms, l'accord sur le son ou la version voulue d'une réunion ont changé.
    func examiner(_ id: UUID)
    /// Oublie le dernier échec et recommence l'étape.
    func reessayer(_ id: UUID)
    /// La personne veut ce compte rendu tout de suite : passe outre une visio ou une mémoire trop juste, jamais un enregistrement
    /// ni l'alerte critique de macOS.
    func insister(_ id: UUID)
    /// Vrai : le moteur en cours est arrêté, son étape sera refaite.
    func enregistrementEnCours(_ actif: Bool)
    func demander(_ question: String) async throws -> Reponse
    /// Avant de quitter.
    func arreter() async
}

// MARK: Réunions et réglages

/// Du plus grave au moins grave : le bandeau montre le premier.
public enum Probleme: Sendable, CaseIterable {
    /// Le dossier des réunions manque vraiment. Un seul fichier qui résiste donne l'un des deux derniers.
    case dossierIntrouvable
    /// Des fichiers que la personne croit partis sont encore sur ce Mac.
    case suppressionImpossible
    case modelesManquants
    /// Un modèle ne correspond plus à son empreinte.
    case modelesAbimes
    case disquePlein
    case ecritureImpossible
}

/// Réunions, textes et réglages tels que les écrans les voient. Seul chemin pour les lire et les modifier.
/// Les textes sont écrits après une seconde de calme. Ce qui n'a pas pu être écrit ou supprimé reste en mémoire et sera retenté.
@MainActor @Observable
public final class Catalogue {
    public private(set) var reunions: [Reunion] = []
    public private(set) var presences: [UUID: Presence] = [:]
    /// Une réunion abîmée est listée à part, avec sa propre action. Les autres restent ouvertes.
    public private(set) var illisibles: [UUID] = []
    /// Notes privées, les mêmes dans la petite fenêtre et dans la fiche.
    public private(set) var notes: [UUID: String] = [:]
    public private(set) var reglages = Reglages()
    /// Tout ce qui ne va pas. À lire avant d'interdire un geste : le bandeau n'en montre qu'un.
    public private(set) var problemes: Set<Probleme> = []
    /// Montré dans un bandeau. Un seul à la fois, le plus grave : une fois réglé, il laisse la place au suivant.
    public var probleme: Probleme? { Probleme.allCases.first(where: problemes.contains) }

    @ObservationIgnored public let rangement: any Rangement
    /// Posée par l'atelier : arrête le moteur qui lit cette réunion. Sans cela, il recréerait le dossier d'une réunion supprimée.
    @ObservationIgnored public var avantSuppression: @MainActor (UUID) -> Void = { _ in }
    @ObservationIgnored private var enAttente: [Place: EnAttente] = [:]
    @ObservationIgnored private var refusees: [Suppression: Probleme] = [:]
    @ObservationIgnored private var conformite: Conformite?

    // En secondes. Remplacés par les tests.
    @ObservationIgnored var calme = 1.0
    @ObservationIgnored var nouvelEssai = 30.0

    private struct Place: Hashable {
        let reunion: UUID
        let fichier: DossierReunion.Fichier
    }

    private enum Texte {
        case transcription(Transcription), compteRendu(CompteRendu), notes(String)
    }

    /// Texte que le disque n'a pas encore. `refus` : ce qui a empêché de l'écrire.
    private struct EnAttente {
        let texte: Texte
        let refus: Probleme?
        let essai: Task<Void, Never>
    }

    /// Suppression demandée par la personne ou par une date.
    private enum Suppression: Hashable {
        case reunion(UUID), transcription(UUID), compteRendu(UUID, version: Int)
        /// Mots bruts et extraits des passages supprimés.
        case paroles(UUID)
        case purge

        var reunion: UUID? {
            switch self {
            case .reunion(let id), .transcription(let id), .compteRendu(let id, _), .paroles(let id): id
            case .purge: nil
            }
        }
    }

    public init(_ rangement: any Rangement) {
        self.rangement = rangement
        recharger()
    }

    public subscript(id: UUID) -> Reunion? { reunions.first { $0.id == id } }

    // MARK: Lire

    public func recharger() {
        tenter(.lister) {
            let inventaire = try rangement.inventaire()
            // Une suppression refusée reste à l'écran. Le rangement, lui, ne liste plus cette réunion.
            reunions = (reunions.filter { resiste($0.id) } + inventaire.reunions.filter { !resiste($0.id) }).sorted { $0.debut > $1.debut }
            illisibles = illisibles.filter(resiste) + inventaire.illisibles.filter { !resiste($0) }
            presences = Dictionary(uniqueKeysWithValues: reunions.map { ($0.id, rangement.presence($0.id)) })
            // Une note que le disque a refusée reste celle de l'écran.
            notes = Dictionary(uniqueKeysWithValues: reunions.map { r in
                (r.id, enAttente[Place(reunion: r.id, fichier: .notes)] == nil ? (try? rangement.notes(r.id)) ?? "" : notes[r.id] ?? "")
            })
        }
        tenter(.lire) { reglages = try rangement.reglages() }
        for r in reunions { completer(r) }
    }

    /// Après le passage d'un moteur ou une suppression : les fichiers ont changé.
    public func relire(_ id: UUID) {
        guard self[id] != nil else { return }
        tenter(.lire) {
            let fiche = try rangement.reunion(id)
            presences[id] = rangement.presence(id)
            garder(fiche)
        }
    }

    /// À appeler hors du corps d'une vue, par exemple dans `.task(id:)` : ces lectures touchent le disque.
    /// Une correction que le disque n'a pas pu prendre passe avant le fichier : c'est elle que la personne a vue en dernier.
    public func transcription(_ id: UUID) -> Transcription? {
        toutEnregistrer()
        if case .transcription(let t) = enAttente[Place(reunion: id, fichier: .transcription)]?.texte { return t }
        return try? tenter(.lire) { try rangement.transcription(id) }.get()
    }

    /// `version` : `nil` pour celle que la personne a choisie, sinon la plus récente.
    public func compteRendu(_ id: UUID, version: Int? = nil) -> CompteRendu? {
        toutEnregistrer()
        guard let version = version ?? self[id].flatMap(versionAffichee) else { return nil }
        if case .compteRendu(let c) = enAttente[Place(reunion: id, fichier: .compteRendu(version: version))]?.texte { return c }
        return try? tenter(.lire) { try rangement.compteRendu(id, version: version) }.get()
    }

    private func versionAffichee(_ r: Reunion) -> Int? { r.versionAffichee ?? presences[r.id]?.versions.last }

    // MARK: Modifier

    public func ajouter(_ reunion: Reunion) {
        tenter(.ecrire) {
            try rangement.creer(reunion)
            reunions.insert(reunion, at: reunions.firstIndex { $0.debut <= reunion.debut } ?? reunions.endIndex)
            presences[reunion.id] = rangement.presence(reunion.id)
        }
    }

    public func modifier(_ id: UUID, _ changement: (inout Reunion) -> Void) {
        tenter(.ecrire) { try changer(id, changement) }
    }

    /// Quelqu'un refuse. À noter avant d'arrêter le son : si l'application disparaît entre les deux, le refus n'est pas oublié.
    public func refuser(_ id: UUID) {
        tenter(.ecrire) { garder(try rangement.noterLeRefus(id, le: .now)) }
    }

    /// À appeler à chaque frappe, jamais pour un texte inchangé : ce serait garder un texte que la personne a supprimé et que le disque a
    /// retenu. Le compte rendu existant devient « dépassé ».
    public func corriger(_ transcription: Transcription, pour id: UUID) {
        corriger(.transcription(transcription), Place(reunion: id, fichier: .transcription), malgre: .transcription(id))
    }

    public func corriger(_ compteRendu: CompteRendu, pour id: UUID) {
        let version = compteRendu.version
        corriger(
            .compteRendu(compteRendu), Place(reunion: id, fichier: .compteRendu(version: version)), malgre: .compteRendu(id, version: version))
    }

    /// La personne garde un texte que le disque avait refusé de supprimer. Sinon il partirait plus tard, avec sa correction.
    private func corriger(_ texte: Texte, _ place: Place, malgre suppression: Suppression) {
        guard existe(place) else { return }
        // Seule une suppression réussie lève ce problème, et celle-ci n'aura plus lieu.
        if refusees.removeValue(forKey: suppression) == .suppressionImpossible, !refusees.values.contains(.suppressionImpossible) {
            lever(.suppressionImpossible)
        }
        reporter(texte, place, de: calme)
    }

    public func noter(_ texte: String, pour id: UUID) {
        let place = Place(reunion: id, fichier: .notes)
        if existe(place) { notes[id] = texte }
        reporter(.notes(texte), place, de: calme)
    }

    public func regler(_ changement: (inout Reglages) -> Void) {
        tenter(.ecrire) {
            // Repartir du disque : un fichier qui n'a pas pu être lu ne doit pas être remplacé par des réglages vides.
            var nouveaux = try rangement.reglages()
            changement(&nouveaux)
            try rangement.enregistrer(nouveaux)
            reglages = nouveaux
        }
    }

    /// Dernière vérification du son du Mac réussie, avec cette version de l'application et de macOS.
    public var sonDuMacRecu: Bool { reglages.essaiVisio.map { $0.recu && $0.aJour } ?? false }

    public func noterLEssai(recu: Bool) {
        regler { $0.essaiVisio = .init(date: .now, recu: recu, versions: Reglages.EssaiVisio.versionsActuelles) }
    }

    // MARK: Supprimer

    /// La personne a relu : le son part dès que la file est examinée, sans attendre la date limite.
    /// Sur un disque plein, il part ici : c'est lui qui rend la place d'écrire la fiche.
    public func jeterLeSon(_ id: UUID) {
        tenter(.ecrire) {
            do {
                try changer(id) { $0.sonInutileLe = $0.sonInutileLe ?? .now }
            } catch ErreurReunions.disquePlein where (try? rangement.transcription(id)) != nil {
                avantSuppression(id)
                try rangement.supprimer(.son, de: id)
                try changer(id) { ($0.sonInutileLe, $0.sonSupprimeLe) = (.now, .now) }
            }
        }
        relire(id)
    }

    /// À appeler quand la personne a supprimé un passage : ses mots bruts et les extraits qui le font entendre partent avec lui.
    /// Compare avec la transcription telle que l'écran la montre, même si le disque ne l'a pas encore.
    public func oublierLesParoles(_ id: UUID) {
        supprimer(.paroles(id)) {
            guard self[id] != nil else { return }
            // Pas de texte : il est parti depuis avec ses mots, ou le dossier manque encore. Lire la fiche les distingue.
            guard let transcription = transcription(id) else { return _ = try rangement.reunion(id) }
            try rangement.oublierLesParoles(horsDe: transcription, de: id)
        }
        relire(id)
    }

    /// Retire la fin d'une prise. Faux si le disque refuse.
    public func couperLeSon(_ id: UUID, prise: Int, a secondes: Double) -> Bool {
        if case .success = tenter(.supprimer, { try rangement.couperLeSon(id, prise: prise, a: secondes) }) { true } else { false }
    }

    /// Le compte rendu et ses heures restent, mais n'ouvrent plus aucun passage.
    public func supprimerTranscription(_ id: UUID) {
        avantSuppression(id)
        oublier { $0 == Place(reunion: id, fichier: .transcription) }
        let derniere = presences[id]?.versions.last ?? 0
        // Sans ce renoncement, un texte qui résiste partirait à la rédaction.
        supprimer(.transcription(id)) {
            try changer(id, { $0.versionVoulue = min($0.versionVoulue, derniere) }, puis: { try rangement.supprimerTranscription(id) })
        }
        relire(id)
    }

    /// Une seule version. `versionVoulue` redescend d'abord : sinon elle serait réécrite aussitôt.
    public func supprimerCompteRendu(_ id: UUID, version: Int) {
        avantSuppression(id)
        oublier { $0 == Place(reunion: id, fichier: .compteRendu(version: version)) }
        let reste = (presences[id]?.versions ?? []).filter { $0 != version }.last ?? 0
        supprimer(.compteRendu(id, version: version)) {
            try changer(id, { ($0.versionVoulue, $0.versionAffichee) = (reste, nil) }) {
                try rangement.supprimerCompteRendu(id, version: version)
            }
        }
        relire(id)
    }

    /// Refusée, la réunion reste à l'écran au statut `aSupprimer` : plus aucun moteur ne la lit, et la personne peut recommencer.
    public func supprimer(_ id: UUID) {
        avantSuppression(id)
        oublier { $0.reunion == id }
        refusees = refusees.filter { $0.key.reunion != id }
        if supprimer(.reunion(id), { try rangement.supprimer(id) }) {
            reunions.removeAll { $0.id == id }
            illisibles.removeAll { $0 == id }
            (presences[id], notes[id]) = (nil, nil)
        } else {
            if let r = self[id] { garder(r) }
            relire(id)
        }
    }

    /// Au lancement, puis toutes les `Seuils.purge`. Recommence aussi les suppressions refusées.
    public func purger(_ conformite: Conformite?) {
        self.conformite = conformite
        toutEnregistrer()
        let limite = Date.now + Seuils.purge
        for r in reunions {
            if !rangement.purges(r, maintenant: limite, conformite).isEmpty { avantSuppression(r.id) }
        }
        supprimer(.purge) { try rangement.purger(maintenant: limite, conformite) }
        recharger()
        for s in refusees.keys where s != .purge { recommencer(s) }
    }

    /// Change la fiche, puis supprime : une coupure entre les deux ne laisse rien se réécrire.
    /// Sur un disque plein, la fiche attend la place que la suppression rend.
    private func changer(_ id: UUID, _ changement: (inout Reunion) -> Void, puis supprimer: () throws -> Void) throws {
        // Toute la réunion a pu partir avant un nouvel essai.
        guard self[id] != nil else { return }
        do {
            try changer(id, changement)
        } catch ErreurReunions.disquePlein {
            try supprimer()
            return try changer(id, changement)
        }
        try supprimer()
    }

    // MARK: Écrire

    /// Avant de lancer un moteur, à la fermeture d'une fenêtre, avant de quitter.
    public func toutEnregistrer() {
        for place in enAttente.keys { ecrire(place) }
    }

    /// Une lecture à l'écran peut montrer une correction qui attend encore de la place sur le disque.
    public func transcriptionEnAttente(_ id: UUID) -> Bool {
        enAttente[Place(reunion: id, fichier: .transcription)] != nil
    }

    /// Derrière le bouton « Réessayer » de tout bandeau : reprend ce que le disque a refusé, puis relit tout.
    public func reessayer() {
        toutEnregistrer()
        for s in refusees.keys { recommencer(s) }
        // Une fiche refusée n'attend nulle part : seule une vraie écriture prouve que le disque répond à nouveau.
        regler { _ in }
        recharger()
    }

    /// Le disque a refusé de supprimer cette réunion.
    private func resiste(_ id: UUID) -> Bool { refusees[.reunion(id)] != nil }

    private func recommencer(_ s: Suppression) {
        switch s {
        case .reunion(let id): supprimer(id)
        case .transcription(let id): supprimerTranscription(id)
        case .compteRendu(let id, let version): supprimerCompteRendu(id, version: version)
        case .paroles(let id): oublierLesParoles(id)
        case .purge: purger(conformite)
        }
    }

    /// Faux une fois la réunion ou le texte parti. Une fiche encore ouverte, ou un disque longtemps plein, peut envoyer une
    /// correction après : l'écrire ferait revenir ce qui vient d'être supprimé.
    private func existe(_ place: Place) -> Bool {
        guard let r = self[place.reunion], r.statut != .aSupprimer, let presence = presences[r.id] else { return false }
        return switch place.fichier {
        case .transcription: presence.transcription
        case .compteRendu(let version): presence.versions.contains(version)
        default: true
        }
    }

    private func reporter(_ texte: Texte, _ place: Place, de secondes: Double, refus: Probleme? = nil) {
        guard existe(place) else { return }
        enAttente[place]?.essai.cancel()
        let essai = Task { [weak self] in
            try? await Task.sleep(for: .seconds(secondes))
            if !Task.isCancelled { self?.ecrire(place) }
        }
        enAttente[place] = EnAttente(texte: texte, refus: refus, essai: essai)
    }

    private func oublier(_ places: (Place) -> Bool) {
        for place in enAttente.keys where places(place) { enAttente.removeValue(forKey: place)?.essai.cancel() }
    }

    private func ecrire(_ place: Place) {
        guard let e = enAttente.removeValue(forKey: place) else { return }
        e.essai.cancel()
        guard existe(place) else { return }
        let id = place.reunion
        let resultat = tenter(.ecrire) {
            switch e.texte {
            case .transcription(let t):
                try rangement.enregistrer(t, pour: id)
                try changer(id) { $0.revision += 1 }
            case .compteRendu(let c):
                try rangement.enregistrer(c, pour: id)
                if let r = self[id] { completer(r) }
            case .notes(let texte): try rangement.enregistrer(notes: texte, pour: id)
            }
        }
        if case .failure(let refus) = resultat { reporter(e.texte, place, de: nouvelEssai, refus: refus.probleme) }
    }

    private func changer(_ id: UUID, _ changement: (inout Reunion) -> Void) throws {
        garder(try rangement.modifier(id, changement))
    }

    private func garder(_ fiche: Reunion) {
        guard let rang = reunions.firstIndex(where: { $0.id == fiche.id }) else { return }
        var fiche = fiche
        // Le disque n'a pas toujours pu noter la suppression demandée.
        if resiste(fiche.id) { fiche.statut = .aSupprimer }
        if reunions[rang] != fiche { reunions[rang] = fiche }
        completer(fiche)
    }

    /// Recopie dans la fiche ce que d'autres fichiers savent : le contrôle, qui disparaît avec les extraits de voix, et la date de
    /// relecture de la version affichée.
    private func completer(_ r: Reunion) {
        guard r.statut != .aSupprimer else { return }
        let controle = r.controle ?? (presences[r.id]?.transcription == true ? try? rangement.controle(r.id) : nil)
        let reluLe = reluLe(r)
        if controle != r.controle || reluLe != r.reluLe { modifier(r.id) { ($0.controle, $0.reluLe) = (controle, reluLe) } }
    }

    /// Un compte rendu illisible ne change rien : la fiche le dira à l'ouverture.
    private func reluLe(_ r: Reunion) -> Date? {
        guard let version = versionAffichee(r) else { return nil }
        do {
            guard let c = try rangement.compteRendu(r.id, version: version), !c.aRevoir(pour: r.revision) else { return nil }
            return c.reluLe
        } catch { return r.reluLe }
    }

    // MARK: Problèmes

    /// Posé par l'atelier, qui seul connaît les modèles. Un problème du disque, lui, part de lui-même.
    public func signaler(_ probleme: Probleme) { problemes.insert(probleme) }
    public func lever(_ probleme: Probleme) { problemes.remove(probleme) }

    private enum Geste {
        case lire, lister, ecrire, supprimer

        /// Ce qu'une réussite prouve réglé. Lire ne dit pas que le disque écrit à nouveau, écrire ne dit pas qu'un fichier se supprime.
        var preuve: Set<Probleme> {
            switch self {
            case .lire: []
            case .lister: [.dossierIntrouvable]
            case .ecrire: [.dossierIntrouvable, .disquePlein, .ecritureImpossible]
            case .supprimer: [.dossierIntrouvable, .suppressionImpossible]
            }
        }
    }

    private struct Refus: Error {
        /// `nil` : une seule réunion est abîmée. Elle a sa propre action, sans bandeau.
        let probleme: Probleme?
    }

    /// Seule règle des problèmes. Un refus pose le sien. Une réussite lève ceux qu'elle prouve réglés, sauf s'ils retiennent encore
    /// un texte ou une suppression.
    @discardableResult
    private func tenter<T>(_ geste: Geste, _ action: () throws -> T) -> Result<T, Refus> {
        do {
            let resultat = try action()
            let regles = geste.preuve.subtracting(enAttente.values.compactMap(\.refus)).subtracting(refusees.values)
            // Sans ce test, chaque écriture redessinerait les écrans.
            if !problemes.isDisjoint(with: regles) { problemes.subtract(regles) }
            return .success(resultat)
        } catch {
            let probleme = probleme(error, geste)
            if let probleme { signaler(probleme) }
            return .failure(Refus(probleme: probleme))
        }
    }

    private func probleme(_ erreur: any Error, _ geste: Geste) -> Probleme? {
        switch erreur as? ErreurReunions {
        case .dossierIntrouvable: return .dossierIntrouvable
        case .disquePlein: return .disquePlein
        case .reunionIllisible(let id):
            // Une réunion supprimée entre-temps n'est pas une réunion abîmée.
            if self[id] != nil, !illisibles.contains(id) { illisibles.append(id) }
            return geste == .supprimer ? .suppressionImpossible : nil
        default: return geste == .supprimer ? .suppressionImpossible : .ecritureImpossible
        }
    }

    @discardableResult
    private func supprimer(_ s: Suppression, _ action: () throws -> Void) -> Bool {
        refusees[s] = nil
        guard case .failure(let refus) = tenter(.supprimer, action) else { return true }
        refusees[s] = refus.probleme
        return false
    }
}

// MARK: Passage d'un écran à l'autre

public enum Onglet: Sendable, CaseIterable {
    case resume, taches, transcription, notes
}

@MainActor @Observable
public final class Aiguillage {
    /// Fenêtres et alertes d'une réunion, montrées par le module de la fiche quel que soit l'écran qui les demande.
    public enum Demande: Sendable, Equatable {
        case nommerLesVoix(UUID), exporter(UUID), supprimer(UUID)
    }

    public var reunion: UUID?
    public var onglet = Onglet.resume
    /// Résumé détaillé, sujet par sujet, au lieu du résumé court.
    public var detaille = false
    /// Passage de la transcription à surligner.
    public var instant: Double?
    public var demande: Demande?
    public var recherche = ""
    /// Augmente à chaque appel de `montrer`, même pour la réunion déjà choisie : la fenêtre quitte alors les résultats de recherche.
    public private(set) var appels = 0

    /// Posée par l'application : amène la fenêtre principale à l'écran.
    @ObservationIgnored public var ouvrirFenetre: @MainActor () -> Void = {}
    /// Posée par l'application : ouvre la fenêtre « Premier lancement ».
    @ObservationIgnored public var ouvrirMiseEnPlace: @MainActor () -> Void = {}

    public init() {}

    public func montrer(_ id: UUID, _ onglet: Onglet = .resume, instant: Double? = nil, detaille: Bool = false) {
        reunion = id
        (self.instant, self.detaille) = (instant, detaille)
        montrer(onglet)
    }

    /// Un onglet de la réunion déjà choisie.
    public func montrer(_ onglet: Onglet) {
        self.onglet = onglet
        appels += 1
        ouvrirFenetre()
    }
}

public enum Autorisation: Sendable {
    case micro, sonVisio
}

/// Gestes réservés à l'application, réunis pour être contrôlés à la construction.
@MainActor
public protocol GestesSysteme: AnyObject {
    /// Seule adresse que l'application a le droit d'ouvrir, écrite en dur.
    func ouvrirReglagesDuMac(_ autorisation: Autorisation)
    var ouvreALaSession: Bool { get }
    func ouvrirALaSession(_ actif: Bool) throws
}

/// Tout ce dont un écran a besoin. Créé une fois par l'application, ou par `Doublures` pour travailler seul.
@MainActor
public final class Contexte {
    public let catalogue: Catalogue
    public let aiguillage: Aiguillage
    public let seance: any Seance
    public let atelier: any Atelier
    public let enregistreur: any Enregistreur
    public let autorisations: any Autorisations
    public let recherche: any Recherche
    public let assembleur: any Assembleur
    public let exportateur: any Exportateur
    public let gestes: any GestesSysteme
    public let usage: ProfilLivraison
    public var conformite: Conformite? { usage.conformite }

    public init(
        catalogue: Catalogue, aiguillage: Aiguillage, seance: any Seance, atelier: any Atelier,
        enregistreur: any Enregistreur, autorisations: any Autorisations, recherche: any Recherche,
        assembleur: any Assembleur, exportateur: any Exportateur, gestes: any GestesSysteme, usage: ProfilLivraison
    ) {
        self.catalogue = catalogue
        self.aiguillage = aiguillage
        self.seance = seance
        self.atelier = atelier
        self.enregistreur = enregistreur
        self.autorisations = autorisations
        self.recherche = recherche
        self.assembleur = assembleur
        self.exportateur = exportateur
        self.gestes = gestes
        self.usage = usage
    }

    public var rangement: any Rangement { catalogue.rangement }
}
