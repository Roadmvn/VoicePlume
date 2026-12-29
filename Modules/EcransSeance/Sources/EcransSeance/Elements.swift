import Apparence
import Noyau
import SwiftUI

/// Bouton sur toute la largeur d'un panneau étroit.
struct BoutonLarge: View {
    private let titre: String
    private let action: () -> Void

    init(_ titre: String, action: @escaping () -> Void) {
        self.titre = titre
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(titre).frame(maxWidth: .infinity) }
    }
}

/// Dit pendant trois secondes que le geste a été fait, à la place de son nom.
package struct BoutonConfirme: View {
    private let titre: String
    private let confirmation: String
    private let large: Bool
    private let action: () -> Bool
    @State private var fait: Bool

    /// `fait` : vrai seulement pour dessiner la confirmation. `action` rend faux si le geste n'a pas abouti : rien n'est confirmé.
    package init(_ titre: String, confirmation: String, large: Bool = false, fait: Bool = false, action: @escaping () -> Bool) {
        self.titre = titre
        self.confirmation = confirmation
        self.large = large
        self.action = action
        _fait = State(initialValue: fait)
    }

    package var body: some View {
        Button {
            guard action() else { return }
            fait = true
            AccessibilityNotification.Announcement(confirmation).post()
        } label: {
            // Les deux textes tiennent la même place : le bouton garde sa largeur.
            ZStack {
                Text(titre).opacity(fait ? 0 : 1)
                Text(confirmation).opacity(fait ? 1 : 0)
            }
            .frame(maxWidth: large ? .infinity : nil)
        }
        .accessibilityLabel(fait ? confirmation : titre)
        .task(id: fait) {
            guard fait, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            fait = false
        }
    }
}

/// Phrase secondaire sur plusieurs lignes.
struct Precision: View {
    private let texte: String
    private let police: Font

    init(_ texte: String, police: Font = Police.detail) {
        self.texte = texte
        self.police = police
    }

    var body: some View {
        Text(texte).font(police).foregroundStyle(Couleur.secondaire).fixedSize(horizontal: false, vertical: true)
    }
}

/// Titre d'une page et ce qu'elle explique, comme dans la fenêtre principale.
struct Explication: View {
    private let titre: String
    private let phrases: [String]

    init(_ titre: String, _ phrases: String...) {
        self.titre = titre
        self.phrases = phrases
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TitreDEtat(titre)
            ForEach(phrases, id: \.self) { Precision($0, police: Police.lecture).textSelection(.enabled) }
        }
    }
}

/// Une règle et ce qu'elle couvre.
struct Regle: View {
    private let titre: String
    private let texte: String

    init(_ titre: String, _ texte: String) {
        self.titre = titre
        self.texte = texte
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titre).font(Police.lecture.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(texte).lineSpacing(3).foregroundStyle(Couleur.secondaire).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Séparation de la couleur des cadres. Celle de macOS est plus foncée.
struct Filet: View {
    @Environment(\.colorSchemeContrast) private var contraste

    var body: some View { Divider().overlay(contraste == .increased ? Couleur.secondaire : Couleur.filet) }
}

/// À sa hauteur naturelle. Si l'écran est trop petit, défile et laisse visible ce qui l'entoure : un bouton ne doit pas en sortir.
struct Defilant<Contenu: View>: View {
    var guider = false
    @ViewBuilder let contenu: Contenu
    @State private var suiteEnDessous = true

    var body: some View {
        ViewThatFits(in: .vertical) {
            contenu
            VStack(spacing: 0) {
                // Jusque dans la marge du panneau : la barre de défilement ne passe pas sur le texte.
                ScrollView { contenu.padding(.horizontal, 12).padding(.vertical, 1) }
                    .scrollIndicatorsFlash(onAppear: true)
                    .onScrollGeometryChange(for: Bool.self) { g in
                        g.contentSize.height > g.visibleRect.maxY + 1
                    } action: { _, reste in suiteEnDessous = reste }
                    .padding(.horizontal, -12)
                if guider {
                    Label("Faites défiler pour voir la suite", systemImage: "chevron.down")
                        .font(Police.detail).foregroundStyle(Couleur.secondaire)
                        .padding(.vertical, 4)
                        .opacity(suiteEnDessous ? 1 : 0).accessibilityHidden(!suiteEnDessous)
                }
                Filet()
            }
        }
    }
}

/// Panneau étroit : un titre, une phrase, des boutons l'un sous l'autre. Mêmes marges que la petite fenêtre, qu'il remplace.
struct Carte<Boutons: View>: View {
    let titre: String
    let phrase: String
    var avertissement: String?
    @ViewBuilder let boutons: Boutons

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titre).font(Police.titreCarte).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Precision(phrase, police: Police.controle)
            if let avertissement { Avertissement(avertissement) }
            if Boutons.self != EmptyView.self { VStack(spacing: 8) { boutons }.padding(.top, 6) }
        }
        .padding(12)
        .frame(width: Mesures.largeurDuPanneau, alignment: .leading)
    }
}

