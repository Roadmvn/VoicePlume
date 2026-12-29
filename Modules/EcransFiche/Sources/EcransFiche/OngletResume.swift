import Apparence
import Noyau
import SwiftUI

struct OngletResume: View {
    let lecture: Lecture
    @Binding var confirmation: Confirmation?

    var body: some View {
        if let compteRendu = lecture.compteRendu {
            AvisDeRelecture(lecture: lecture, compteRendu: compteRendu, confirmation: $confirmation)
            if !lecture.enCorrection { VersionsEtModele(lecture: lecture, compteRendu: compteRendu, confirmation: $confirmation) }
            let ordre = ModeleCompteRendu.trouver(compteRendu.modele).ordre
            ForEach(ordre, id: \.self) { partie in
                switch partie {
                case .resume: resume(compteRendu, titre: ordre.first != .resume)
                case .decisions:
                    PartieDeLignes(
                        lecture: lecture, titre: "Décisions", vide: "Aucune décision relevée.", invite: "Décision",
                        ajouter: "Ajouter une décision", retirer: "Supprimer cette décision", liste: \.decisions)
                case .questions:
                    PartieDeLignes(
                        lecture: lecture, titre: "Questions restées ouvertes", vide: "Aucune question restée ouverte.",
                        invite: "Question", ajouter: "Ajouter une question", retirer: "Supprimer cette question", liste: \.questions)
                case .taches: renvoi(compteRendu.taches.count)
                }
            }
        } else {
            SansCompteRendu(lecture: lecture, taches: false)
        }
    }

    @ViewBuilder
    private func resume(_ c: CompteRendu, titre: Bool) -> some View {
        if titre { TitreDePartie("Résumé") }
        if lecture.detaille, !c.sujets.isEmpty {
            ForEach(c.sujets) { sujet in
                LigneDatee {
                    Preuves(instants: [sujet.debut].compactMap(\.self), lecture: lecture, ligne: sujet.id)
                } contenu: {
                    TexteCorrigeable(
                        invite: "Titre du sujet", texte: lecture.champ(\.sujets, sujet.id, \.titre),
                        enCorrection: lecture.enCorrection, police: Police.lecture.weight(.semibold))
                    TexteCorrigeable(
                        invite: "Ce qui a été dit", texte: lecture.champ(\.sujets, sujet.id, \.texte),
                        enCorrection: lecture.enCorrection)
                }
                .id(sujet.id)
            }
        } else if c.resume.estVide, !lecture.enCorrection {
            LigneDatee { Text("Il n'y a pas assez de paroles pour un résumé.").font(Police.lecture).foregroundStyle(Couleur.secondaire) }
        } else {
            LigneDatee { TexteCorrigeable(invite: "Résumé", texte: lecture.champ(\.resume), enCorrection: lecture.enCorrection) }
        }
    }

    @ViewBuilder
    private func renvoi(_ nombre: Int) -> some View {
        TitreDePartie("Tâches")
        LigneDatee {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(nombre == 0 ? "Aucune tâche relevée." : "\(Phrases.compter(nombre, "tâche relevée", "tâches relevées")).")
                    .font(Police.lecture)
                    .foregroundStyle(nombre == 0 ? Couleur.secondaire : Couleur.texte)
                if nombre > 0 { Button("Voir les tâches") { lecture.contexte.aiguillage.onglet = .taches } }
            }
        }
    }
}

/// Reste visible lors du retour d’un passage corrigé et sur les tâches.
struct AvisDeMiseAJour: View {
    let lecture: Lecture
    @Binding var confirmation: Confirmation?

    var body: some View {
        if lecture.depassee {
            Bandeau(
                TextesConformite.compteRenduDepasse,
                bouton: !lecture.enCorrection && lecture.peutRediger && lecture.redaction == nil ? "Rédiger à nouveau…" : nil
            ) { confirmation = .rediger(.trouver(lecture.reunion.modele), lecture) }
        }
        if lecture.enCorrection {
            AvisDeCorrection(lecture: lecture)
        } else if let redaction = lecture.redaction {
            Bandeau(redaction.phrase, bouton: redaction.bouton, action: redaction.action)
        }
    }
}

private struct AvisDeRelecture: View {
    let lecture: Lecture
    let compteRendu: CompteRendu
    @Binding var confirmation: Confirmation?

