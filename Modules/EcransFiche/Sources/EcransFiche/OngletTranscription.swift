import Apparence
import Noyau
import SwiftUI

struct OngletTranscription: View {
    let lecture: Lecture
    @Binding var confirmation: Confirmation?
    /// Prise de parole surlignée, trois secondes après l'ouverture d'un passage.
    @State private var surlignee: Int?
    @State private var choix: ChoixDeParoles?

    private var aiguillage: Aiguillage { lecture.contexte.aiguillage }

    var body: some View {
        let ouverte = aiguillage.instant.flatMap { lecture.passage(a: $0)?.numero }
        ScrollViewReader { defileur in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 10) { AvisDeTranscription(lecture: lecture, confirmation: $confirmation) }
                        .font(Police.controle)
                        .padding(.bottom, 10)
                    ForEach(lecture.elements) { element in
                        switch element {
                        case .parole(let r):
                            LigneDeParole(
                                lecture: lecture, replique: r, surlignee: surlignee == r.numero, ouverte: ouverte == r.numero,
                                confirmation: $confirmation, choix: $choix)
                        case .incident(_, let incident):
                            LigneDatee { Text(incident.phrase).font(Police.detail).foregroundStyle(Couleur.secondaire) }
                                .padding(.vertical, 6)
                        case .sansTexte(let a):
                            ParoleSansTexte(lecture: lecture, passage: a)
                        }
                    }
                }
                .frame(maxWidth: Mesures.margeDesHeures + Mesures.largeurDeLecture, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: lecture.enCorrection) { choix = nil }
            .focusable(!lecture.enCorrection)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { touche in
                lecture.deplacer(touche.key == .upArrow ? -1 : 1)
                return .handled
            }
            .task(id: aiguillage.instant) {
                guard let instant = aiguillage.instant, let r = lecture.passage(a: instant) else { return surlignee = nil }
                defileur.scrollTo(Element.parole(r).id, anchor: .center)
                surlignee = r.numero
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { surlignee = nil }
            }
        }
    }
}

/// En tête : les voix à nommer, ce qui peut être faux, ce que devient le son, ce qui manque.
private struct AvisDeTranscription: View {
    let lecture: Lecture
    @Binding var confirmation: Confirmation?

    var body: some View {
        if let transcription = lecture.transcription {
            if lecture.enCorrection { AvisDeCorrection(lecture: lecture) }
            pistesVides
            if transcription.visibles.isEmpty {
                Vide(titre: "Aucune parole reconnue dans cette réunion", phrase: "") {}
            } else {
                voix
            }
            son
            if lecture.echos > 0 {
                Avis(
                    phrase: (lecture.avecEchos
                        ? Phrases.compter(lecture.echos, "répétition affichée", "répétitions affichées")
                        : Phrases.compter(lecture.echos, "répétition masquée", "répétitions masquées"))
                        + " : le micro a repris la voix des participants à distance.",
                    bouton: lecture.avecEchos ? "Masquer les répétitions" : "Afficher les répétitions"
                ) { lecture.avecEchos.toggle() }
            }
        } else if lecture.preparation != nil || lecture.presence.son {
            // La file ne connaît pas encore une réunion trop courte dont la carte attend une réponse : son son est bien là.
            if case .arretee = lecture.preparation?.activite {
                Bandeau(
                    "La préparation s'est arrêtée. L'enregistrement est gardé sur ce Mac, au plus tard jusqu'au "
                        + "\(Horaire.jourEtMois(lecture.reunion.sonAuPlusTard)).", bouton: "Réessayer"
                ) {
                    lecture.contexte.atelier.reessayer(lecture.id)
                }
            } else {
                Vide(
                    titre: "La transcription se prépare",
                    phrase: "Le texte s'affichera ici dès que les voix seront séparées.") {}
            }
        } else {
            Vide(
                titre: "Il n'y a pas de transcription",
                phrase: lecture.compteRendu == nil
                    ? lecture.reunion.sonPerdu(lecture.presence)
                        ?? "Le son de cette réunion n'est plus là : elle ne peut plus être transcrite."
                    : "Elle a été supprimée. Le compte rendu reste lisible, mais ses heures n'ouvrent plus rien.") {}
        }
    }