extension Carte where Boutons == EmptyView {
    /// Rien à répondre.
    init(titre: String, phrase: String, avertissement: String? = nil) {
        self.init(titre: titre, phrase: phrase, avertissement: avertissement) { EmptyView() }
    }
}

/// Liste des micros, relue pendant que l'écran est ouvert : un casque branché apparaît sans rien faire.
struct ChoixDuMicro: View {
    let enregistreur: any Enregistreur
    /// Nom du choix « aucun micro en particulier ». `nil` = il n'est pas proposé.
    var sansChoix: String?
    @Binding var micro: Micro?
    /// `nil` tant que la liste n'a pas été lue.
    @State private var micros: [Micro]?

    var body: some View {
        MenuDeChoix("Micro", Binding { choisi } set: { micro = $0 }, parmi: valeurs, nom: nom).task {
            while !Task.isCancelled {
                micros = enregistreur.micros()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Un micro renommé garde son identifiant.
    private var choisi: Micro? { micros?.first { $0.id == micro?.id } ?? micro }

    /// Choisi puis débranché, il reste écrit : la personne voit ce qui manque.
    private var valeurs: [Micro?] {
        let branches = micros ?? []
        return (sansChoix == nil ? [] : [nil]) + branches + [choisi].filter { $0.map(branches.contains) == false }
    }

    private func nom(_ m: Micro?) -> String {
        guard let m else { return sansChoix ?? "" }
        return micros?.contains(m) == false ? "\(m.nom) (débranché)" : m.nom
    }
}

extension ChoixDuMicro {
    /// Celui des réglages, pour les prochaines réunions.
    init(_ contexte: Contexte) {
        self.init(
            enregistreur: contexte.enregistreur, sansChoix: "Automatique",
            micro: Binding { contexte.catalogue.reglages.micro } set: { m in contexte.catalogue.regler { $0.micro = m } })
    }
}

extension Contexte {
    var seanceLocale: SeanceLocale? { seance as? SeanceLocale }

    @discardableResult
    func copierLeMessage() -> Bool {
        exportateur.copier(texte: TextesConformite.messageAuxParticipants(conformite))
        return true
    }

    /// Le micro pris si celui de la liste n'est pas là. Mêmes mots que dans les réglages.
    var microDeRemplacement: String {
        catalogue.reglages.micro == nil
            ? "Automatique : celui du Mac, ou celui de votre réunion à distance." : "S'il n'est pas branché, celui du Mac."
    }

    /// Ce qui se prépare après un enregistrement, selon ce que ce Mac sait faire.
    var preparationEnMots: String {
        atelier.redactionPossible ? "Le compte rendu se prépare." : "La transcription se prépare."
    }

    /// Le premier lancement reprend dans sa fenêtre, là où il s'est arrêté. Une fois fini, l'accès au micro se redonne dans le panneau
    /// du rappel, sans quitter ce que la personne fait.
    public func terminerLaMiseEnPlace() {
        if catalogue.premierLancementFini { return seance.demander(suiteDe: nil) }
        seanceLocale?.renoncer()
        aiguillage.ouvrirMiseEnPlace()
    }
}

extension Catalogue {
    var premierLancementFini: Bool { reglages.accueil >= Accueil.Page.pret.rawValue }

    /// Des fichiers livrés avec l'application manquent, ou ne sont plus ceux d'origine.
    var panneDInstallation: (titre: String, cause: String)? {
        if problemes.contains(.modelesManquants) {
            return ("Installation incomplète", "Il manque des fichiers pour écrire vos réunions.")
        }
        return problemes.contains(.modelesAbimes)
            ? ("Installation abîmée", "Des fichiers qui servent à écrire vos réunions sont abîmés.") : nil
    }

    /// Pourquoi rien ne doit s'enregistrer. Mêmes cas et mêmes phrases que le bandeau de la fenêtre principale.
    package var empechement: String? {
        if problemes.contains(.dossierIntrouvable) {
            return "Vos réunions sont introuvables sur ce Mac. Ne créez pas de nouvelle réunion et prévenez la personne "
                + "qui a installé l'application."
        }
        return panneDInstallation.map {
            "\($0.titre). Vous pouvez lire vos réunions, mais pas en enregistrer. Prévenez la personne qui a installé l'application."
        }
    }
}