    var body: some View {
        if lecture.enCorrection || lecture.redaction != nil {
            AvisDeMiseAJour(lecture: lecture, confirmation: $confirmation)
        } else if let date = compteRendu.reluLe, !lecture.depassee {
            Avis(phrase: "Relu le \(Horaire.moment(date)).", bouton: "Remettre en brouillon") { lecture.remettreEnBrouillon() }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Avertissement(lecture.depassee ? TextesConformite.compteRenduDepasse : "Brouillon à relire avant partage.")
                if lecture.presence.son, validationPossible {
                    Label("Valider la relecture supprimera le son.", systemImage: "waveform.slash")
                        .foregroundStyle(Couleur.secondaire).font(Police.detail)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        verifier
                        Spacer(minLength: 0)
                        actions
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        verifier
                        HStack(spacing: 8) { actions }
                    }
                }
            }
            .padding(12)
            .background(Couleur.panneau, in: .rect(cornerRadius: 10))
        }
    }

    private var validationPossible: Bool {
        !lecture.ecritureRefusee && !lecture.catalogue.transcriptionEnAttente(lecture.id)
    }

    @ViewBuilder private var verifier: some View {
        let rubriques = lecture.verifications
        if rubriques.count == 1, let rubrique = rubriques.first {
            Button(rubrique.libelle + " à vérifier", systemImage: "checklist") { lecture.verifier(rubrique) }
                .fixedSize().help("Voir le premier élément à vérifier")
        } else if !rubriques.isEmpty {
            HStack(spacing: 6) {
                Text("À vérifier").font(Police.controle).foregroundStyle(Couleur.secondaire)
                ForEach(rubriques) { rubrique in
                    Button(rubrique.libelle) { lecture.verifier(rubrique) }
                        .fixedSize().help("Voir le premier élément à vérifier")
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if lecture.depassee, lecture.peutRediger, validationPossible {
            Button("Rédiger à nouveau…") { confirmation = .rediger(.trouver(lecture.reunion.modele), lecture) }.fixedSize()
        }
        if validationPossible {
            Button(lecture.depassee ? "Confirmer la vérification" : "Marquer comme relu") {
                if lecture.presence.son { confirmation = .relecture(lecture) } else { lecture.marquerRelu() }
            }
            .fixedSize().boutonPrincipal()
        }
    }
}

struct AvisDeCorrection: View {
    let lecture: Lecture

    var body: some View {
        if lecture.ecritureRefusee {
            Avertissement(Phrases.enAttente("corrections"))
        } else {
            Avis(phrase: "Vos corrections sont enregistrées au fur et à mesure.")
        }
    }
}

private struct VersionsEtModele: View {
    @Bindable var lecture: Lecture
    let compteRendu: CompteRendu
    @Binding var confirmation: Confirmation?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Résumé")
                Picker("Résumé", selection: $lecture.detaille) {
                    Text("Court").tag(false)
                    Text("Détaillé").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 12)
                Text("Modèle")
                if lecture.peutRediger {
                    MenuDeChoix("Modèle", modele, parmi: ModeleCompteRendu.tous.map(\.id)) { ModeleCompteRendu.trouver($0).nom }.fixedSize()
                } else {
                    Text(ModeleCompteRendu.trouver(compteRendu.modele).nom).foregroundStyle(Couleur.secondaire)
                }
            }
            if let autre {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Rédigé le \(Horaire.moment(compteRendu.creeLe)).").foregroundStyle(Couleur.secondaire)
                    if !lecture.ecritureRefusee { Button(autre.bouton) { lecture.montrer(version: autre.version) } }
                }
            }
        }
        .font(Police.controle)
        .padding(.vertical, 4)
    }

    /// Choisir un modèle pose la question. Le menu garde le modèle actuel tant que la personne n'a pas répondu.
    private var modele: Binding<String> {
        Binding { compteRendu.modele } set: { choisi in
            if choisi != compteRendu.modele { confirmation = .rediger(.trouver(choisi), lecture) }
        }
    }

    /// La dernière version ramène à la précédente, une ancienne ramène à la dernière.
    private var autre: (bouton: String, version: Int?)? {
        let versions = lecture.presence.versions
        guard versions.count > 1 else { return nil }
        return compteRendu.version == versions.last
            ? ("Revenir à la version précédente", versions[versions.count - 2]) : ("Voir la version la plus récente", nil)
    }
}

/// Décisions ou questions, par heure. Une ligne ajoutée à la main vient à la fin.
private struct PartieDeLignes: View {
    let lecture: Lecture
    let titre: String
    let vide: String
    let invite: String
    let ajouter: String
    let retirer: String
    let liste: WritableKeyPath<CompteRendu, [Ligne]> & Sendable
    @Environment(\.undoManager) private var annulation

    var body: some View {
        let lignes = (lecture.compteRendu?[keyPath: liste] ?? []).parHeure(\.preuves)
        TitreDePartie(titre)
        if lignes.isEmpty, !lecture.enCorrection {
            LigneDatee { Text(vide).font(Police.lecture).foregroundStyle(Couleur.secondaire) }
        }
        ForEach(lignes) { ligne in
            LigneDatee {
                Preuves(instants: ligne.preuves, lecture: lecture, ligne: ligne.id)
            } contenu: {
                TexteCorrigeable(
                    invite: invite, texte: lecture.champ(liste, ligne.id, \.texte), enCorrection: lecture.enCorrection)
                if ligne.aVerifier {
                    AVerifier(preuves: ligne.preuves, lecture: lecture) {
                        lecture.choisir(false, \.aVerifier, ligne.id, liste, annulation: annulation)
                    }
                }
                if lecture.enCorrection {
                    BoutonDeRetrait(retirer) { lecture.retirer(ligne.id, liste, annulation: annulation) }
                } else if ligne.manuelle {
                    AjouteeParVous()
                }
            }
            .id(ligne.id)
        }
        if lecture.enCorrection {
            LigneDatee {
                Button(ajouter) { lecture.ajouter(Ligne(texte: "", preuves: [], manuelle: true), liste, annulation: annulation) }
                    .auBordDesChamps()
            }
        }
    }
}

/// Une ligne que ses preuves ne confirment pas toute seule. Seule la personne peut lever le doute.
struct AVerifier: View {
    let preuves: [Double]
    let lecture: Lecture
    let lever: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Avertissement(
                preuves.contains { lecture.passage(a: $0) != nil }
                    ? "À vérifier : ouvrez le passage avant de vous y fier." : "À vérifier avant de vous y fier.")
            Button("C'est vérifié", action: lever)
        }
        .auBordDesChamps(lecture.enCorrection, .trailing)
    }
}

struct AjouteeParVous: View {
    var body: some View { Text("Ajoutée par vous").font(Police.detail).foregroundStyle(Couleur.secondaire) }
}

extension Array {
    func parHeure(_ preuves: KeyPath<Element, [Double]>) -> [Element] {
        enumerated().sorted {
            ($0.element[keyPath: preuves].min() ?? .infinity, $0.offset) < ($1.element[keyPath: preuves].min() ?? .infinity, $1.offset)
        }.map(\.element)
    }
}
