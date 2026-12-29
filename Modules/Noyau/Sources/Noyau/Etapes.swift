import Foundation

/// Les quatre étapes montrées à l'écran.
public enum EtapePreparation: Int, Codable, Sendable, CaseIterable {
    /// Moteur du son : prépare les pistes, repère la parole, écrit les mots.
    case transcrire = 1
    /// Moteur du son : sépare les voix de chaque piste, assemble les répliques, contrôle que rien ne manque.
    case separer
    /// Application : seule étape qui supprime le son. Aucun moteur : elle passe tout de suite.
    case supprimerSon
    /// Moteur du texte.
    case rediger

    /// Première étape qui manque, déduite des fichiers : rien à réparer après une coupure.
    /// Le son attend soit un contrôle bon, si la suppression automatique est active, soit l'accord de la personne.
    /// La rédaction, elle, n'attend pas le son.
    public static func suivante(
        _ reunion: Reunion, _ presence: Presence, suppressionAutomatique: Bool = Seuils.suppressionAutomatique
    ) -> EtapePreparation? {
        guard reunion.statut == .acceptee else { return nil }
        guard presence.transcription else {
            // Des mots sans le son ne servent plus à rien : séparer les voix demande le son.
            return !presence.son ? nil : presence.mots ? .separer : .transcrire
        }
        let bon = suppressionAutomatique && reunion.controle?.sonSupprimable(visio: reunion.visio) == true
        if presence.son, bon || reunion.sonInutileLe != nil { return .supprimerSon }
        return reunion.versionVoulue > (presence.versions.last ?? 0) ? .rediger : nil
    }
}

/// Ce qui doit disparaître à une date donnée. Calcul seul : `Rangement.purger` l'applique.
/// La date limite du son ne dépend ni du contrôle, ni de l'existence d'un texte : elle est annoncée aux participants.
public enum Purge: Sendable, Equatable {
    /// Coupure restée sans réponse : passe à `acceptee`, pour que le texte existe avant la date limite.
    case preparer
    /// `son/` et `voix/`.
    case son
    case transcription
    /// Compte rendu, titre, participants et notes compris.
    case reunion

    /// `maintenant` : une heure d'avance, voir `Seuils.purge`. `creeLe` : date du dossier de la réunion. Une horloge en avance ce
    /// jour-là, ou une fiche modifiée, garderait sinon le son sans fin.
    public static func pour(
        _ r: Reunion, _ presence: Presence, maintenant: Date, _ conformite: Conformite?, creeLe: Date = .distantFuture
    ) -> [Purge] {
        func passe(_ jours: Int, depuis date: Date) -> Bool { maintenant >= date.addingTimeInterval(Double(jours) * 86_400) }
        let debut = min(r.debut, creeLe)
        switch r.statut {
        case .enregistrement: return []
        case .aSupprimer: return [.reunion]
        // Sans l'heure d'avance : la personne a vingt-quatre heures pour répondre.
        case .refusee where maintenant >= r.supprimeeSansReponse + Seuils.purge: return [.reunion]
        default: break
        }
        if let c = conformite, passe(c.joursReunion, depuis: debut) { return [.reunion] }
        var purges: [Purge] = []
        if passe(Seuils.joursSon, depuis: debut), presence.son || presence.voix { purges.append(.son) }
        if r.statut == .interrompue, purges.isEmpty, passe(Seuils.joursAvantPreparation, depuis: r.fin) { purges.append(.preparer) }
        if let c = conformite, presence.transcription, passe(c.joursTranscription, depuis: debut) { purges.append(.transcription) }
        return purges
    }
}