    /// Autour d'une table, un son du Mac vide est normal. Dans une ancienne réunion, on ne sait pas s'il manque quelque chose.
    @ViewBuilder private var pistesVides: some View {
        let vides = lecture.reunion.controle?.pistesVides ?? []
        if vides.contains(.moi) {
            Bandeau("Aucune voix n'a été reçue par le micro.", bouton: "Vérifier les autorisations") {
                lecture.contexte.gestes.ouvrirReglagesDuMac(.micro)
            }
        } else if vides.contains(.autres), lecture.reunion.visio == true {
            Bandeau(
                "Aucune voix des participants à distance n'a été reçue. Seules les voix du micro figurent ici.",
                bouton: "Vérifier les autorisations"
            ) { lecture.contexte.gestes.ouvrirReglagesDuMac(.sonVisio) }
        } else if vides.contains(.autres), lecture.reunion.visio == nil {
            Avis(phrase: "Seules les voix du micro figurent ici.")
        }
    }

    @ViewBuilder private var voix: some View {
        let aNommer = lecture.voixSansNom
        if let bilan = lecture.comparaisonParticipants { Avis(phrase: bilan) }
        if aNommer > 0 {
            let seule = lecture.transcription?.voix.count == 1
            let avis = Avis(
                phrase: seule ? "Une seule voix trouvée. Vérifiez qui a parlé." : "\(aNommer) voix à nommer.",
                bouton: seule ? "Vérifier la voix" : "Nommer les voix", action: nommer)
            // Pendant la correction, le bouton en couleur est celui qui la termine.
            if lecture.enCorrection { avis } else { avis.boutonPrincipal() }
        } else if lecture.transcription?.voix.contains(where: { $0 != 0 }) == true {
            if lecture.reunion.nomsReglesLe == nil, lecture.presence.voix {
                Avis(phrase: "Les noms sont à vérifier.", bouton: "Vérifier les noms", action: nommer)
            } else {
                Avis(phrase: "Toutes les voix ont un nom.", bouton: "Modifier les noms", action: nommer)
            }
        } else if lecture.uneSeuleVoix {
            Avis(phrase: "Une seule voix trouvée.", bouton: lecture.peutChercherQuelquun ? "Il manque quelqu'un ?" : nil, action: nommer)
        }
        if lecture.enCorrection {
            Avis(phrase: "Sélectionnez des mots pour changer leur auteur. Pour tout le passage, cliquez sur le nom.")
        } else if lecture.transcription?.voix.count == 1, !lecture.ecritureRefusee {
            Avis(phrase: "Plusieurs personnes ont parlé ? Cliquez sur « Corriger », puis sélectionnez les mots à réattribuer.")
        } else if !lecture.ecritureRefusee, (lecture.transcription?.voix.count ?? 0) > 1 {
            let ecoute = lecture.ecoutables.isEmpty || lecture.contexte.seance.visioEnCours ? "" : " Vous pourrez aussi le réécouter."
            Avis(phrase: "Vérifiez les réponses courtes. Pour réattribuer un passage, cliquez sur « Corriger », puis sur le nom." + ecoute)
        }
        if lecture.unNomPeutEtreFaux { Avertissement("Des paroles peuvent être sous le nom d'un voisin." + changerUnNom) }
        if lecture.sonDifficile {
            Avertissement(
                "Le son était difficile à comprendre : beaucoup de mots peuvent être faux."
                    + (lecture.ecoutables.isEmpty ? "" : " Relisez en écoutant."))
        }
    }

    /// Le geste qui existe en ce moment dans la barre et sur chaque passage.
    private var changerUnNom: String {
        if lecture.enCorrection { return " Cliquez sur un nom pour le changer." }
        return lecture.ecritureRefusee ? "" : " Cliquez sur «\u{A0}Corriger\u{A0}», puis sur un nom pour le changer."
    }

