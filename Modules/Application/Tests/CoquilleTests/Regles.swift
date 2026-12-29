import Doublures
import Foundation

@testable import Coquille
@testable import EcransReunions
@testable import EcransSeance
@testable import Noyau

/// Ce qui doit être vrai après chaque geste.
extension Marche {
    /// En jours. Annoncées aux participants, et écrites ici une seconde fois : l'essai ne croit pas le calcul qu'il contrôle.
    private static let (refus, son, transcription, reunion) = (1.0, 7.0, 90.0, 365.0)

    func controler() async {
        controlerLesMoteurs()
        completerLesVoix()
        await controlerLEnregistrement()
        controlerLaDistance()
        controlerLaCoupe()
        controlerLesReunions()
        await controlerLesTextes()
        for r in catalogue.reunions { controlerLeSon(r) }
        guard sain else { return }
        for r in catalogue.reunions where r.statut != .enregistrement { controlerLesFichiers(r) }
        // L'écran et le disque disent la même chose.
        func ecart() -> Reunion? {
            catalogue.reunions.first { r in
                ![seance.enCours, enDemarrage].contains(r.id) && c.atelier.etats[r.id] == nil
                    && (lue(r.id) != r || sur(r.id).presence != catalogue.presences[r.id])
            }
        }
        let pareils = await attendre(1.5) { ecart() == nil }
        exiger("écran et disque", pareils, ecart().map { r in
            "\(r), \(String(describing: catalogue.presences[r.id])) ; \(String(describing: lue(r.id))), \(sur(r.id).presence)"
        } ?? "")
    }

    // MARK: Lire le disque

