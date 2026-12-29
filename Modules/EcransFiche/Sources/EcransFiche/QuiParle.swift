import Apparence
import Noyau
import SwiftUI

/// Feuille « Qui parle ? ».
package struct QuiParle: View {
    @Bindable private var nommage: Nommage
    /// Reçoit la phrase de réussite, ou `nil` si la personne remet à plus tard.
    private let fermer: (String?) -> Void
    @FocusState private var champ: Int?

    package init(_ nommage: Nommage, fermer: @escaping (String?) -> Void) {
        self.nommage = nommage
        self.fermer = fermer
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TitreDEtat("Qui parle ?")
            if nommage.pasEncoreSeparees {
                phrase("Les voix ne sont pas encore séparées. Revenez quand la transcription sera prête.")
                seulementFermer
            } else if let proposition = nommage.apercu {
                apercu(proposition)
            } else if nommage.voix.isEmpty, !nommage.peutAjouter {
                phrase("Une seule voix figure dans cette transcription.")
                seulementFermer
            } else if nommage.etape == .nombre {
                nombre
            } else {
                noms
            }
        }
        .padding(20)
        .frame(width: 680, alignment: .leading)
        .background(Couleur.panneau)
        .racineDeFenetre()
        .onDisappear { nommage.fermer() }
    }

    private func phrase(_ texte: String) -> some View {
        Text(texte).foregroundStyle(Couleur.secondaire).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var avertissementDeSaisie: some View {
        if let souci = nommage.souci { Avertissement(souci) }
        if nommage.peutIgnorerLaSaisie {
            Button("Fermer sans enregistrer les noms") { nommage.fermer(); fermer(nil) }
        }
    }

    private var seulementFermer: some View {
        HStack {
            Spacer()
            Button("Fermer") { fermer(nil) }.keyboardShortcut(.cancelAction)
        }
    }

    private var plusTard: some View {
        Button(nommage.dejaValides ? "Annuler" : "Plus tard") {
            if nommage.remettre() { fermer(nil) }
        }
        .keyboardShortcut(.cancelAction)
    }

    @ViewBuilder private var revenir: some View {
        if nommage.peutRevenir {
            Button("Annuler la voix ajoutée") { nommage.revenirEnArriere() }
                .disabled(nommage.recherche)
                .help("Les voix redeviennent comme avant. Les noms écrits depuis restent, sauf sur une voix qui a changé.")
        }
    }

    // MARK: Nombre de voix

    @ViewBuilder private var nombre: some View {
        Text(constat + (nommage.peutAjouter ? " Manque-t-il quelqu'un ?" : "")).font(Police.lecture)
        if nommage.peutRevenir {
            phrase("S’il y a une voix de trop, annulez l’ajout ou donnez le même nom aux deux voix.")
        } else if nombreDeVoix <= 1 {
            if nommage.peutAjouter {
                phrase("Si plusieurs personnes ont parlé, cliquez sur « Il manque quelqu’un » pour comparer un autre découpage.")
            }
        } else {
            phrase("Pour réunir deux voix, donnez-leur le même nom.")
        }
        if nommage.extraitsPresents { phrase("Vous pourrez écouter les extraits disponibles avant de choisir.") }
        if let bouton = boutonQuiPerdDesCorrections {
            Avertissement(
                "«\u{A0}\(bouton)\u{A0}» ne change rien avant votre accord. Appliquer le nouveau découpage remplacera vos corrections sur cette piste.")
        }
        if !nommage.peutAjouter {
            phrase("L'application ne distingue pas plus de voix. Vous pourrez corriger chaque passage dans la transcription.")
        }
        avertissementDeSaisie
        // Deux boutons aussi longs ne tiennent pas à côté des autres.
        if deuxPistes, !nommage.recherche {
            HStack(spacing: 8) {
                chercher(.moi)
                chercher(.autres)
            }
        }
        HStack(spacing: 8) {
            plusTard
            revenir
            Spacer()
            if nommage.recherche {
                ProgressView().controlSize(.small)
                Text("Nouveau découpage des voix…").foregroundStyle(Couleur.secondaire)
            } else {
                if !deuxPistes, let piste = nommage.pistesARedecouper.first { chercher(piste) }
                Button(nommage.voix.isEmpty ? "Continuer" : nombreDeVoix == 1 ? "Nommer la voix" : "Nommer les voix") { nommage.confirmerLeNombre() }.boutonPrincipal()
            }
        }
        .frame(minHeight: 28)
        .padding(.top, 4)
    }

    private var nombreDeVoix: Int { nommage.voix.count + (nommage.proprietairePresent ? 1 : 0) }

    private var constat: String {
        let n = nommage.voix.count
        if nommage.proprietairePresent {
            return n == 0 ? "Une seule voix trouvée." : Phrases.compter(n, "voix trouvée", "voix trouvées") + " en plus de la vôtre."
        }
        return n == 1 ? "Une seule voix trouvée." : "\(n) voix trouvées."
    }

    private var deuxPistes: Bool { nommage.pistesARedecouper.count > 1 }

    private func titre(_ piste: Piste?) -> String {
        guard nommage.desDeuxCotes, let piste else { return "Il manque quelqu'un" }
        return piste == .moi ? "Il manque quelqu'un dans la pièce" : "Il manque quelqu'un à distance"
    }

    private func chercher(_ piste: Piste) -> some View {
        Button(titre(piste)) { Task { await nommage.preparerApercu(piste) } }
    }

    /// Des deux côtés à la fois : le nom commun aux deux boutons.
    private var boutonQuiPerdDesCorrections: String? {
        let pistes = nommage.pistesOuCorrigerSePerd
        return pistes.isEmpty ? nil : titre(pistes.count == 1 ? pistes[0] : nil)
    }

    // MARK: Comparer avant d'appliquer

    @ViewBuilder private func apercu(_ a: Nommage.Apercu) -> some View {
        let cote = a.piste == .moi ? "Dans la pièce" : "À distance"
        let nombre = a.passages.count
        Text("\(cote) · \(a.nombreAvant) voix actuellement, \(nombre) dans l’aperçu")
            .font(Police.lecture)
        phrase("Ce découpage s’appliquera à toute la piste. Vous pourrez ensuite nommer les voix.")
        if a.ecoutable {
            phrase("Écoutez les voix proposées. L’aperçu ne modifie pas la transcription.")
            if nommage.contexte.seance.visioEnCours { Avertissement(Phrases.ecouteADistance) }
        } else {
            phrase("Aucun extrait disponible. Comparez les phrases avant d’appliquer le découpage.")
        }
        if nombre > 3 { ScrollView { passages(a) }.frame(height: 252) } else { passages(a) }
        if nommage.lecteur.illisible != nil {
            Avertissement("Cet extrait ne peut pas être lu. Aidez-vous de la phrase affichée.")
        }
        if nommage.pistesOuCorrigerSePerd.contains(a.piste) {
            Avertissement("Appliquer remplacera les corrections du texte et des voix sur cette piste. Vous pourrez revenir en arrière tant que la fenêtre reste ouverte.")
        }
        Filet()
        HStack(spacing: 8) {
            Button("Annuler") { nommage.annulerApercu() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button("Appliquer le découpage") { nommage.appliquerApercu() }.boutonPrincipal()
        }
    }

    private func passages(_ a: Nommage.Apercu) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(a.passages) { p in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) {
                        Text(Horaire.instant(p.debut)).monospacedDigit().foregroundStyle(Couleur.secondaire)
                        Text(Nommage.etiquette(p.id)).font(Police.controle.weight(.semibold))
                        if let ancien = p.avant, ancien != p.id {
                            Text("Actuellement \(nommage.nomsRetenus[ancien] ?? Nommage.etiquette(ancien))")
                                .foregroundStyle(Couleur.secondaire).lineLimit(1)
                        }
                        Spacer()
                        if let extrait = p.extrait {
                            BoutonEcouter(lecteur: nommage.lecteur, extrait: extrait, quoi: "l'extrait de \(Nommage.etiquette(p.id))")
                        } else if a.ecoutable {
                            Text("Sans extrait").foregroundStyle(Couleur.secondaire)
                        }
                    }
                    .frame(minHeight: 28)
                    Text("«\u{A0}\(p.phrase)\u{A0}»").lineLimit(2).fixedSize(horizontal: false, vertical: true).help(p.phrase)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Noms

    @ViewBuilder private var noms: some View {
        phrase(consigne)
        if nommage.extraitsPresents, nommage.contexte.seance.visioEnCours { Avertissement(Phrases.ecouteADistance) }
        VStack(alignment: .leading, spacing: 12) {
            if nommage.proprietairePresent {
                HStack(spacing: 12) {
                    Text(Nommage.etiquette(0)).frame(width: Self.colonnes, alignment: .leading)
                    saisie(0)
                }
                .frame(minHeight: 28)
            }
            // Au-delà de cinq voix, la liste défile. La ligne coupée montre qu'il y a une suite.
            if nommage.voix.count > 5 { ScrollView { lignes }.frame(height: 304) } else { lignes }
        }
        ForEach(nommage.regroupements, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        if nommage.lecteur.illisible != nil {
            Avertissement("Cet extrait ne peut pas être lu. Aidez-vous de la phrase affichée.")
        }
        avertissementDeSaisie
        Filet()
        if !nommage.dejaValides {
            phrase("« Plus tard » conserve les noms déjà saisis.").font(Police.detail)
        }
        if nommage.extraitsPresents {
            phrase(
                "Les extraits seront supprimés à l’enregistrement des noms ou au plus tard le \(Horaire.jourEtMois(nommage.dateLimite)).")
                .font(Police.detail)
        }
        if nommage.peutAjouter {
            phrase("Après enregistrement, vous pourrez encore corriger les voix à la main. La recherche automatique ne sera plus disponible.")
                .font(Police.detail)
        }
        HStack(spacing: 8) {
            plusTard
            revenir
            Spacer()
            Button("Enregistrer les noms") {
                let extraits = nommage.extraitsPresents
                if nommage.enregistrer() {
                    fermer("Noms mis à jour dans la transcription et le compte rendu." + (extraits ? " Extraits supprimés." : ""))
                }
            }
            .boutonPrincipal()
        }
    }

    private var consigne: String {
        if nommage.voix.isEmpty { return "Vérifiez votre nom." }
        return (nommage.extraitsPresents ? "Écoutez chaque extrait et écrivez le nom." : "Écrivez le nom de chaque personne.")
            + (nommage.voix.contains(where: nommage.peutEtreMoi) ? " Sur votre voix, cliquez sur «\u{A0}C'est moi\u{A0}»." : "")
            + " Laissez le champ vide pour garder une voix anonyme."
            + (nommage.voix.count > 1 ? " Un même nom regroupe les voix." : "")
    }

    /// Place du bouton et du nom provisoire, avant le champ.
    private static let colonnes = 184.0

    private var lignes: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(nommage.groupes, id: \.voix.first?.id) { groupe in
                if let titre = groupe.titre { Text(titre).font(Police.controle.weight(.semibold)).padding(.top, 4) }
                ForEach(groupe.voix, content: ligne)
            }
        }
    }

    /// La phrase sous le nom, jamais à côté : coupée après trois mots, elle ne ferait reconnaître personne.
    private func ligne(_ voix: Nommage.Voix) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    ecoute(voix).frame(width: 96, alignment: .leading)
                    Text(Nommage.etiquette(voix.id))
                }
                .frame(width: Self.colonnes, alignment: .leading)
                saisie(voix.id)
                if nommage.peutEtreMoi(voix) {
                    if nommage.aMonNom(voix) {
                        Text("C'est vous")
                    } else {
                        Button("C'est moi") { nommage.cEstMoi(voix) }.accessibilityLabel("C'est moi, \(Nommage.etiquette(voix.id))")
                    }
                }
            }
            .frame(minHeight: 28)
            if !voix.phrase.estVide {
                Text("«\u{A0}\(voix.phrase)\u{A0}»")
                    .font(Police.detail).foregroundStyle(Couleur.secondaire).lineLimit(1).help(voix.phrase)
                    .padding(.leading, Self.colonnes + 12)
            }
        }
    }

    @ViewBuilder
    private func ecoute(_ voix: Nommage.Voix) -> some View {
        if let url = voix.extrait {
            BoutonEcouter(
                lecteur: nommage.lecteur, extrait: LecteurDeSon.Extrait(url: url), quoi: "l'extrait de \(Nommage.etiquette(voix.id))")
        } else {
            Text("Sans extrait").font(Police.detail).foregroundStyle(Couleur.secondaire)
        }
    }

    /// Retour passe au champ suivant : valider supprimerait les extraits avant la fin de la saisie.
    private func saisie(_ numero: Int) -> some View {
        TextField(
            numero == 0 ? "Votre nom" : "Nom de cette personne",
            text: Binding { nommage.noms[numero] ?? "" } set: { nommage.noms[numero] = $0 }
        )
        .textFieldStyle(.roundedBorder)
        .frame(width: 200)
        .focused($champ, equals: numero)
        .onSubmit { champ = nommage.voixApres(numero) }
        .accessibilityLabel(numero == 0 ? "Votre nom" : "Nom de \(Nommage.etiquette(numero))")
    }
}