    private func nommer() { lecture.contexte.aiguillage.demande = .nommerLesVoix(lecture.id) }

    /// Un son qui n'a pas pu être supprimé se dit dans la fenêtre principale, quel que soit l'onglet.
    @ViewBuilder private var son: some View {
        if let phrase = lecture.phraseDuSon {
            Avis(phrase: phrase, bouton: lecture.presence.son ? "Supprimer le son…" : nil) { confirmation = .son(lecture) }
        }
    }
}

/// Parole entendue, aucun mot écrit : elle garde sa place entre deux prises de parole.
private struct ParoleSansTexte: View {
    let lecture: Lecture
    let passage: Controle.ARelire

    var body: some View {
        let son = lecture.son(passage.piste, passage.passage)
        LigneDatee {
            Heure(passage.passage.debut)
        } contenu: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Avertissement("Paroles entendues, aucun mot écrit.")
                if let son { BoutonEcouter(lecteur: lecture.lecteur, extrait: son, quoi: "ce passage") }
            }
            ForEach(lecture.avisDEcoute(son), id: \.self) { Avertissement($0) }
        }
        .padding(.vertical, 7)
    }
}

/// Conserver une seule sélection pour la fiche. Le menu peut prendre le focus au champ.
private struct ChoixDeParoles {
    let source: Replique
    let plage: Range<String.Index>

    init?(_ selection: TextSelection, dans r: Replique) {
        guard case .selection(let plage) = selection.indices, r.selectionAttribuable(plage) else { return nil }
        source = r
        self.plage = plage
    }
}

private struct LigneDeParole: View {
    private enum Bulle: Identifiable {
        case vocabulaire, remplacements
        var id: Self { self }
    }

    let lecture: Lecture
    let replique: Replique
    let surlignee: Bool
    let ouverte: Bool
    @Binding var confirmation: Confirmation?
    @Binding var choix: ChoixDeParoles?
    @State private var selection: TextSelection?
    @State private var bulle: Bulle?
    @Environment(\.undoManager) private var annulation

