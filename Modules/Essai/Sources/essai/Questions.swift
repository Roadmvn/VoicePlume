import Foundation
import Noyau

/// Fichier de questions, avec les réunions où chercher.
struct Epreuve: Decodable {
    struct Question: Decodable {
        let texte: String
        /// Réunion où la réponse a été dite. Absente : personne ne l'a dite, et il faut répondre « pas trouvé ».
        let reunion: String?
        /// Tous doivent être dans la réponse. Plusieurs écritures possibles sont séparées par « | ».
        let attendus: [String]?
    }

    enum Avis: String {
        case juste, fausse
        /// Une réponse existait. Moins grave qu'une réponse fausse : la personne cherche à la main.
        case manquee = "manquée"
    }

    let reunions: [String]
    let questions: [Question]

    static func juger(_ q: Question, _ r: Reponse, titres: [String: String]) -> Avis {
        guard case .trouvee(let texte, let preuves) = r else { return q.reunion == nil ? .juste : .manquee }
        func simple(_ t: String) -> String { t.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR")) }
        let bonne = q.reunion.map { titres[$0] == preuves.first?.titre } ?? false
        let complete = (q.attendus ?? []).allSatisfy { $0.split(separator: "|").contains { simple(texte).contains(simple(String($0))) } }
        return bonne && complete ? .juste : .fausse
    }
}

/// Pose les questions comme l'écran de recherche. Vrai si toutes les réponses sont justes : le manifeste peut alors ouvrir les questions.
/// Relancée sur la même sortie, elle reprend les réunions déjà transcrites.
@MainActor func questions(_ o: Options) async throws -> Bool {
    let epreuve = try JSONDecoder().decode(Epreuve.self, from: Data(contentsOf: o.sujet)), banc = try Banc(o.sortie, o)
    var titres: [String: String] = [:]
    for nom in epreuve.reunions {
        let sons = o.sons.appending(path: nom), verite = try Verite.lire(sons)
        titres[nom] = verite.titre
        let connue = banc.catalogue.reunions.first { $0.titre == verite.titre }?.id
        // Sans compte rendu : la recherche ne s'appuie alors que sur ce qui a été dit, le cas le plus dur.
        let id = try connue ?? banc.ajouter(sons, verite, rediger: false)
        banc.atelier.demarrer()
        try await banc.attendre(id)
        guard let transcription = banc.catalogue.transcription(id) else { throw ErreurEssai(raison: "\(nom) n'a pas de transcription") }
        banc.catalogue.modifier(id) { $0.noms = Qualite.noms(transcription, verite) }
    }
    guard banc.atelier.redactionPossible else {
        print("\(epreuve.reunions.count) réunions transcrites. Sans moteur-texte, aucune question n'est posée.")
        return true
    }

    var avis: [Epreuve.Avis] = []
    for q in epreuve.questions {
        let debut = ContinuousClock.now, reponse = try await banc.atelier.demander(q.texte)
        avis.append(Epreuve.juger(q, reponse, titres: titres))
        let dite = if case .trouvee(let texte, let preuves) = reponse { "\(texte) [\(preuves.first?.titre ?? "")]" } else { "pas trouvé" }
        print(String(format: "%@ (%.0f s)  %@\n    %@", avis.last!.rawValue, debut.duration(to: .now) / .seconds(1), q.texte, dite))
    }
    await banc.atelier.arreter()
    print("")
    afficher(banc.releves)
    print("\(avis.count { $0 == .juste }) justes sur \(avis.count), \(avis.count { $0 == .fausse }) fausses, \(avis.count { $0 == .manquee }) manquées")
    return avis.allSatisfy { $0 == .juste }
}
