import Foundation

/// Un code, jamais un extrait de texte, un nom ou un titre : ces valeurs vont dans le journal du Mac.
public enum ErreurReunions: Error, Codable, Sendable, Equatable {
    // Fichiers
    case disquePlein, ecritureImpossible
    case reunionIllisible(UUID)
    /// Le dossier des réunions a disparu ou n'est pas accessible.
    case dossierIntrouvable
    /// Une autre copie de l'application tient le dossier des réunions.
    case dejaOuverte
    // Capture
    case microRefuse, aucunMicro, aucuneSortie
    /// Fonction CoreAudio et code rendus par macOS.
    case capture(appel: String, code: Int32)
    // Moteurs
    case moteur(CodeEchec)
}

/// Raison d'un arrêt, rendue par un moteur ou par celui qui le lance.
public enum CodeEchec: String, Codable, Sendable {
    /// Fichier son absent, tronqué ou d'un format inattendu.
    case sonIllisible
    case modeleAbsent
    /// L'empreinte ne correspond pas au manifeste.
    case modeleAbime
    case memoireInsuffisante
    case disquePlein
    /// Le modèle de langue n'a pas rendu une réponse complète et conforme.
    case reponseRefusee
    /// Un seul morceau dépasse le contexte du modèle.
    case tropLong
    /// Programme disparu, tué, muet depuis `Seuils.moteurMuet` ou sans avancer depuis `Seuils.moteurBloque`.
    case interrompu
    case interne
}