    var body: some View {
        let son = lecture.son(replique, ouverte: ouverte)
        LigneDatee {
            Heure(replique.debut)
        } contenu: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !replique.echo { nom }
                if replique.origineEstimee != nil {
                    Text("Heure approximative").font(Police.detail).foregroundStyle(Couleur.secondaire)
                        .help("Les horaires ont été estimés à partir du texte.")
                }
                if replique.echo { Text("Répétition").font(Police.detail).foregroundStyle(Couleur.secondaire) }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if !replique.remplacements.isEmpty, !lecture.enCorrection {
                        Button(Phrases.compter(replique.remplacements.count, "mot remplacé", "mots remplacés")) { bulle = .remplacements }
                    }
                    if let son { BoutonEcouter(lecteur: lecture.lecteur, extrait: son, quoi: "ce passage") }
                    if lecture.enCorrection { actions }
                }
                .popover(item: $bulle, content: contenu)
            }
            .auBordDesChamps(lecture.enCorrection)
            if lecture.enCorrection {
                TexteCorrigeable(
                    invite: "Ce qui a été dit",
                    texte: Binding { replique.texte } set: { nouveau in
                        // À la fermeture du champ, macOS peut renvoyer le texte précédant la séparation.
                        guard let courante = lecture.transcription?.repliques.first(where: { $0.numero == replique.numero }),
                            courante.debut == replique.debut, courante.fin == replique.fin, courante.piste == replique.piste
                        else { return }
                        lecture.corriger(replique: replique.numero, nouveau)
                    }, enCorrection: true, selection: replique.echo ? nil : $selection
                )
                .onChange(of: selection) {
                    if let selection { choix = ChoixDeParoles(selection, dans: replique) }
                }
                .onChange(of: replique) {
                    if choix?.source.numero == replique.numero { choix = nil }
                }
                if let choix, choix.source == replique { attribuer(choix) }
            } else {
                Text(replique.texteSouligne).font(Police.lecture).lineSpacing(4).textSelection(.enabled)
                    .foregroundStyle(replique.echo ? Couleur.secondaire : Couleur.texte)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lecture.signalements(replique) + lecture.avisDEcoute(son), id: \.self) { Avertissement($0) }
        }
        .padding(.vertical, 7)
        .background { if surlignee { fond } }
        .accessibilityElement(children: .contain)
    }

    private var fond: some View {
        RoundedRectangle(cornerRadius: 6).fill(Couleur.action.opacity(0.12)).padding(.horizontal, -8)
    }

    @ViewBuilder private var nom: some View {
        let actuel = lecture.etiquettes.nom(replique.voix)
        if lecture.enCorrection {
            MenuDeChoix("Qui parle ici ?", valeur: actuel) {
                Section("Qui parle ici ?") {
                    ForEach(lecture.personnes.filter { lecture.etiquettes.nom($0) != actuel }, id: \.self) { voix in
                        Menu(lecture.etiquettes.nom(voix)) {
                            Button("Seulement ce passage") {
                                lecture.attribuer(replique, a: voix, partout: false, annulation: annulation)
                            }
                            Button("Tous les passages de \(actuel)") {
                                lecture.attribuer(replique, a: voix, partout: true, annulation: annulation)
                            }
                        }
                    }
                    Button("Quelqu'un d'autre") {
                        lecture.attribuer(replique, a: lecture.voixNouvelle, partout: false, annulation: annulation)
                    }
                }
            }
        } else {
            Text(actuel).font(Police.controle.weight(.semibold)).foregroundStyle(Couleur.action)
        }
    }

    private func attribuer(_ extrait: ChoixDeParoles) -> some View {
        let actuel = lecture.etiquettes.nom(replique.voix)
        let texte = String(replique.texte[extrait.plage])
        let autres = lecture.personnes.filter { lecture.etiquettes.nom($0) != actuel }
        return HStack(spacing: 10) {
            if autres.isEmpty {
                Button("Attribuer à une nouvelle personne") { choisir(lecture.voixNouvelle, pour: extrait) }.fixedSize()
            } else {
                MenuDeChoix("Attribuer la sélection") {
                    AuteursDeSelection(lecture: lecture, autres: autres) { choisir($0, pour: extrait) }
                }
                .fixedSize()
            }
            Text("«\u{A0}\(texte)\u{A0}»").lineLimit(1).font(Police.detail).foregroundStyle(Couleur.secondaire)
        }
        .auBordDesChamps()
    }

    private func choisir(_ voix: Int, pour extrait: ChoixDeParoles) {
        choix = nil
        selection = nil
        lecture.attribuer(extrait.source, selection: extrait.plage, a: voix, annulation: annulation)
    }

    private var actions: some View {
        MenuDeChoix("Autres actions") {
            if !replique.remplacements.isEmpty { Button("Voir les mots remplacés…") { bulle = .remplacements } }
            Button("Ajouter au vocabulaire…") { bulle = .vocabulaire }
            Button("Supprimer ce passage…") { confirmation = .passage(replique, lecture) }
        }
        .fixedSize()
    }

    @ViewBuilder private func contenu(_ ouverte: Bulle) -> some View {
        switch ouverte {
        case .vocabulaire: AjoutAuVocabulaire(lecture.catalogue) { bulle = nil }
        case .remplacements:
            DetailDesRemplacements(replique: replique) { remplacement in
                lecture.retablir(remplacement, dans: replique, annulation: annulation)
                bulle = nil
            }
        }
    }
}

/// Les entrées du menu sont aussi testables comme boutons, sans ouvrir de menu système.
struct AuteursDeSelection: View {
    let lecture: Lecture
    let autres: [Int]
    let choisir: (Int) -> Void

    var body: some View {
        ForEach(autres, id: \.self) { voix in
            Button(lecture.etiquettes.nom(voix)) { choisir(voix) }
        }
        Button("Quelqu'un d'autre") { choisir(lecture.voixNouvelle) }
    }
}

