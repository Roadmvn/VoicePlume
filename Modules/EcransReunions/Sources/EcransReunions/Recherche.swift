import Apparence
import Foundation
import Noyau
import SwiftUI

/// Mots cherchés, comparés sans tenir compte des accents ni des majuscules.
enum Mots {
    /// `nil` sous deux lettres : la fiche reste affichée.
    static func cherches(_ saisie: String) -> String? {
        let texte = saisie.trimmingCharacters(in: .whitespacesAndNewlines)
        return texte.count >= 2 ? texte : nil
    }

    /// Au début d'un mot seulement, comme la recherche : « prix » ne marque pas « reprix ». Une lettre seule, « à » ou le « l »
    /// de « l'espace », marquerait la moitié du texte.
    static func enGras(_ extrait: String, _ recherche: String) -> AttributedString {
        var texte = AttributedString(extrait)
        for mot in recherche.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where mot.count > 1 {
            var reste = extrait.startIndex..<extrait.endIndex
            while let place = extrait.range(of: mot, options: [.caseInsensitive, .diacriticInsensitive], range: reste) {
                let debut = extrait[..<place.lowerBound].last.map { !$0.isLetter && !$0.isNumber } ?? true
                if debut, let r = Range(place, in: texte) { texte[r].inlinePresentationIntent = .stronglyEmphasized }
                reste = place.upperBound..<extrait.endIndex
            }
        }
        return texte
    }
}

struct ResultatsDeReunion: Identifiable, Equatable {
    static let visibles = 3

    let reunion: Reunion
    var passages: [Trouvaille]
    var id: UUID { reunion.id }

    /// Dans l'ordre reçu. Une réunion supprimée depuis la recherche n'apparaît plus.
    @MainActor
    static func former(_ trouvailles: [Trouvaille], _ catalogue: Catalogue) -> [ResultatsDeReunion] {
        var rangs: [UUID: Int] = [:]
        return trouvailles.reduce(into: []) { groupes, t in
            if let rang = rangs[t.reunion] {
                groupes[rang].passages.append(t)
            } else if let r = catalogue[t.reunion] {
                rangs[t.reunion] = groupes.count
                groupes.append(ResultatsDeReunion(reunion: r, passages: [t]))
            }
        }
    }

    /// « 7 passages dans 3 réunions »
    static func compte(_ groupes: [ResultatsDeReunion]) -> String {
        let passages = groupes.reduce(0) { $0 + $1.passages.count }
        return "\(passages) passage\(passages > 1 ? "s" : "") dans \(groupes.count) réunion\(groupes.count > 1 ? "s" : "")"
    }
}

extension Trouvaille.Partie {
    var nom: String {
        switch self {
        case .titre: "Titre"
        case .participants: "Participants"
        case .compteRendu: "Compte rendu"
        case .sujets: "Résumé détaillé"
        case .taches: "Tâches"
        case .transcription: "Transcription"
        case .notes: "Notes privées"
        }
    }

    var onglet: Onglet {
        switch self {
        case .titre, .participants, .compteRendu, .sujets: .resume
        case .taches: .taches
        case .transcription: .transcription
        case .notes: .notes
        }
    }
}

extension Contexte {
    /// Une question compare plusieurs réunions : avec une seule, la recherche par mot suffit.
    var questionsProposees: Bool { atelier.questionsPossibles && catalogue.reunions.count > 1 }

    /// Une question déjà posée attend elle aussi la fin d'un enregistrement ou de la place en mémoire.
    var questionRetenue: String? {
        switch atelier.attenteQuestion {
        case .enregistrement: "Votre question attend la fin de l'enregistrement en cours."
        case .memoire: "Votre question attend de la mémoire. Fermez des applications."
        case .preparationDuMac: "Votre question attend que ce Mac soit prêt."
        case .tour, .visio, nil: nil
        }
    }

    func ouvrir(_ t: Trouvaille) {
        aiguillage.montrer(
            t.reunion, t.partie.onglet, instant: t.partie == .transcription ? t.instant : nil, detaille: t.partie == .sujets)
    }
}

