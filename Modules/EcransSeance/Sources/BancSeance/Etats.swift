import Apparence
import Doublures
import EcransSeance
import Foundation
import Noyau
import SwiftUI

private let notice = "Cette notice explique ce qui est enregistré, pendant combien de temps, et à qui écrire. " + String(repeating: "\n\nTexte de la notice à faire valider par la conformité, sur plusieurs lignes pour voir la coupe.", count: 12)

/// Micro ouvert, mais aucun son ne monte.
private struct Silence: Autorisations {
    func micro() -> EtatMicro { .autorise }
    func demanderMicro() async -> EtatMicro { .autorise }
    func ecouter(_ micro: Micro?) -> AsyncStream<Float> { AsyncStream { $0.yield(0) } }
    func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool {
        niveau(0.4)
        try? await Task.sleep(for: .seconds(60))
        return false
    }
}

/// Ne répond jamais à la demande.
private struct SansReponse: Autorisations {
    func micro() -> EtatMicro { .jamaisDemande }
    func demanderMicro() async -> EtatMicro {
        try? await Task.sleep(for: .seconds(60))
        return .refuse
    }
    func ecouter(_ micro: Micro?) -> AsyncStream<Float> { AsyncStream { $0.finish() } }
    func essayerVisio(_ niveau: @escaping @Sendable (Float) -> Void) async -> Bool { false }
}

/// Le Mac refuse l'ouverture automatique.
@MainActor
private final class GestesRefuses: GestesSysteme {
    let ouvreALaSession = false
    func ouvrirReglagesDuMac(_ autorisation: Autorisation) {}
    func ouvrirALaSession(_ actif: Bool) throws { throw ErreurReunions.ecritureImpossible }
}

private func reglages(accueil: Int, essai: Reglages.EssaiVisio? = nil) -> Reglages {
    var r = Reglages()
    (r.accueil, r.essaiVisio) = (accueil, essai)
    return r
}

/// Un écran tel que la personne le voit, à dessiner ou à lire.
@MainActor
package struct Etat {
    package let nom: String
    package let vue: AnyView
    /// Ce que VoiceOver annonce sans que ce soit écrit.
    package let annonce: String?
    /// Une réunion autour d'une table : aucune application n'a pris le micro.
    package let table: Bool
}

