import Apparence
import Noyau
import SwiftUI

/// Même titre, même date, mêmes noms, mêmes onglets et même place que dans la fiche : passer de l'un à l'autre ne déplace rien.
private struct EnTeteDeReunion: View {
    let reunion: Reunion
    /// `nil` : cette réunion n'a pas encore de fiche à ouvrir.
    let contexte: Contexte?
    /// `nil` tant qu'aucune transcription n'existe.
    @State private var voix: [Int]?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 0)
                if let contexte {
                    MenuDeChoix("Supprimer") {
                        Button("Toute la réunion…") { contexte.aiguillage.demande = .supprimer(reunion.id) }
                    }
                    .fixedSize()
                }
            }
            .frame(height: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(reunion.titre)
                    .font(reunion.titre.count > 58 ? Police.titrePartie : Police.titreReunion)
                    .lineLimit(2).help(reunion.titre).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(detail).foregroundStyle(Couleur.secondaire).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let contexte { OngletsDeReunion(contexte.aiguillage).padding(.top, 4) }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, contexte == nil ? 14 : 0)
        .onChange(of: contexte?.catalogue.presences[reunion.id]?.transcription, initial: true, lireLesVoix)
        .onChange(of: reunion.revision, lireLesVoix)
        Filet()
    }

    private func lireLesVoix() { voix = contexte?.catalogue.transcription(reunion.id)?.voix }

    private var detail: String {
        let quand = "\(Dates.entiere(reunion.debut)), \(Horaire.heure(reunion.debut))"
            + (reunion.duree > 0 ? ", \(Dates.duree(reunion.duree))" : "")
        let personnes = contexte == nil ? [] : Etiquettes(reunion.noms).participants(voix ?? reunion.noms.keys.sorted())
        return personnes.isEmpty ? quand : "\(quand). \(personnes.joined(separator: ", "))."
    }
}

/// Côte à côte, ou l'un sous l'autre quand la liste élargie ne laisse plus la place.
struct RangeeDeBoutons<Boutons: View>: View {
    @ViewBuilder let boutons: Boutons

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { boutons }
            VStack(alignment: .leading, spacing: 8) { boutons }
        }
    }
}