/// Une question à la fois. Une réponse arrivée après un arrêt est ignorée.
@MainActor @Observable
package final class Interrogation {
    package enum Etat: Equatable {
        case aucune, enCours
        /// Jamais sans passage à montrer.
        case trouvee(texte: String, preuves: [Passage])
        case pasTrouve
        case echec(memoire: Bool)
    }

    package private(set) var etat = Etat.aucune
    package private(set) var question = ""
    @ObservationIgnored private var tache: Task<Void, Never>?

    package init() {}

    /// La tâche rendue sert à attendre la fin.
    @discardableResult
    package func poser(_ question: String, _ contexte: Contexte) -> Task<Void, Never> {
        arreter()
        self.question = question
        etat = .enCours
        let t = Task { [weak self] in
            let resultat = await Self.interroger(question, contexte)
            if !Task.isCancelled { self?.etat = resultat }
        }
        tache = t
        return t
    }

    package func arreter() {
        tache?.cancel()
        tache = nil
        etat = .aucune
    }

    private static func interroger(_ question: String, _ contexte: Contexte) async -> Etat {
        do {
            guard case .trouvee(let texte, let preuves) = try await contexte.atelier.demander(question) else { return .pasTrouve }
            let montrables = preuves.filter { contexte.catalogue[$0.reunion] != nil }
            return montrables.isEmpty ? .pasTrouve : .trouvee(texte: texte, preuves: montrables)
        } catch {
            return .echec(memoire: error as? ErreurReunions == .moteur(.memoireInsuffisante))
        }
    }
}

/// Passages d'un mot. Pendant la frappe, ils restent à l'écran avec leur mot : ils ne répondent pas encore du nouveau.
@MainActor @Observable
final class Fouille {
    private(set) var trouves: (mot: String, trouvailles: [Trouvaille])?
    private(set) var echec = false

    /// `pause` : temps laissé à la frappe. Une fouille abandonnée ne change rien.
    func chercher(_ mot: String, _ recherche: any Recherche, apres pause: Duration = .milliseconds(200)) async {
        try? await Task.sleep(for: pause)
        guard !Task.isCancelled else { return }
        do {
            let trouvailles = try await recherche.chercher(mot)
            if !Task.isCancelled { (trouves, echec) = ((mot, trouvailles), false) }
        } catch {
            if !Task.isCancelled { echec = true }
        }
    }
}

// MARK: Écran

struct Resultats: View {
    let contexte: Contexte
    let question: Interrogation
    let texte: String
    let ouvrir: (Trouvaille) -> Void

    @State private var fouille = Fouille()
    @State private var essai = 0
    @State private var deplies: Set<UUID> = []

