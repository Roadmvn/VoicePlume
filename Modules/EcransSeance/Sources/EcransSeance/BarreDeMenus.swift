import AppKit
import Apparence
import Noyau
import SwiftUI

/// Ce que l'icône annonce. La forme change, pas seulement la couleur.
package enum SigneDeBarre: Equatable {
    case repos, demarrage, preparation, action
    case enregistrement(duree: Double)

    @MainActor package init(_ contexte: Contexte) {
        let etats = contexte.atelier.etats.values.map(\.activite)
        switch contexte.seance.etat {
        case .demarrage: self = .demarrage
        case .enregistre, .arretPropose: self = .enregistrement(duree: contexte.seanceLocale?.duree ?? 0)
        case .refus: self = .action
        case .repos, .proposee, .rappel:
            if etats.contains(where: \.demandeLaPersonne) || contexte.catalogue.probleme != nil || contexte.interrompue != nil {
                self = .action
            } else {
                self = etats.contains(where: \.enCours) ? .preparation : .repos
            }
        }
    }

    var symbole: String {
        switch self {
        case .repos, .demarrage: "waveform"
        case .enregistrement: "record.circle.fill"
        case .preparation: "hourglass"
        case .action: "exclamationmark.triangle"
        }
    }

    var texte: String? {
        switch self {
        case .demarrage: "…"
        case .enregistrement(let duree): Horaire.instant(duree)
        case .repos, .preparation, .action: nil
        }
    }

    var description: String {
        switch self {
        case .repos: Emplacements.nomAffiche
        case .demarrage: "Démarrage de l'enregistrement"
        case .enregistrement(let duree): "Enregistrement en cours : \(Horaire.dit(duree))"
        case .preparation: "Préparation en cours"
        case .action: "Action à faire"
        }
    }
}

public struct IconeDeBarre: View {
    private let contexte: Contexte

    public init(_ contexte: Contexte) { self.contexte = contexte }

    public var body: some View {
        let signe = SigneDeBarre(contexte)
        HStack(spacing: 4) {
            Image(systemName: signe.symbole)
            if let texte = signe.texte { Text(texte).monospacedDigit() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(signe.description)
    }
}

public struct MenuDeBarre: View {
    private let contexte: Contexte
    @Environment(\.openSettings) private var ouvrirLesReglages

    public init(_ contexte: Contexte) { self.contexte = contexte }

    public var body: some View {
        switch contexte.seance.etat {
        case .enregistre, .arretPropose: pendant
        case .demarrage: Text("Démarrage…")
        case .refus: Text("Un refus attend votre réponse")
        case .repos, .proposee: aTraiter; enregistrer
        case .rappel: aTraiter; Text("Répondez au rappel affiché pour enregistrer")
        }
        Divider()
        let recentes = contexte.catalogue.reunions.filter { $0.statut != .enregistrement }.prefix(3)
        if !recentes.isEmpty {
            Menu("Réunions récentes") {
                ForEach(recentes) { r in Button(r.titre) { contexte.aiguillage.montrer(r.id) } }
            }
        }
        // Lue au moment du clic : l'application peut la poser après le premier dessin du menu.
        Button("Ouvrir mes réunions") { contexte.aiguillage.ouvrirFenetre() }
        Button("Réglages…") {
            NSApp.activate()
            ouvrirLesReglages()
        }
        Divider()
        Button("Quitter \(Emplacements.nomAffiche)") { NSApp.terminate(nil) }
    }

    @ViewBuilder private var pendant: some View {
        Text("Enregistrement en cours : \(Horaire.instant(contexte.seanceLocale?.duree ?? 0))")
        // Pendant la question de fin, ces deux gestes attendent la réponse du panneau.
        if case .enregistre = contexte.seance.etat {
            Button("Arrêter l'enregistrement…", action: contexte.seance.demanderArret)
            if let seance = contexte.seanceLocale { Button("Ouvrir mes notes") { seance.depliee = true } }
        }
        if let seance = contexte.seanceLocale {
            Picker("Micro", selection: Binding { seance.signaux.micro } set: { seance.choisir($0) }) {
                if seance.signaux.micro == nil { Text("Aucun micro").tag(Micro?.none) }
                ForEach(contexte.enregistreur.micros()) { Text($0.nom).tag(Micro?.some($0)) }
            }
            Button("Copier le message pour les participants") { contexte.copierLeMessage() }
            Button(SeanceLocale.texteDArrivee) { seance.noterUneArrivee() }
            // Un menu se ferme sans rien confirmer : cette ligne dit que le geste a compté.
            if let date = seance.derniereArrivee { Text("Dernière arrivée notée à \(Horaire.heure(date))") }
            Button("Quelqu'un refuse : arrêter", action: seance.refuser)
        }
    }

    @ViewBuilder private var aTraiter: some View {
        if let r = contexte.interrompue {
            Button("Un enregistrement interrompu a été retrouvé…") { contexte.aiguillage.montrer(r.id) }
        }
        if let (id, phrase) = contexte.preparationAMontrer {
            Button(phrase) { contexte.aiguillage.montrer(id) }
        }
    }

    @ViewBuilder private var enregistrer: some View {
        if contexte.catalogue.empechement != nil {
            // Le bandeau de la fenêtre principale dit pourquoi, et quoi faire.
            Button("Enregistrement impossible : voir pourquoi…") { contexte.aiguillage.ouvrirFenetre() }
        } else if PremierLancement.estAFaire(contexte) {
            Button("Terminer la mise en place…", action: contexte.terminerLaMiseEnPlace)
        } else if contexte.seance.visioEnCours {
            Text("Une réunion à distance est en cours")
            Button("Enregistrer cette réunion…") { contexte.seance.demander(suiteDe: nil) }
        } else {
            Button("Enregistrer une réunion…") { contexte.seance.demander(suiteDe: nil) }
        }
    }
}

extension Contexte {
    fileprivate var interrompue: Reunion? { catalogue.reunions.first { $0.statut == .interrompue } }

    /// Une seule ligne : ce qui demande la personne d'abord, puis ce qui avance. Dans l'ordre de la liste, pour ne pas sauter
    /// d'une réunion à l'autre.
    package var preparationAMontrer: (UUID, String)? {
        let etats = catalogue.reunions.compactMap { r in atelier.etats[r.id].map { (reunion: r, etat: $0) } }
        guard let (r, etat) = etats.first(where: \.etat.activite.demandeLaPersonne) ?? etats.first(where: \.etat.activite.enCours)
        else { return nil }
        switch etat.activite {
        case .arretee: return (r.id, "Une préparation s'est arrêtée…")
        case .enAttente: return (r.id, "En attente de mémoire : fermez des applications")
        case .enCours:
            // Une réunion trop courte s'arrête à la transcription, comme un Mac sans modèle de rédaction.
            return (r.id, atelier.redactionPossible && r.versionVoulue > 0
                ? "Compte rendu en préparation : étape \(etat.etape.rang) sur 3"
                : "Transcription en préparation : étape \(etat.etape.rang) sur 2")
        }
    }
}

extension EtatPreparation.Activite {
    fileprivate var enCours: Bool { if case .enCours = self { true } else { false } }

    fileprivate var demandeLaPersonne: Bool {
        switch self {
        case .arretee, .enAttente(.memoire): true
        default: false
        }
    }
}

extension EtapePreparation {
    /// La suppression du son ne fait pas partie du calcul : elle attend la personne, et passe tout de suite.
    fileprivate var rang: Int {
        switch self {
        case .transcrire: 1
        case .separer, .supprimerSon: 2
        case .rediger: 3
        }
    }
}
