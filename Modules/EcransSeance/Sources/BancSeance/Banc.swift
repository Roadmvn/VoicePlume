import Doublures
import EcransSeance
import Foundation
import Noyau

/// Une séance avec des services dont on tient les commandes, et un temps qu'on fait avancer soi-même.
@MainActor
package final class Banc {
    /// Place libre annoncée à la séance.
    package final class Libre { package var octets: Int64 = 100_000_000_000 }

    package let contexte: Contexte
    package let seance: SeanceLocale
    package let atelier: FauxAtelier
    package let rangement: RangementEnMemoire
    package let enregistreur = EnregistreurTemoin()
    package let ecoute = EcouteTemoin()
    package let disque = Libre()

    /// `battement` : pour laisser la séance suivre l'horloge, au lieu de `passer(secondes:)`.
    package init(
        reunions: [Reunion] = [], reglages: Reglages = Banc.miseEnPlaceFinie,
        autorisations: any Autorisations = FaussesAutorisations(), etats: [UUID: EtatPreparation] = [:],
        gestes: (any GestesSysteme)? = nil, conformite: Conformite? = Exemples.conformite, usage: ProfilLivraison? = nil,
        battement: Duration? = nil
    ) {
        rangement = RangementEnMemoire(reunions.map { .init($0) }, reglages: reglages)
        atelier = FauxAtelier(etats)
        let modele = Contexte.exemple(atelier: atelier, rangement: rangement), disque = disque
        let profil = usage ?? conformite.map(ProfilLivraison.organisation) ?? .essai
        seance = SeanceLocale(
            catalogue: modele.catalogue, enregistreur: enregistreur, ecoute: ecoute, atelier: atelier,
            usage: profil, octetsLibres: { disque.octets }, battement: battement)
        contexte = Contexte(
            catalogue: modele.catalogue, aiguillage: modele.aiguillage, seance: seance, atelier: atelier,
            enregistreur: enregistreur, autorisations: autorisations, recherche: modele.recherche, assembleur: modele.assembleur,
            exportateur: modele.exportateur, gestes: gestes ?? modele.gestes, usage: profil)
    }

    package static var miseEnPlaceFinie: Reglages {
        var r = Reglages()
        (r.nom, r.accueil) = ("Antoine", 5)
        r.essaiVisio = .init(date: Exemples.jour, recu: true, versions: Reglages.EssaiVisio.versionsActuelles)
        return r
    }

    /// La personne n'a jamais autorisé le son du Mac.
    package static var microSeul: Reglages {
        var r = miseEnPlaceFinie
        r.essaiVisio = nil
        return r
    }

    /// La personne a coché la proposition d'enregistrer.
    package static var quiPropose: Reglages {
        var r = miseEnPlaceFinie
        r.proposerADistance = true
        return r
    }

    package var catalogue: Catalogue { contexte.catalogue }

    /// Pourquoi l'enregistrement s'est arrêté sans un clic. `nil` : la carte affichée dit autre chose.
    package var arretSeul: ArretSeul? { if case .arretDeSecours(_, let cause, _) = seance.suite { cause } else { nil } }

    /// Laisse passer les tâches en attente jusqu'à ce que la condition soit vraie. Rend faux après dix secondes : ce Mac peut être chargé.
    package func attendre(_ condition: () -> Bool) async -> Bool {
        let limite = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < limite else { return false }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return true
    }

    package func passer(secondes: Int) async { for _ in 0..<secondes { await seance.battre() } }

    package func commencerUneVisio(_ application: String = "com.microsoft.teams2") async {
        ecoute.signaler(.commencee(application: application))
        _ = await attendre { seance.visioEnCours }
    }

    package func finirLaVisio() async {
        ecoute.signaler(.terminee)
        _ = await attendre { !seance.visioEnCours }
    }

    /// Du rappel jusqu'au premier son écrit.
    @discardableResult
    package func enregistrer(suiteDe reunion: UUID? = nil) async -> UUID? {
        seance.demander(suiteDe: reunion)
        await seance.confirmer()
        enregistreur.signaler(.ecoute(enregistreur.demarrages.last?.sonDuMac == true ? .toutLeMac : .microSeul))
        enregistreur.signaler(.micro(enregistreur.micros()[0]))
        enregistreur.signaler(.demarre)
        _ = await attendre { seance.enCours != nil }
        return seance.enCours
    }

    /// L'application tient le micro depuis le clic, assez longtemps pour être la réunion elle-même.
    @discardableResult
    package func enregistrerADistance(_ application: String = "com.microsoft.teams2") async -> UUID? {
        await commencerUneVisio(application)
        let id = await enregistrer()
        await passer(secondes: Int(Seuils.visioInstallee))
        return id
    }
}