    func sur(_ id: UUID) -> DossierReunion { DossierReunion(racine: dossier, id: id) }
    func lue(_ id: UUID) -> Reunion? { try? sur(id).lire(Reunion.self, .reunion) }
    private func contenu(_ url: URL) -> [String] { (try? FileManager.default.subpathsOfDirectory(atPath: url.path)) ?? [] }
    var reunionsSurLeDisque: [UUID] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dossier.path)) ?? []).compactMap(UUID.init)
    }

    func surLeDisque(_ e: Ecrit) -> String? {
        let d = sur(e.reunion)
        return switch e.place {
        case .titre: lue(e.reunion)?.titre
        case .notes: try? String(contentsOf: d.url(.notes), encoding: .utf8)
        case .decision(let version): (try? d.lire(CompteRendu.self, .compteRendu(version: version)))?.decisions.first?.texte
        case .replique(let piste, let debut): Self.phrase(try? d.lire(Transcription.self, .transcription), piste, debut)
        }
    }

    func aLEcran(_ e: Ecrit) -> String? {
        switch e.place {
        case .titre: catalogue[e.reunion]?.titre
        case .notes: catalogue.notes[e.reunion]
        case .decision(let version): catalogue.compteRendu(e.reunion, version: version)?.decisions.first?.texte
        case .replique(let piste, let debut): Self.phrase(catalogue.transcription(e.reunion), piste, debut)
        }
    }

    private static func phrase(_ t: Transcription?, _ piste: Piste, _ debut: Double) -> String? {
        t?.repliques.first { $0.piste == piste && $0.debut == debut }?.texte
    }

    /// Le faux moteur n'écrit que deux phrases de mots, et aucun extrait. Il en faut pour chaque passage que la personne supprime.
    private func completerLesVoix() {
        guard sain else { return }
        for r in catalogue.reunions where r.nomsReglesLe == nil && paroles[r.id] == nil {
            // Pas sous les yeux d'un moteur : la fiche relue trop tôt ferait croire son travail fini.
            if case .enCours = c.atelier.etats[r.id]?.activite { continue }
            let d = sur(r.id)
            guard let p = catalogue.presences[r.id], p.transcription, p.mots, let t = try? d.lire(Transcription.self, .transcription),
                var voix = try? d.lire(Separation.self, .separation)
            else { continue }
            paroles[r.id] = [:]
            func piste(_ piste: Piste) -> PisteTranscrite {
                let phrases = t.repliques.filter { $0.piste == piste }
                return PisteTranscrite(mots: phrases.flatMap { phrase in
                    let mots = phrase.texte.split(separator: " "), pas = (phrase.fin - phrase.debut) / Double(mots.count)
                    return mots.enumerated().map { Mot(String($1), phrase.debut + Double($0) * pas, phrase.debut + Double($0 + 1) * pas) }
                }, paroles: phrases.map { Intervalle($0.debut, $0.fin) })
            }
            try? d.ecrire(MotsTranscrits(moi: piste(.moi), autres: piste(.autres)), .mots)
            if voix.micro == nil {
                voix = Self.voixDesDeuxPistes
                try? d.ecrire(voix, .separation)
            }
            for (piste, extrait) in Self.extraits(voix) { try? Disque.ecrire(SonWav.enTete(echantillons: 0), d.url(.extrait(piste, extrait))) }
            // Comme après le passage d'un moteur.
            catalogue.relire(r.id)
        }
    }

    /// `Exemples.separation`, avec un micro où le modèle entend une seule voix, puis deux. Le premier extrait du micro déborde sur une
    /// phrase dite à distance, à 8,1 s.
    private static let voixDesDeuxPistes = Separation(
        variantes: Exemples.separation.variantes,
        micro: [
            Variante(tours: [Tour(voix: 1, 0.4, 388)], extraits: [:]),
            Variante(
                tours: [Tour(voix: 1, 0.4, 9), Tour(voix: 2, 15.1, 27.3), Tour(voix: 1, 211, 217), Tour(voix: 2, 378, 388)],
                extraits: [1: Intervalle(0.4, 8.4), 2: Intervalle(15.1, 23.1)]),
        ],
        repetitions: [Intervalle(38.1, 48.8)])

    private static func extraits(_ voix: Separation?) -> [(Piste, Intervalle)] {
        Piste.allCases.flatMap { piste in Set((voix?.variantes(piste) ?? []).flatMap(\.extraits.values)).map { (piste, $0) } }
    }

    // MARK: Enregistrement et visio

    func controlerLesMoteurs() {
        let vivants = banc.moteursVivants
        exiger("un seul moteur", vivants <= 1, "\(vivants) moteurs en même temps")
        exiger("aucun moteur pendant un enregistrement", vivants == 0 || seance.enCours == nil && enDemarrage == nil, "\(seance.etat)")
    }

    private func controlerLEnregistrement() async {
        let actif = banc.enregistreur.actif
        if let id = seance.enCours {
            let r = catalogue[id], prise = r?.prises.last?.numero ?? 0
            let ecrits = cachette != nil || Piste.allCases.allSatisfy { sur(id).existe(.son($0, prise: prise)) }
            exiger(
                "« Enregistrement en cours »", actif && r?.statut == .enregistrement && ecrits,
                "\(court(id)) : enregistreur ouvert \(actif), statut \(String(describing: r?.statut)), fichiers présents \(ecrits)")
            if !plein, cachette == nil, (try? banc.enregistreur.ecrire(1)) == nil { await arreterDeForce() }
            // Chaque geste dure une seconde.
            await battre()
        } else {
            exiger("rien ne s'enregistre en cachette", !actif || enDemarrage != nil, "l'écran dit \(seance.etat)")
        }
        // Même sur un disque plein : l'enregistreur rend à l'arrêt la place d'écrire la fiche.
        guard cachette == nil else { return }
        func restees() -> [Reunion] {
            catalogue.reunions.filter { $0.statut == .enregistrement && ![seance.enCours, enDemarrage].contains($0.id) }
        }
        // Refusée par un disque plein, elle se retente chaque seconde.
        for _ in 0..<3 where !restees().isEmpty { await battre() }
        exiger(
            "fiche restée en enregistrement", restees().isEmpty,
            "\(restees().map { court($0.id) }) 3 s après l'arrêt, disque plein \(plein), carte \(String(describing: seance.suite))")
    }

    /// À chaque seconde et après chaque geste. Tant que quelqu'un parle, rien n'arrête la réunion sauf ce que dit `arretPermis`, et rien
    /// n'est demandé autour d'une table.
    func observer() {
        guard let id = seance.enCours else {
            if let suivie {
                let dite = question.map { "\($0.etat) depuis \(horloge - $0.depuis) s" } ?? "aucune question"
                exiger("réunion interrompue sans raison", arretPermis, "\(court(suivie)) : \(dite), \(silence) s sans parole")
                if sansAccord?.autre != true { entiere = (suivie, ecrites) }
            }
            return (suivie, distance, question) = (nil, nil, nil)
        }
        guard question?.etat != seance.etat else { return }
        question = (seance.etat, horloge)
        let permise = distance != nil || silence >= 300 || seance.etat == .enregistre(id)
        exiger("question sans objet", permise, "\(court(id)), autour d'une table : \(seance.etat)")
    }

    /// À chaque seconde : la question du silence vient après cinq minutes et part dès qu'on reparle, et l'arrêt vient à l'heure.
    func controlerLesDelais() {
        guard let id = seance.enCours else { return }
        let deplacee: EtatSeance = silence < 300 ? .arretPropose(id, .silence) : .enregistre(id)
        exiger("question du silence", seance.etat != deplacee, "\(seance.etat), \(silence) s sans parole")
        exiger("arrêt manqué", !arretPermis, "\(seance.etat), \(silence) s sans parole, et le son s'écrit")
    }

    /// Les seuls arrêts sans un clic, écrits ici une seconde fois : le silence, huit heures, et une question dont le délai est passé.
    private var arretPermis: Bool {
        if silence >= 1800 || banc.enregistreur.niveaux.duree >= 28_800 { return true }
        guard let question, case .arretPropose(_, let cause) = question.etat else { return false }
        let attente = horloge - question.depuis
        return switch cause {
        // Toujours dix minutes après le clic, même si une autre réunion a caché la question un moment.
        case .clic: arretDemande.map { horloge - $0 >= 600 } == true
        case .autreVisio: attente >= 60
        case .visioTerminee: distance?.fin.map { horloge - $0 >= 600 } == true && silence >= 300
        case .visioReprise, .silence: false
        }
    }

    /// Ce que l'écran dit des participants à distance, et le son du Mac, qui attend l'accord de la personne.
    private func controlerLaDistance() {
        if case .proposee = seance.etat {
            exiger("proposition sans accord", catalogue.reglages.proposerADistance == true, "la case est décochée, et l'écran propose")
        }
        if banc.enregistreur.actif {
            let ouvert = banc.enregistreur.sonDuMacOuvert
            exiger("son du Mac", ouvert == sonDuMacDemande, "ouvert : \(ouvert), autorisé par la personne : \(sonDuMacDemande)")
        }
        if let id = seance.enCours, let appel, !prevenues.contains(appel.numero) {
            // Son du Mac fermé, l'alerte dit que seul le micro est enregistré.
            let question = [.autreVisio, .visioReprise].contains { seance.etat == .arretPropose(id, $0) }
            exiger("participants à prévenir", question || seance.alerte != nil, "\(appel.application) tient le micro, et l'écran n'en dit rien")
        }
        for r in catalogue.reunions where sain && connues.contains(r.id) && visios[r.id] != false {
            exiger("visio notée", r.visio == (visios[r.id] == true), "\(court(r.id)) : la fiche dit \(String(describing: r.visio))")
        }
    }

    /// Une fois la fiche rangée. À une simple reprise restée sans réponse, tout est gardé : c'est sans doute la même réunion.
    private func controlerLaCoupe() {
        if let (id, duree) = entiere, let r = catalogue[id], r.statut != .enregistrement {
            entiere = nil
            let gardee = r.prises.last?.duree ?? 0
            // Supprimée avant que le disque ait rendu sa durée.
            exiger("son coupé sans raison", gardee >= duree || r.statut == .aSupprimer, "\(court(id)) garde \(gardee) s sur \(duree)")
        }
        guard let (id, duree, autre) = sansAccord, let r = catalogue[id], r.statut != .enregistrement else { return }
        sansAccord = nil
        let gardee = r.prises.last?.duree ?? 0
        guard autre || journal.last?.hasSuffix("c'est une autre réunion, arrêter") == true else { return }
        exiger("visio sans accord gardée", gardee <= duree, "\(court(id)) garde \(gardee) s, et la visio a commencé à \(duree) s")
    }

    // MARK: Réunions et dates

    private func controlerLesReunions() {
        for r in catalogue.reunions {
            if r.statut == .aSupprimer { reunionsEchues.insert(r.id) }
            exiger("réunion revenue", !supprimees.contains(r.id), "\(court(r.id)) avait été supprimée")
            exiger("ligne de la liste", (c.etatDeLigne(r) == .enregistrement) == (r.id == seance.enCours), "\(court(r.id)) : \(seance.etat)")
            guard refusees.contains(r.id), let p = catalogue.presences[r.id] else { continue }
            let refusee = [.refusee, .aSupprimer].contains(r.statut) || cachette != nil && r.statut == .enregistrement
            exiger("un refus reste un refus", refusee && !p.transcription && p.versions.isEmpty, "\(court(r.id)) est \(r.statut), \(p)")
        }
        for id in c.atelier.etats.keys {
            let statut = catalogue[id]?.statut
            exiger("préparation sans accord", statut == .acceptee, "\(court(id)) : \(String(describing: statut))")
        }
        guard cachette == nil else {
            return exiger("dossier recréé", !FileManager.default.fileExists(atPath: dossier.path), "\(contenu(dossier).prefix(6))")
        }
        guard !catalogue.problemes.contains(.dossierIntrouvable) else { return }
        for id in connues.subtracting(supprimees) where catalogue[id] == nil {
            exiger("réunion disparue", reunionsEchues.contains(id), "\(court(id)) n'est plus là, sans geste ni date")
            constaterLaSuppression(id)
        }
        for id in reunionsSurLeDisque where catalogue[id] == nil {
            exiger("dossier sans réunion", !sain && catalogue.illisibles.contains(id), "\(court(id)) : \(contenu(sur(id).url).prefix(6))")
        }
    }

    private func age(_ r: Reunion) -> Double { Date.now.timeIntervalSince(r.debut) / 86_400 }
    private func refusEchu(_ r: Reunion) -> Bool {
        (r.statut == .refusee || r.refuseLe != nil && r.statut == .enregistrement)
            && Date.now.timeIntervalSince(r.refuseLe ?? r.fin) >= Self.refus * 86_400
    }

    /// Avant de rouvrir : ce que les jours passés permettent de supprimer. La purge a une heure d'avance.
    func noterLesEcheances(_ r: Reunion) {
        if age(r) + 1 / 24 >= Self.reunion || refusEchu(r) { reunionsEchues.insert(r.id) }
        if age(r) + 1 / 24 >= Self.transcription { textesEchus.insert(r.id) }
    }

    // MARK: Textes

    private func controlerLesTextes() async {
        for id in textesEchus where catalogue.presences[id]?.transcription != true { oublierLaTranscription(id) }
        if sain {
            // Sur le disque peu après la frappe. À regarder avant l'écran : lire un texte force l'écriture des autres.
            func manque() -> Ecrit? { ecrits.first { surLeDisque($0.key) != $0.value }?.key }
            let ecrit = await attendre(1.5) { manque() == nil }
            exiger("texte écrit", ecrit, "\(manque().map { "\($0) : « \(ecrits[$0]!) »" } ?? "") n'est pas sur le disque")
        }
        // Dossier absent : seule la fiche ouverte garde ce qu'elle montrait.
        for (e, texte) in ecrits where cachette == nil || [.titre, .notes].contains(e.place) {
            exiger("texte gardé", aLEcran(e) == texte, "\(e) : « \(texte) » est devenu « \(aLEcran(e) ?? "rien") »")
        }
        for (id, attendus) in noms {
            exiger("noms gardés", catalogue[id]?.noms == attendus, "\(court(id)) : \(attendus) devient \(catalogue[id]?.noms ?? [:])")
        }
    }

    // MARK: Son et fichiers

    private func controlerLeSon(_ r: Reunion) {
        guard let p = catalogue.presences[r.id] else { return }
        let permis = !avecSon.contains(r.id) || sonRendu.contains(r.id) || age(r) + 1 / 24 >= Self.son
        exiger("son parti sans raison", p.son || permis, "\(court(r.id)), \(r.statut)")
        if p.son { avecSon.insert(r.id) } else { avecSon.remove(r.id) }
        guard sain, r.statut == .acceptee else { return }
        // Ce que l'écran dit du son est vrai sur le disque.
        let d = sur(r.id), son = contenu(d.url(.son)), extraits = contenu(d.url(.voix).appending(path: "extraits"))
        let phrase = r.sonPerdu(p) ?? r.sonEnMots(p, redige: true)
        let vraie =
            switch phrase {
            case nil: son.isEmpty || c.sonNonSupprime(r.id)
            case let dite? where dite.hasPrefix("Le son est gardé"): !son.isEmpty
            case let dite?: son.isEmpty && extraits.isEmpty != dite.contains("extrait")
            }
        exiger("promesse sur le son", vraie, "\(court(r.id)) : « \(phrase ?? "rien") », sur le disque \(son) et \(extraits)")
        let duree = r.prises.reduce(0) { $0 + d.duree(prise: $1.numero) }
        exiger("durée du son", !p.son || abs(duree - r.duree) < 0.1, "\(court(r.id)) annonce \(r.duree) s et contient \(duree) s")
    }

    /// Une réunion qui ne s'enregistre pas, sur un disque qui répond.
    private func controlerLesFichiers(_ r: Reunion) {
        let d = sur(r.id), fichiers = contenu(d.url)
        func aucun(_ regle: String, _ quoi: String, si condition: Bool = true, _ oublie: (String) -> Bool) {
            exiger(regle, !condition || !fichiers.contains(where: oublie), "\(court(r.id)), \(quoi) : \(fichiers.filter(oublie).prefix(4))")
        }
        exiger("dates promises", age(r) < Self.reunion && !refusEchu(r), "\(court(r.id)), \(r.statut), est encore là")
        aucun("dates promises", "après 90 jours", si: age(r) >= Self.transcription) { $0 == "transcription.json" }
        aucun("dates promises", "après 7 jours", si: age(r) >= Self.son) { $0.hasPrefix("son/") || $0.hasPrefix("voix/") }
        aucun("fichier oublié", "place réservée") { $0.hasSuffix(".place") }
        aucun("fichier oublié", "écriture coupée") { $0.hasSuffix(".partiel") && self.anciennete(d.url.appending(path: $0)) >= 3600 }
        aucun("fichier oublié", "rédaction finie", si: c.atelier.etats[r.id] == nil) { $0.hasPrefix("morceaux") }
        aucun("fichier oublié", "noms validés", si: r.nomsReglesLe != nil) { $0.hasPrefix("voix") }

        let bruts = try? d.lire(MotsTranscrits.self, .mots), partis = paroles[r.id] ?? [:]
        for (piste, mots) in partis {
            let restes = bruts?[piste].mots.filter(mots.contains).map(\.texte) ?? []
            exiger("passage supprimé", restes.isEmpty, "\(court(r.id)) garde les mots « \(restes.joined(separator: " ")) »")
        }
        let voix = try? d.lire(Separation.self, .separation)
        let audibles = Self.extraits(voix).filter { piste, e in
            // Sans casque, le micro entend aussi le son du Mac, jusqu'à 3 s plus tard.
            let entendus = (partis[piste] ?? []).map { ($0.debut, $0.fin) }
                + (piste == .moi ? partis[.autres] ?? [] : []).map { ($0.debut, $0.fin + 3) }
            return d.existe(.extrait(piste, e)) && entendus.contains { debut, fin in debut < e.fin && e.debut < fin }
        }
        exiger("passage supprimé", audibles.isEmpty, "\(court(r.id)) garde un extrait qui le fait entendre : \(audibles)")
    }

    private func anciennete(_ fichier: URL) -> Double {
        let date = try? FileManager.default.attributesOfItem(atPath: fichier.path)[.modificationDate] as? Date
        return date.map { Date.now.timeIntervalSince($0) } ?? 0
    }

    /// À la réouverture, plus aucune écriture coupée. Un moteur en commence peut-être déjà une neuve, et le petit disque ne date qu'à
    /// la seconde.
    func controlerLesRestes() {
        guard sain else { return }
        let restes = contenu(dossier).filter {
            $0.hasSuffix(".partiel") && anciennete(dossier.appending(path: $0)) > Date.now.timeIntervalSince(ouverture) + 1
        }
        exiger("fichier oublié", restes.isEmpty, "à la réouverture : \(restes)")
    }
}

extension Panneau {
    /// La réunion coupée que cette carte propose de reprendre.
    var coupee: UUID? { if case .suite(.coupee(let id, _)) = self { id } else { nil } }
}