    private struct Demande: Hashable {
        let texte: String
        let essai: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if question.etat == .aucune {
                    // Sans lire les réunions, une question ne trouverait rien non plus.
                    if contexte.questionsProposees, !fouille.echec { proposition }
                    partieMots
                } else {
                    partieQuestion
                }
            }
            .frame(maxWidth: Mesures.margeDesHeures + Mesures.largeurDeLecture, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: Demande(texte: texte, essai: essai)) { await fouille.chercher(texte, contexte.recherche) }
        .onChange(of: fouille.trouves?.mot) { deplies = [] }
    }

    // MARK: Question

    @ViewBuilder private var proposition: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("«\u{A0}\(texte)\u{A0}»").font(Police.lecture).lineLimit(3)
            if let attente = contexte.atelier.attenteQuestion {
                Text(phrase(attente)).foregroundStyle(Couleur.secondaire).fixedSize(horizontal: false, vertical: true)
            } else {
                Button("Poser cette question à mes réunions") { question.poser(texte, contexte) }.boutonPrincipal()
            }
        }
        Filet()
    }

    @ViewBuilder private var partieQuestion: some View {
        switch question.etat {
        case .aucune: EmptyView()
        case .enCours:
            enTete
            HStack(spacing: 8) {
                if let retenue = contexte.questionRetenue {
                    Image(systemName: "pause.circle").accessibilityHidden(true)
                    Text(retenue)
                } else {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Recherche de la réponse dans vos réunions…")
                }
            }
            .foregroundStyle(Couleur.secondaire)
            Button("Arrêter la recherche") { question.arreter() }
        case .trouvee(let reponse, let preuves):
            enTete
            Text(reponse).font(Police.lecture).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                Text("D'après").font(Police.titrePartie).accessibilityAddTraits(.isHeader)
                ForEach(Array(preuves.enumerated()), id: \.offset) { _, p in preuve(p) }
            }
            Avertissement("Vérifiez le passage avant de vous en servir.")
            retour
        case .pasTrouve:
            enTete
            message("Pas de réponse dans vos réunions", "Aucun passage ne répond à cette question.")
            retour
        case .echec(let memoire):
            enTete
            message(
                "La réponse n'a pas pu être préparée",
                memoire
                    ? "Ce Mac manque de mémoire pour répondre. Fermez des applications, puis réessayez. La recherche par mot fonctionne."
                    : "Vos réunions ne sont pas touchées. La recherche par mot fonctionne.")
            RangeeDeBoutons {
                Button("Réessayer") { question.poser(question.question, contexte) }.boutonPrincipal()
                retour
            }
        }
    }

    private var enTete: some View {
        Text(question.question).font(Police.titreReunion).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var retour: some View {
        Button("Revenir aux passages trouvés") { question.arreter() }
    }

    private func message(_ titre: String, _ phrase: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TitreDEtat(titre)
            Text(phrase).font(Police.lecture).foregroundStyle(Couleur.secondaire).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func preuve(_ p: Passage) -> some View {
        PassageCliquable(
            instant: p.instant, texte: AttributedString("«\u{A0}\(p.texte)\u{A0}»"),
            source: "\(p.titre), \(Horaire.jourEtMois(p.date))"
        ) {
            ouvrir(Trouvaille(reunion: p.reunion, partie: .transcription, instant: p.instant, extrait: p.texte))
        }
    }

    private func phrase(_ attente: Attente) -> String {
        switch attente {
        case .enregistrement: "Les questions seront possibles après l'enregistrement en cours. La recherche par mot fonctionne."
        case .tour: "Les questions seront possibles après la préparation en cours. La recherche par mot fonctionne."
        case .preparationDuMac: "Les questions seront possibles une fois ce Mac prêt. La recherche par mot fonctionne."
        case .visio: "Les questions seront possibles après votre réunion à distance. La recherche par mot fonctionne."
        case .memoire: "Ce Mac manque de mémoire pour répondre. Fermez des applications. La recherche par mot fonctionne."
        }
    }

    // MARK: Mots

    @ViewBuilder private var partieMots: some View {
        if fouille.echec {
            message("La recherche n'a pas abouti", "Vos réunions n'ont pas pu être lues.")
            Button("Réessayer") { essai += 1 }.boutonPrincipal()
        } else if let trouves = fouille.trouves {
            let groupes = ResultatsDeReunion.former(trouves.trouvailles, contexte.catalogue)
            if groupes.isEmpty {
                Text("Aucun passage ne contient «\u{A0}\(trouves.mot)\u{A0}». Essayez un autre mot.")
                    .foregroundStyle(Couleur.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(ResultatsDeReunion.compte(groupes)).foregroundStyle(Couleur.secondaire)
                LazyVStack(alignment: .leading, spacing: 24) { ForEach(groupes) { reunion($0, trouves.mot) } }
            }
        }
    }

    private func reunion(_ g: ResultatsDeReunion, _ mot: String) -> some View {
        let caches = deplies.contains(g.id) ? 0 : max(0, g.passages.count - ResultatsDeReunion.visibles)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(g.reunion.titre).font(Police.titrePartie).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(Horaire.jour(g.reunion.debut)).font(Police.detail).foregroundStyle(Couleur.secondaire)
            }
            ForEach(g.passages.dropLast(caches)) { passage($0, Etiquettes(g.reunion.noms), mot) }
            if caches > 0 {
                Button(caches == 1 ? "Voir l'autre passage" : "Voir les \(caches) autres passages") { deplies.insert(g.id) }
                    .padding(.leading, Mesures.margeDesHeures)
            }
        }
    }

    private func passage(_ t: Trouvaille, _ noms: Etiquettes, _ mot: String) -> some View {
        PassageCliquable(
            instant: t.partie == .transcription ? t.instant : nil, texte: Mots.enGras(noms.afficher(t.extrait), mot),
            source: [t.partie.nom, t.personne].compactMap(\.self).joined(separator: ", ")
        ) { ouvrir(t) }
    }
}

/// L'heure dans la marge, le passage à droite. Toute la ligne se clique.
private struct PassageCliquable: View {
    /// `nil` : ce passage n'a pas d'heure, la marge dit « Ouvrir ».
    let instant: Double?
    let texte: AttributedString
    let source: String
    let ouvrir: () -> Void

    var body: some View {
        Button(action: ouvrir) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(instant.map(Horaire.instant) ?? "Ouvrir")
                    .font(Police.detail.monospacedDigit()).underline().foregroundStyle(Couleur.action)
                    .frame(width: Mesures.margeDesHeures, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(texte).font(Police.lecture).lineSpacing(3).multilineTextAlignment(.leading).lineLimit(4)
                        .foregroundStyle(Couleur.texte)
                    Text(source).font(Police.detail).foregroundStyle(Couleur.secondaire)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(instant.map { "Ouvrir le passage à \(Horaire.dit($0))" } ?? "Ouvrir"). \(String(texte.characters)). \(source)")
    }
}