extension Replique {
    /// Les mots remplacés par le vocabulaire sont soulignés en pointillés.
    fileprivate var texteSouligne: AttributedString {
        var souligne = AttributedString(texte)
        for place in remplacements.compactMap(place(de:)) {
            if let place = Range(place, in: souligne) {
                souligne[place].underlineStyle = Text.LineStyle(pattern: .dot, color: Couleur.secondaire)
            }
        }
        return souligne
    }
}

package struct DetailDesRemplacements: View {
    private let replique: Replique
    private let retablir: (Remplacement) -> Void

    package init(replique: Replique, retablir: @escaping (Remplacement) -> Void) {
        self.replique = replique
        self.retablir = retablir
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(replique.remplacements, id: \.self) { r in
                VStack(alignment: .leading, spacing: 6) {
                    Text(r.mot).fontWeight(.semibold)
                    phrase("Remplacé grâce à votre vocabulaire. Texte d'origine : \(r.origine).")
                    if replique.place(de: r) == nil {
                        phrase("Sa place dans le passage n'est pas certaine : corrigez le texte à la main.")
                    } else {
                        Button("Rétablir le texte d'origine") { retablir(r) }.padding(.top, 2)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .racineDeFenetre()
    }

    private func phrase(_ texte: String) -> some View {
        Text(texte).foregroundStyle(Couleur.secondaire).fixedSize(horizontal: false, vertical: true)
    }
}

package struct AjoutAuVocabulaire: View {
    private let catalogue: Catalogue
    private let fermer: () -> Void
    @State private var mot = ""
    @State private var origine = ""
    @State private var refus: String?

    package init(_ catalogue: Catalogue, fermer: @escaping () -> Void) {
        self.catalogue = catalogue
        self.fermer = fermer
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ajouter au vocabulaire").font(Police.titreCarte).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Mot juste").gridColumnAlignment(.trailing)
                    TextField("Tilverne", text: $mot)
                }
                GridRow {
                    Text("Souvent écrit")
                    TextField("tilver ne", text: $origine)
                }
            }
            .textFieldStyle(.roundedBorder)
            Text(refus ?? "S'applique aux prochaines réunions.")
                .font(Police.detail).foregroundStyle(refus == nil ? Couleur.secondaire : Couleur.ambre)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Annuler", action: fermer).keyboardShortcut(.cancelAction)
                Spacer()
                if !mot.estVide {
                    Button("Ajouter") {
                        refus = catalogue.apprendre(mot, ecrit: origine)
                        if refus == nil { fermer() }
                    }
                    .boutonPrincipal().keyboardShortcut(.defaultAction)
                }
            }
            .frame(minHeight: 28)
        }
        .padding(16)
        .frame(width: 320)
        .racineDeFenetre()
        .onChange(of: [mot, origine]) { refus = nil }
    }
}

extension Catalogue {
    /// `nil` une fois le mot gardé, sinon ce qui l'empêche. Un mot connu reçoit la nouvelle façon de l'écrire.
    package func apprendre(_ mot: String, ecrit origine: String) -> String? {
        let mot = mot.trimmingCharacters(in: .whitespacesAndNewlines)
        let origine = origine.trimmingCharacters(in: .whitespacesAndNewlines)
        let variantes = origine.isEmpty || origine == mot ? [] : [origine]
        func rang(_ termes: [Terme]) -> Int? { termes.firstIndex { $0.mot.compare(mot, options: .caseInsensitive) == .orderedSame } }
        let avant = reglages.vocabulaire
        if let rang = rang(avant), variantes.allSatisfy(avant[rang].variantes.contains) { return "Ce mot est déjà dans la liste." }
        regler {
            // Les réglages viennent d'être relus sur le disque : le rang se cherche dans ceux-là.
            if let rang = rang($0.vocabulaire) {
                $0.vocabulaire[rang].variantes += variantes
            } else {
                $0.vocabulaire.append(Terme(mot, variantes: variantes))
            }
        }
        guard reglages.vocabulaire == avant else { return nil }
        return "Ce mot n'est pas enregistré"
            + (problemes.contains(.disquePlein) ? " : le disque est plein. Libérez de la place." : ". Réessayez.")
    }
}