/// Chaque état de chaque écran de la séance, l'un après l'autre.
@MainActor
package struct Etats {
    private let montrer: (Etat) async -> Void

    package static func parcourir(_ montrer: @escaping (Etat) async -> Void) async {
        let etats = Etats(montrer: montrer)
        await etats.premierLancement()
        await etats.avant()
        await etats.pendant()
        await etats.apres()
        await etats.barre()
    }

    private func montrer(_ nom: String, _ vue: some View, annonce: String? = nil, table: Bool = false) async {
        await montrer(Etat(nom: nom, vue: AnyView(vue), annonce: annonce, table: table))
    }

    private func panneau(_ nom: String, _ banc: Banc, hauteur: Double = .infinity) async {
        guard let panneau = Panneau(banc.seance) else { fatalError("Aucun panneau pour \(nom)") }
        await montrer(
            nom, VueDePanneau(banc.contexte, banc.seance, panneau, hauteurMaximale: hauteur), annonce: panneau.annonce,
            table: !banc.ecoute.dejaVue)
    }

    // MARK: Premier lancement

    private func page(
        _ nom: String, _ banc: Banc, memoire: Int = 16, notice: String? = notice, _ geste: (Accueil) async -> Void = { _ in }
    ) async {
        let accueil = Accueil(banc.contexte, patience: .milliseconds(20))
        await geste(accueil)
        await montrer(nom, PremierLancement(
            banc.contexte, accueil: accueil, machine: Machine(memoireGo: memoire, puceApple: true), notice: notice) {})
    }

    private func premierLancement() async {
        await page("01-bienvenue", Banc(reglages: reglages(accueil: 0)))
        await page("01-bienvenue-personnel", Banc(reglages: reglages(accueil: 0), usage: .personnel), notice: nil)
        await page("02-regles-personnel", Banc(reglages: reglages(accueil: 1), usage: .personnel), notice: nil)
        await page("01-bienvenue-mise-au-point", Banc(reglages: reglages(accueil: 0), conformite: nil))
        let incomplete = Banc(reglages: reglages(accueil: 0))
        incomplete.catalogue.signaler(.modelesManquants)
        await page("01-installation-incomplete", incomplete)
        let abimee = Banc(reglages: reglages(accueil: 3))
        abimee.catalogue.signaler(.modelesAbimes)
        await page("01-installation-abimee", abimee)
        await page("02-regles", Banc(reglages: reglages(accueil: 1)))
        await page("02-regles-sans-notice", Banc(reglages: reglages(accueil: 1)), notice: nil)
        await montrer("02-notice", FeuilleDeNotice(texte: notice))

        let micro = reglages(accueil: 2)
        await page("03-micro-demande", Banc(reglages: micro, autorisations: FaussesAutorisations(micro: .jamaisDemande)))
        await page("03-micro-attente", Banc(reglages: micro, autorisations: SansReponse())) { a in
            Task { await a.demanderLeMicro() }
            try? await Task.sleep(for: .milliseconds(20))
        }
        await page("03-micro-refuse", Banc(reglages: micro, autorisations: FaussesAutorisations(micro: .refuse)))
        await page("03-micro-refuse-verifie", Banc(reglages: micro, autorisations: FaussesAutorisations(micro: .refuse))) { $0.verifierLeMicro() }
        await page("03-micro-entendu", Banc(reglages: micro))
        let debranche = Banc(reglages: micro)
        debranche.catalogue.regler { $0.micro = Micro(id: "ancien", nom: "Casque sans fil") }
        await page("03-micro-debranche", debranche)
        await page("03-micro-rien-entendu", Banc(reglages: micro, autorisations: Silence()))
        await page("03-micro-absent", Banc(reglages: micro, autorisations: FaussesAutorisations(micro: .absent)))

        let son = reglages(accueil: 3)
        await page("04-son-du-mac-demande", Banc(reglages: son))
        await page("04-son-du-mac-verification", Banc(reglages: son, autorisations: Silence())) { a in
            Task { await a.essayerLaVisio() }
            try? await Task.sleep(for: .milliseconds(20))
        }
        await page("04-son-du-mac-recu", Banc(reglages: son)) { await $0.essayerLaVisio() }
        await page("04-son-du-mac-non-recu", Banc(reglages: son, autorisations: FaussesAutorisations(visioRecue: false))) {
            await $0.essayerLaVisio()
        }
        // Une nouvelle version fait souvent perdre les deux accès : la fenêtre revient pour le micro, puis passe par cette page.
        let ancien = Reglages.EssaiVisio(date: Exemples.jour, recu: true, versions: "ancienne")
        await page("04-son-du-mac-apres-mise-a-jour", Banc(reglages: reglages(accueil: 3, essai: ancien)))

        let derniere = reglages(accueil: 4, essai: Banc.miseEnPlaceFinie.essaiVisio)
        await page("05-pret", Banc(reglages: derniere))
        await page("05-pret-8-go", Banc(reglages: derniere), memoire: 8)
        await page("05-pret-avec-ouverture", Banc(reglages: derniere)) { $0.ouvrirALaSession = true }
        let preparation = Banc()
        preparation.atelier.mac = .enPreparation
        await page("05-preparation", preparation)
        let echec = Banc()
        echec.atelier.mac = .arrete(.memoireInsuffisante)
        await page("05-preparation-arretee", echec)
        echec.atelier.mac = .arrete(.disquePlein)
        await page("05-preparation-disque-plein", echec)
        await page("05-pret-ouverture-refusee", Banc(reglages: derniere, gestes: GestesRefuses())) {
            $0.ouvrirALaSession = true
            _ = $0.terminer()
        }
    }

    // MARK: Avant l'enregistrement

    private func avant() async {
        func proposition(_ nom: String, _ banc: Banc) async {
            banc.ecoute.signaler(.commencee(application: "com.microsoft.teams2"))
            _ = await banc.attendre { banc.seance.etat != .repos }
            await panneau(nom, banc)
        }
        await proposition("07-proposition", Banc(reglages: Banc.quiPropose))
        await proposition(
            "07-proposition-autorisation", Banc(reglages: Banc.quiPropose, autorisations: FaussesAutorisations(micro: .refuse)))
        let plein = Banc(reglages: Banc.quiPropose)
        plein.disque.octets = 100_000_000
        await proposition("07-proposition-disque-plein", plein)

        func rappel(
            _ nom: String, _ banc: Banc = Banc(), suiteDe: UUID? = nil, visio: Bool = false, messageOuvert: Bool = false,
            hauteur: Double = .infinity
        ) async {
            if visio { await banc.commencerUneVisio() }
            banc.seance.demander(suiteDe: suiteDe)
            banc.seance.depliee = messageOuvert
            await panneau(nom, banc, hauteur: hauteur)
        }
        await rappel("08-rappel")
        await rappel("08-rappel-personnel", Banc(usage: .personnel))
        await rappel("08-rappel-personnel-appel", Banc(reglages: Banc.microSeul, usage: .personnel), visio: true)
        await rappel("08-rappel-personnel-petit", Banc(reglages: Banc.microSeul, usage: .personnel), visio: true, messageOuvert: true, hauteur: 420)
        await rappel("08-rappel-personnel-en-ligne", Banc(usage: .personnel), visio: true, messageOuvert: true, hauteur: 420)
        let avecAccord = Banc(usage: .personnel)
        avecAccord.seance.demander(suiteDe: nil)
        avecAccord.seance.accordPersonnel = true
        await panneau("08-rappel-personnel-accord", avecAccord)
        await rappel("08-rappel-jamais-autorise", Banc(reglages: Banc.microSeul))
        await rappel("08-rappel-message-ouvert", messageOuvert: true)
        await rappel("08-rappel-petit-ecran", messageOuvert: true, hauteur: 420)
        await rappel("08-rappel-a-distance", visio: true)
        await rappel("08-rappel-a-distance-sans-son", Banc(reglages: Banc.microSeul), visio: true)
        await rappel("08-rappel-mise-au-point", Banc(conformite: nil))
        await rappel("08-rappel-notice-longue", Banc(conformite: Conformite(
            version: "2027-01-15", responsable: "Société Exemple de gestion et de conseil", contact: "protection-des-donnees@exemple.test",
            notice: Exemples.conformite.notice + "/protection-des-donnees/enregistrement-des-reunions/participants",
            joursTranscription: 90, joursReunion: 365)), messageOuvert: true)
        await rappel("08-rappel-suite", Banc(reunions: [Exemples.interrompue]), suiteDe: Exemples.interrompue.id)
        await rappel("08-rappel-micro-absent", Banc(autorisations: FaussesAutorisations(micro: .absent)))
        let debranche = Banc()
        debranche.catalogue.regler { $0.micro = Micro(id: "ancien", nom: "Casque sans fil") }
        await rappel("08-rappel-micro-debranche", debranche)
        let conseils = Banc()
        conseils.disque.octets = 920_000_000
        conseils.atelier.memoire = .forte
        await rappel("08-rappel-memoire-et-disque-bas", conseils)
        let disquePlein = Banc()
        disquePlein.disque.octets = 100_000_000
        await rappel("08-rappel-disque-plein", disquePlein)
        let incomplete = Banc()
        incomplete.catalogue.signaler(.modelesManquants)
        await rappel("08-rappel-installation-incomplete", incomplete)
        let introuvable = Banc()
        introuvable.catalogue.signaler(.dossierIntrouvable)
        await rappel("08-rappel-dossier-introuvable", introuvable)
        await rappel("08-rappel-micro-refuse", Banc(autorisations: FaussesAutorisations(micro: .refuse)))

        /// La page ouverte par « Autoriser le son du Mac ».
        func autoriser(_ nom: String, _ autorisations: any Autorisations) async {
            let banc = Banc(reglages: Banc.microSeul, autorisations: autorisations)
            await banc.commencerUneVisio()
            await montrer(
                nom,
                PanneauDuRappel(contexte: banc.contexte, seance: banc.seance, autorisation: .visio)
                    .racineDeFenetre().background(Couleur.panneau))
        }
        await autoriser("08-rappel-son-du-mac-verification", Silence())
        await autoriser("08-rappel-son-du-mac-recu", FaussesAutorisations())
        await autoriser("08-rappel-son-du-mac-non-recu", FaussesAutorisations(visioRecue: false))

        let demarrage = Banc()
        demarrage.seance.demander(suiteDe: nil)
        await demarrage.seance.confirmer()
        await panneau("08-rappel-demarrage", demarrage)
        let echec = Banc()
        echec.enregistreur.refuserDeDemarrer(.aucunMicro)
        echec.seance.demander(suiteDe: nil)
        await echec.seance.confirmer()
        await panneau("08-rappel-echec", echec)
        await montrer("08-boutons-confirmes", VStack(alignment: .leading, spacing: 8) {
            BoutonConfirme("Copier ce message", confirmation: "Message copié") { true }
            BoutonConfirme("Copier ce message", confirmation: "Message copié", fait: true) { true }
            BoutonConfirme(SeanceLocale.texteDArrivee, confirmation: "C'est noté", large: true) { true }
            BoutonConfirme(SeanceLocale.texteDArrivee, confirmation: "C'est noté", large: true, fait: true) { true }
        }
        .padding(12).frame(width: 340, alignment: .leading).racineDeFenetre().background(Couleur.panneau), table: true)
    }

    // MARK: Pendant

    private func pendant() async {
        func fenetre(
            _ nom: String, _ evenements: [EvenementCapture] = [], reglages: Reglages = Banc.miseEnPlaceFinie, visio: Bool = false,
            ouverte: Bool = false, hauteur: Double = .infinity, _ geste: (Banc) async -> Void = { _ in }
        ) async {
            let banc = Banc(reglages: reglages)
            if visio { await banc.commencerUneVisio() }
            await banc.enregistrer()
            if case .micro(let dernier)? = evenements.last(where: { if case .micro = $0 { true } else { false } }) {
                banc.enregistreur.brancher([dernier])
            }
            // La barre dit la même chose que l'alerte.
            let sansMicro = evenements.contains(.microAbsent) || evenements.contains(microMuet)
            banc.enregistreur.regler(Niveaux(
                moi: sansMicro ? 0 : 0.6, autres: evenements.contains(visioMuette) ? 0 : 0.4, duree: 3734))
            evenements.forEach(banc.enregistreur.signaler)
            try? await Task.sleep(for: .milliseconds(20))
            await geste(banc)
            await banc.passer(secondes: 1)
            banc.seance.depliee = ouverte
            await panneau(nom, banc, hauteur: hauteur)
        }
        let microMuet = EvenementCapture.pisteMuette(.moi, silence: 10), visioMuette = EvenementCapture.pisteMuette(.autres, silence: 60)
        let maintenant = Date(timeIntervalSince1970: 1_794_316_320)
        let casque = Micro(id: "sans-fil", nom: "Casque sans fil de la salle de réunion du premier étage")
        await fenetre("09-reduite")
        await fenetre("09-reduite-micro-seul", reglages: Banc.microSeul)
        await fenetre("09-reduite-a-distance", visio: true)
        await fenetre("09-reduite-visio-arrivee") { await $0.commencerUneVisio() }
        await fenetre("09-reduite-visio-sans-son", reglages: Banc.microSeul) { await $0.commencerUneVisio() }
        await fenetre("09-reduite-visio-entendue", reglages: Banc.microSeul) { b in
            await b.commencerUneVisio()
            b.seance.relancerLaVisio()
            _ = await b.attendre { b.enregistreur.relances == [.autres] }
            b.enregistreur.signaler(.ecoute(.toutLeMac))
            _ = await b.attendre { b.seance.signaux.macOuvert }
        }
        await fenetre("09-reduite-autre-son", [.autreSon(application: "Musique")])
        await fenetre("09-reduite-micro-debranche", [.micro(casque), .micro(Micro(id: "interne", nom: "Micro du MacBook Air"))])
        await fenetre("09-reduite-micro-absent", [.microAbsent])
        await fenetre("09-reduite-micro-muet", [microMuet])
        await fenetre("09-reduite-visio-muette", [visioMuette], visio: true)
        await fenetre("09-reduite-visio-relancee", [visioMuette], visio: true) { $0.seance.relancerLaVisio() }
        await fenetre("09-reduite-visio-bloquee", [visioMuette], visio: true) {
            $0.seance.relancerLaVisio()
            await $0.passer(secondes: 60)
        }
        await fenetre("09-reduite-veille", [.veille(debut: maintenant, fin: maintenant + 480)])
        await fenetre("09-reduite-disque", [.disquePresquePlein(minutes: 10)]) { $0.disque.octets = 50_000_000 }
        await fenetre("09-reduite-memoire") { $0.atelier.memoire = .critique }
        await fenetre("09-reduite-ecriture-refusee") { b in
            b.rangement.simulerDisquePlein(true)
            b.seance.noterUneArrivee()
        }
        await fenetre("09-ouverte", ouverte: true)
        await fenetre("09-ouverte-a-distance", visio: true, ouverte: true)
        await fenetre("09-ouverte-petit-ecran", ouverte: true, hauteur: 440)
        await fenetre("09-ouverte-micro-muet", [microMuet], ouverte: true)
        await fenetre(
            "09-ouverte-longue", [visioMuette, .micro(casque), .autreSon(application: "Navigateur de la société")], visio: true,
            ouverte: true
        ) { b in
            guard let id = b.seance.enCours else { return }
            b.catalogue.modifier(id) { $0.titre = "Comité de suivi du projet d'ouverture de l'espace client pour les partenaires" }
            b.catalogue.noter(String(repeating: "Relancer Karim sur le certificat avant vendredi. ", count: 12), pour: id)
        }

        let arret = Banc()
        await arret.enregistrer()
        await arret.passer(secondes: 1)
        arret.enregistreur.retenirLArret()
        arret.seance.refuser()
        _ = await arret.attendre { arret.seance.arretEnCours }
        await panneau("09-reduite-arret", arret)
        arret.enregistreur.lacher()
    }

    // MARK: Fin et après

    private func apres() async {
        func question(
            _ nom: String, reglages: Reglages = Banc.miseEnPlaceFinie, visio: Bool = false, _ geste: (Banc) async -> Void
        ) async {
            let banc = Banc(reglages: reglages)
            _ = visio ? await banc.enregistrerADistance() : await banc.enregistrer()
            await geste(banc)
            await panneau(nom, banc)
        }
        await question("10-fin-clic") { $0.seance.demanderArret() }
        await question("10-fin-clic-a-distance", visio: true) { $0.seance.demanderArret() }
        await question("10-fin-visio", visio: true) { await $0.finirLaVisio() }
        await question("10-fin-visio-micro-debranche", visio: true) { b in
            await b.finirLaVisio()
            b.enregistreur.signaler(.microAbsent)
            _ = await b.attendre { b.seance.alerte == .microAbsent }
        }
        await question("10-fin-silence") { b in
            b.enregistreur.regler(Niveaux(duree: 900, silence: 750))
            await b.passer(secondes: 1)
        }
        /// Après une première visio, une seconde application, ou la même après un moment.
        func seconde(_ application: String, _ b: Banc) async {
            await b.finirLaVisio()
            await b.passer(secondes: 20)
            b.enregistreur.regler(Niveaux(duree: 1950))
            await b.commencerUneVisio(application)
        }
        await question("10-fin-autre-visio", visio: true) { await seconde("us.zoom.xos", $0) }
        await question("10-fin-visio-reprise", visio: true) { await seconde("com.microsoft.teams2", $0) }
        await question("07-proposition-apres-un-arret", reglages: Banc.quiPropose, visio: true) { b in
            await seconde("us.zoom.xos", b)
            await b.passer(secondes: 60)
        }
        await question("10-fin-sans-redaction") { b in
            b.atelier.redactionPossible = false
            b.seance.demanderArret()
        }
        await question("10-fin-arret") { b in
            b.enregistreur.retenirLArret()
            b.seance.demanderArret()
            Task { await b.seance.arreterEtRediger() }
            _ = await b.attendre { b.seance.arretEnCours }
        }

        func arret(_ nom: String, _ niveaux: Niveaux = Niveaux(duree: 1950), _ geste: (Banc) async -> Void = { _ in }) async {
            await question(nom) { b in
                b.enregistreur.regler(niveaux)
                await geste(b)
                b.seance.demanderArret()
                await b.seance.arreterEtRediger()
            }
        }
        await arret("10-termine")
        await arret("10-trop-court", Niveaux(duree: 32))
        await arret("10-trop-court-avec-notes", Niveaux(duree: 32)) { b in
            if let id = b.seance.enCours { b.catalogue.noter("Rappeler Karim.", pour: id) }
        }
        await question("10-non-rangee") { b in
            b.rangement.simulerDisquePlein(true)
            await b.seance.arreterEtRediger()
        }
        await arret("10-sans-parole", Niveaux(duree: 200, silence: 200))
        func force(_ nom: String, _ erreur: ErreurReunions, _ duree: Double) async {
            await question(nom) { b in
                b.enregistreur.regler(Niveaux(duree: duree))
                b.enregistreur.signaler(.arretForce(erreur))
                _ = await b.attendre { b.seance.suite != nil }
            }
        }
        await force("09-arret-force", .ecritureImpossible, 1950)
        await question("09-arret-force-disque-plein") { b in
            b.atelier.redactionPossible = false
            b.enregistreur.regler(Niveaux(duree: 32))
            b.enregistreur.signaler(.arretForce(.ecritureImpossible))
            _ = await b.attendre { b.seance.suite != nil }
            b.catalogue.signaler(.disquePlein)
        }
        await force("09-arret-disque-plein", .disquePlein, 1950)
        /// Le Mac fermé à la fin d'une réunion, puis rouvert bien plus tard.
        func reveil(_ nom: String, _ duree: Double, endormiLe: Date = .now - 60, _ geste: (Banc) -> Void = { _ in }) async {
            await question(nom) { b in
                geste(b)
                b.enregistreur.regler(Niveaux(duree: duree))
                await b.passer(secondes: 1)
                b.enregistreur.signaler(.veille(debut: endormiLe, fin: endormiLe + 7200))
                _ = await b.attendre { b.seance.suite != nil }
            }
        }
        await reveil("09-arret-veille", 2720)
        await reveil("09-arret-veille-hier", 2720, endormiLe: Calendar.current.startOfDay(for: .now) - 360 * 60)
        await reveil("09-arret-veille-plus-tot", 2720, endormiLe: Exemples.jour)
        await reveil("09-arret-veille-sans-redaction", 32) { $0.atelier.redactionPossible = false }

        func seul(_ cause: ArretSeul, _ niveaux: Niveaux, secondes: Int = 1, _ geste: (Banc) async -> Void = { _ in }) async {
            await question("10-arret-seul-\(cause)", visio: cause == .visioTerminee || cause == .autreVisio) { b in
                await geste(b)
                b.enregistreur.regler(niveaux)
                await b.passer(secondes: secondes)
                precondition(b.arretSeul == cause)
            }
        }
        await seul(.silence, Niveaux(duree: 4200, silence: 1800))
        await seul(.microEnPanne, Niveaux(duree: 4200, silence: 1800)) { b in
            b.enregistreur.signaler(.microAbsent)
            _ = await b.attendre { b.seance.alerte == .microAbsent }
        }
        await seul(.visioTerminee, Niveaux(duree: 4200, silence: 600), secondes: 600) { await $0.finirLaVisio() }
        await seul(.autreVisio, Niveaux(duree: 4200), secondes: 60) { await seconde("us.zoom.xos", $0) }
        await seul(.clic, Niveaux(duree: 4200), secondes: 600) { $0.seance.demanderArret() }
        await seul(.dureeMaximale, Niveaux(duree: Seuils.dureeMaximale))

        func refus(_ nom: String, _ geste: (Banc, UUID) -> Void = { _, _ in }) async {
            await question(nom) { b in
                guard let id = b.seance.enCours else { return }
                b.seance.refuser()
                _ = await b.attendre { b.seance.etat == .refus(id) }
                geste(b, id)
            }
        }
        await refus("11-refus")
        await refus("11-refus-disque-plein") { b, id in
            b.rangement.simulerDisquePlein(true)
            b.seance.garder(id)
        }
        await refus("11-refus-supprime") { $0.seance.toutSupprimer($1) }
        await refus("11-suppression-refusee") { b, id in
            b.rangement.refuserDeSupprimer(.tout)
            b.seance.toutSupprimer(id)
        }
    }

    // MARK: Barre de menus

    private func barre() async {
        /// Le menu est dessiné par macOS : cette image montre ses lignes et leur ordre, pas son aspect.
        func menu(_ nom: String, _ banc: Banc) async {
            await montrer("menu-\(nom)", VStack(alignment: .leading, spacing: 8) {
                IconeDeBarre(banc.contexte).padding(.bottom, 8)
                MenuDeBarre(banc.contexte).buttonStyle(.plain)
            }
            .padding(16).frame(width: 380, alignment: .leading).background(Color(nsColor: .windowBackgroundColor)),
                table: !banc.ecoute.dejaVue)
        }
        await menu("repos", Banc())
        await menu("mise-en-place", Banc(reglages: reglages(accueil: 3)))
        let visio = Banc(reunions: [Exemples.prete, Exemples.enPreparation], etats: [
            Exemples.enPreparation.id: EtatPreparation(etape: .separer, activite: .enCours(part: 0.4, resteSecondes: nil)),
        ])
        await visio.commencerUneVisio()
        await menu("reunions-et-visio", visio)
        await menu("a-traiter", Banc(reunions: [Exemples.interrompue, Exemples.enPreparation], etats: [
            Exemples.enPreparation.id: EtatPreparation(etape: .rediger, activite: .enAttente(.memoire)),
        ]))
        await menu("autorisation", Banc(autorisations: FaussesAutorisations(micro: .refuse)))
        let impossible = Banc()
        impossible.catalogue.signaler(.modelesManquants)
        await menu("impossible", impossible)
        let rappel = Banc()
        rappel.seance.demander(suiteDe: nil)
        await menu("rappel", rappel)
        let enregistrement = Banc()
        await enregistrement.enregistrer()
        await enregistrement.passer(secondes: 1)
        await menu("enregistrement", enregistrement)
        enregistrement.seance.noterUneArrivee()
        await menu("enregistrement-arrivee-notee", enregistrement)
    }
}
