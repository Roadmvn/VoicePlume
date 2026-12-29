import Foundation
import Noyau

/// Tient une piste ouverte. Une seule règle de réparation : chaque seconde, si l'appareil a changé ou ne livre plus rien,
/// il est rouvert. Elle couvre casque, Bluetooth, fréquence et réveil.
/// Chaque voie a sa file : CoreAudio peut ne jamais répondre, et ni l'autre piste ni l'écriture ne doivent l'attendre.
actor Voie {
    private let file: FileDeTravail
    nonisolated var unownedExecutor: UnownedSerialExecutor { file.asUnownedSerialExecutor() }

    private let piste: Piste
    private let materiel: any Materiel
    private let partage: Partage
    private let anneau: Anneau
    /// Application de visio connue au départ. Sert à nommer les autres sons.
    private let visio: String?

    private var ouverte: (appareil: any Ouverture, signature: Signature, depuis: Double)?
    private var vue: Signature?
    /// Application qui tenait le micro au premier passage : le micro automatique suit celle-là, et aucune autre.
    private lazy var suivie = Visio.enCours(materiel.usages())?.application
    /// Le micro de cette application, et le dernier instant où elle le tenait.
    private var microSuivi: (uid: String, tenu: Double)?
    private var microAnnonce: Micro?
    private var sonsAnnonces: Set<String> = []
    private var recues: UInt64 = 0
    private var immobile = 0, attente = 0, echecs = 0, reconstructions = 0

    init(_ piste: Piste, _ materiel: any Materiel, _ partage: Partage, _ anneau: Anneau, visio: String?) {
        self.piste = piste
        self.materiel = materiel
        self.partage = partage
        self.anneau = anneau
        self.visio = visio
        file = FileDeTravail(piste.rawValue)
    }

    /// À appeler chaque seconde.
    func surveiller() {
        guard !partage.arrete else { return fermer() }
        if piste == .autres {
            guard partage.etat.withLock({ $0.sonDuMacVoulu }) else { return }
            ecouterLesApplications()
        }
        let voulue = appareilVoulu()
        // Deux lectures identiques de suite : un casque passe par des états intermédiaires.
        let stable = voulue == vue
        vue = voulue
        guard let voulue else { return perdre() }
        if let ouverte {
            guard ouverte.signature != voulue && stable || neLivrePlus() || estMort(depuis: ouverte.depuis) else { return }
        } else if attente > 0 {
            attente -= 1
            return
        }
        ouvrir(voulue)
    }

    /// La personne vient de choisir un micro ou de demander le son du Mac : sans attendre une seconde lecture.
    func changer() {
        vue = appareilVoulu()
        attente = 0
        surveiller()
    }

    /// La personne n'entend plus rien arriver : tout reconstruire, même si rien n'a changé.
    func relancer() {
        fermer()
        attente = 0
        surveiller()
    }

    func fermer() {
        guard let appareil = ouverte?.appareil, appareil.couper() else { return }
        ouverte = nil
        partage.etat.withLock { $0.ouvertures[piste] = nil }
        appareil.rendre()
    }

    // MARK: Choix de l'appareil

    private func appareilVoulu() -> Signature? {
        guard piste == .moi else { return materiel.parDefaut(entree: false) }
        // Lu même quand la personne a choisi un micro : ce qui compte est l'instant du départ, si elle revient à « Automatique ».
        let suivi = microDeLaVisio()
        let choisi = partage.etat.withLock { $0.microChoisi }
        return choisi.flatMap { materiel.micro(uid: $0.id) } ?? suivi ?? microDuMac()
    }

    /// Une visio en sourdine ou qui change de casque lâche le micro un moment : le sien est gardé jusqu'à `visioFinie`.
    private func microDeLaVisio() -> Signature? {
        guard let suivie else { return nil }
        let maintenant = materiel.horloge().son
        let usages = materiel.usages().filter { $0.micro && Visio.estLaMeme($0.application, suivie) }
        if let micro = usages.lazy.compactMap(materiel.micro(de:)).first {
            microSuivi = (micro.uid, maintenant)
            return micro
        }
        guard let microSuivi, maintenant - microSuivi.tenu < Seuils.visioFinie else { return nil }
        return materiel.micro(uid: microSuivi.uid)
    }

    /// Un casque Bluetooth n'entend que celui qui le porte. Resté connecté, il rendrait la réunion inaudible sans que personne
    /// le voie.
    private func microDuMac() -> Signature? {
        // Le micro par défaut peut manquer ou être illisible alors qu'un autre est branché.
        let parDefaut = materiel.parDefaut(entree: true) ?? materiel.micros().first
        guard parDefaut?.liaison == .bluetooth else { return parDefaut }
        return materiel.micros().first { $0.liaison == .integre } ?? parDefaut
    }

    private func perdre() {
        fermer()
        let nouveau = partage.etat.withLock { e in
            e.refus[piste] = piste == .moi ? .aucunMicro : .aucuneSortie
            guard piste == .moi else { return false }
            e.microEssaye = true
            defer { e.microAttendu = false }
            return e.microAttendu
        }
        microAnnonce = nil
        if nouveau { partage.evenements.yield(.microAbsent) }
    }

    // MARK: Pannes

    private func neLivrePlus() -> Bool {
        let maintenant = anneau.recues
        immobile = maintenant == recues ? immobile + 1 : 0
        recues = maintenant
        return immobile >= 3
    }

    /// Le son du Mac peut mourir en cours de route : des zéros exacts pendant un appel. La première réparation vient avant l'alerte.
    /// Seule une reconstruction complète le répare. Trois au plus : un accès refusé donne les mêmes zéros.
    private func estMort(depuis ouverture: Double) -> Bool {
        guard piste == .autres else { return false }
        let muets = partage.etat.withLock { $0.autresMuets }
        if muets < 1 { reconstructions = 0 }
        let delai = reconstructions == 0 ? Seuils.visioReparee : Seuils.visioMuette
        guard min(muets, materiel.horloge().son - ouverture) > delai, reconstructions < 3 else { return false }
        reconstructions += 1
        return true
    }

    private func ouvrir(_ s: Signature) {
        fermer()
        // Un rappel de l'ancien appareil est encore dedans : deux appareils ne peuvent pas déposer à la fois.
        guard ouverte == nil else { return }
        do {
            let appareil = try materiel.ouvrir(piste, s, vers: anneau)
            partage.etat.withLock { ($0.ouvertures[piste], $0.refus[piste]) = (appareil, nil) }
            ouverte = (appareil, s, materiel.horloge().son)
            (echecs, immobile, recues) = (0, 0, anneau.recues)
        } catch {
            echecs += 1
            attente = min(2 * echecs, 10)
            partage.etat.withLock { $0.refus[piste] = error as? ErreurReunions }
        }
        guard piste == .moi else { return annoncerLeSonDuMac() }
        partage.etat.withLock { ($0.microEssaye, $0.microAttendu) = (true, true) }
        if ouverte != nil, microAnnonce != s.micro {
            microAnnonce = s.micro
            partage.evenements.yield(.micro(s.micro))
        }
    }

    // MARK: Son du Mac

    private func annoncerLeSonDuMac() {
        let nouveau = ouverte != nil && partage.etat.withLock { e in
            defer { e.sonDuMacAnnonce = true }
            return !e.sonDuMacAnnonce
        }
        if nouveau { partage.evenements.yield(.ecoute(.toutLeMac)) }
    }

    private func ecouterLesApplications() {
        let usages = materiel.usages()
        // Un lecteur en pause ou un navigateur garde la sortie ouverte sans rien jouer : elle ne prouve rien à elle seule.
        partage.etat.withLock { $0.autresAttendus = usages.contains { $0.micro && $0.sortie } }
        for nom in Visio.autresSons(usages, visio: visio) where sonsAnnonces.insert(nom).inserted {
            partage.evenements.yield(.autreSon(application: nom))
        }
    }
}