/// Une page d'état : la réunion, ce qui se passe, ce qui est gardé, ce qu'on peut faire.
struct PageDEtat<Contenu: View>: View {
    let reunion: Reunion?
    /// Donné quand la réunion a aussi une fiche, avec ses onglets.
    var contexte: Contexte?
    let titre: String
    let phrases: [String]
    @ViewBuilder let contenu: Contenu

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reunion { EnTeteDeReunion(reunion: reunion, contexte: contexte) }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        TitreDEtat(titre)
                        ForEach(phrases, id: \.self) { phrase in
                            Text(phrase).font(Police.lecture).foregroundStyle(Couleur.secondaire).textSelection(.enabled)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    contenu
                }
                .frame(maxWidth: Mesures.largeurDeLecture, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // Sans minimum explicite, un titre sur plusieurs lignes imposerait sa hauteur à toute la fenêtre.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Ce que dit l'écran d'avancement, sans la mise en page.
struct TexteDAvancement: Equatable {
    enum Bouton: Equatable {
        case reessayer(String), insister(String)
    }

    let titre: String
    let phrases: [String]
    let bouton: Bouton?

    @MainActor
    init(_ r: Reunion, _ etat: EtatPreparation, _ contexte: Contexte) {
        let redige = contexte.etapes(r).contains(.rediger)
        let nom = redige ? "Votre compte rendu" : "Votre transcription"
        switch etat.activite {
        case .enCours:
            titre = "\(nom) se prépare"
            phrases = ["Vous pouvez fermer cette fenêtre et continuer à travailler. Tout se fait sur ce Mac."]
            bouton = nil
        case .enAttente(.tour):
            titre = "\(nom) va se préparer"
            phrases = ["Cette réunion passera à son tour, sans action de votre part."]
            bouton = nil
        case .enAttente(.preparationDuMac):
            titre = "\(nom) va se préparer"
            phrases = ["Ce Mac se prépare d'abord. Cela n'arrive qu'à l'installation ou après une mise à jour."]
            bouton = nil
        case .enAttente(.enregistrement):
            titre = "Préparation en pause"
            phrases = ["En pause pendant votre enregistrement. La préparation reprendra seule."]
            bouton = nil
        case .enAttente(.visio):
            titre = "En attente de la fin de votre réunion à distance"
            phrases = ["La préparation reprendra seule, pour ne pas la ralentir."]
            bouton = .insister(etat.etape == .rediger ? "Rédiger maintenant" : "Reprendre la préparation")
        case .enAttente(.memoire):
            titre = "En attente de mémoire"
            // Pendant une alerte critique du Mac, insister ne changerait rien : le bouton n'est pas montré.
            let critique = contexte.atelier.memoire == .critique
            phrases = [
                critique
                    ? "Fermez des applications : la préparation reprendra seule. Rien n'est perdu."
                    : "Fermez des applications, puis reprenez. Rien n'est perdu.",
            ]
            bouton = critique ? nil : .insister("Reprendre la préparation")
        case .arretee(let code) where etat.etape == .rediger:
            titre = "Le compte rendu n'a pas pu être rédigé"
            phrases = [Self.cause(code), "La transcription est prête."].compactMap(\.self)
            bouton = .reessayer(code == .disquePlein ? "Réessayer" : "Rédiger à nouveau")
        case .arretee(let code):
            titre = "La préparation s'est arrêtée"
            phrases = [
                Self.cause(code),
                "L'enregistrement est gardé sur ce Mac, au plus tard jusqu'au \(Horaire.jourEtMois(r.sonAuPlusTard)).",
            ].compactMap(\.self)
            bouton = .reessayer("Réessayer")
        }
    }

    /// Seulement les causes auxquelles la personne peut quelque chose. L'installation, elle, a son bandeau.
    private static func cause(_ code: CodeEchec) -> String? {
        switch code {
        case .disquePlein: Alerte.disque.phrase
        case .memoireInsuffisante: "Ce Mac manque de mémoire. Fermez des applications, puis réessayez."
        case .sonIllisible: "Le son enregistré ne peut pas être lu."
        case .modeleAbsent, .modeleAbime, .reponseRefusee, .tropLong, .interrompu, .interne: nil
        }
    }
}

/// Étapes de calcul, puis le son, qui attend la personne et non la file.
struct Avancement: View {
    let contexte: Contexte
    let reunion: Reunion
    let etat: EtatPreparation
    @State private var confirmation = false

    private var presence: Presence? { contexte.catalogue.presences[reunion.id] }
    private var texteLisible: Bool { presence?.transcription == true }

    var body: some View {
        let texte = TexteDAvancement(reunion, etat, contexte)
        PageDEtat(reunion: reunion, contexte: contexte, titre: texte.titre, phrases: texte.phrases) {
            VStack(alignment: .leading, spacing: 18) {
                let etapes = contexte.etapes(reunion)
                ForEach(Array(etapes.enumerated()), id: \.element) { rang, etape in
                    Etape(etape: etape, rang: rang + 1, total: etapes.count, etat: etat)
                }
            }
            if texte.bouton != nil || texteLisible { RangeeDeBoutons { boutons(texte.bouton) } }
            if let phraseDuSon {
                Filet()
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Son de la réunion").font(Police.lecture.weight(.semibold))
                        Text(phraseDuSon).font(Police.detail).foregroundStyle(Couleur.secondaire)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    // Sans texte, supprimer le son ferait perdre la réunion.
                    if presence?.son == true, texteLisible { Button("Supprimer le son…") { confirmation = true } }
                }
            }
        }
        // Mêmes mots que dans la transcription, où le son se supprime aussi.
        .alert("Supprimer le son ?", isPresented: $confirmation) {
            Button("Annuler", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Supprimer le son", role: .destructive) { contexte.supprimerLeSon(reunion.id) }
        } message: {
            Text("Vous ne pourrez plus réécouter un passage. La transcription reste.")
        }
    }

    @ViewBuilder private func boutons(_ principal: TexteDAvancement.Bouton?) -> some View {
        switch principal {
        case .reessayer(let nom):
            Button(nom) {
                if etat.activite == .arretee(.disquePlein) {
                    contexte.catalogue.reessayer()
                    guard !contexte.catalogue.problemes.contains(.disquePlein), contexte.catalogue[reunion.id] != nil else { return }
                }
                contexte.atelier.reessayer(reunion.id)
            }.boutonPrincipal()
        case .insister(let nom): Button(nom) { contexte.atelier.insister(reunion.id) }.boutonPrincipal()
        case nil: EmptyView()
        }
        if texteLisible {
            Button("Lire la transcription") { contexte.lireLaTranscription(reunion.id) }
        } else if case .reessayer = principal {
            Button("Supprimer l'enregistrement…") { contexte.aiguillage.demande = .supprimer(reunion.id) }
        }
        if contexte.voixANommer(reunion) {
            Button(contexte.nomsCommences(reunion) ? "Vérifier les noms" : "Nommer les voix") {
                contexte.aiguillage.demande = .nommerLesVoix(reunion.id)
            }
        }
    }

    /// `nil` aussi quand le son a résisté : le bandeau de la fenêtre le dit.
    private var phraseDuSon: String? {
        guard let presence, !contexte.sonNonSupprime(reunion.id) else { return nil }
        return reunion.sonEnMots(presence, redige: contexte.etapes(reunion).contains(.rediger))
    }
}

private struct Etape: View {
    let etape: EtapePreparation
    let rang: Int
    let total: Int
    let etat: EtatPreparation

    private enum Place { case finie, courante, aVenir }

    private var place: Place {
        etape.rawValue < etat.etape.rawValue ? .finie : etape == etat.etape ? .courante : .aVenir
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: signe).font(Police.lecture).foregroundStyle(couleur).frame(width: 18)
            VStack(alignment: .leading, spacing: 6) {
                Text(nom).font(Police.lecture.weight(.semibold))
                    .foregroundStyle(place == .aVenir ? Couleur.secondaire : Couleur.texte)
                if place == .courante, case .enCours(let part, _) = etat.activite { Barre(part: part) }
                Text(detail).font(Police.detail).foregroundStyle(Couleur.secondaire)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Étape \(rang) sur \(total), \(nom), \(detail)")
    }

    private var nom: String {
        switch etape {
        case .transcrire: "Écrire ce qui a été dit"
        case .separer: "Séparer les voix"
        case .supprimerSon: "Supprimer le son"
        case .rediger: "Rédiger le compte rendu"
        }
    }

    private var detail: String {
        switch place {
        case .finie: return "Terminé"
        case .aVenir: return "À venir"
        case .courante: break
        }
        return switch etat.activite {
        case .enCours(_, let reste): reste.map(Dates.reste) ?? "En cours"
        case .enAttente: "En attente"
        case .arretee: "Arrêté"
        }
    }

    private var signe: String {
        switch place {
        case .finie: return "checkmark.circle.fill"
        case .aVenir: return "circle"
        case .courante: break
        }
        return switch etat.activite {
        case .enCours: "circle.lefthalf.filled"
        case .enAttente: "pause.circle"
        case .arretee: "exclamationmark.triangle"
        }
    }

    private var couleur: Color {
        if place == .courante, case .arretee = etat.activite { return Couleur.ambre }
        return place == .aVenir ? Couleur.secondaire : Couleur.action
    }
}

/// Se remplit seulement quand un avancement est connu. Dessinée ici : celle de macOS grise dans une fenêtre inactive.
private struct Barre: View {
    let part: Double
    @Environment(\.accessibilityReduceMotion) private var sansAnimation

    var body: some View {
        Capsule().fill(Couleur.filet)
            .overlay(alignment: .leading) {
                if part > 0 {
                    Capsule().fill(Couleur.action).frame(width: 300 * min(part, 1))
                } else if !sansAnimation {
                    Repere()
                }
            }
            .frame(width: 300, height: 6)
    }
}

/// Va et vient tant que rien n'est mesuré. Sa place vient de l'heure : une animation répétée déplacerait aussi la barre.
private struct Repere: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { moment in
            let aller = (1 - cos(moment.date.timeIntervalSinceReferenceDate * .pi / 1.2)) / 2
            Capsule().fill(Couleur.action).frame(width: 60).offset(x: 240 * aller)
        }
    }
}
