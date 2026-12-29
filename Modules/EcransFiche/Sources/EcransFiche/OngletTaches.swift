import Apparence
import Noyau
import SwiftUI

struct OngletTaches: View {
    let lecture: Lecture
    @Binding var confirmation: Confirmation?
    @Environment(\.undoManager) private var annulation

    var body: some View {
        if let compteRendu = lecture.compteRendu {
            AvisDeMiseAJour(lecture: lecture, confirmation: $confirmation)
            if compteRendu.taches.isEmpty, !lecture.enCorrection {
                Vide(
                    titre: "Aucune tâche relevée",
                    phrase: lecture.transcription == nil
                        ? "Si une tâche a été confiée, ajoutez-la ici."
                        : "Si une tâche a été confiée, retrouvez-la dans la transcription et ajoutez-la ici."
                ) {
                    if lecture.transcription != nil {
                        Button("Lire la transcription") { lecture.contexte.aiguillage.onglet = .transcription }
                    }
                    if !lecture.ecritureRefusee {
                        Button("Ajouter une tâche") {
                            lecture.commencerLaCorrection()
                            ajouter()
                        }
                    }
                }
            }
            ForEach(compteRendu.taches.parHeure(\.preuves)) { tache in
                LigneDatee {
                    Preuves(instants: tache.preuves, lecture: lecture, ligne: tache.id)
                } contenu: {
                    TexteCorrigeable(
                        invite: "Ce qu'il faut faire", texte: lecture.champ(\.taches, tache.id, \.action),
                        enCorrection: lecture.enCorrection)
                    if lecture.enCorrection {
                        QuiEtQuand(lecture: lecture, tache: tache)
                    } else {
                        AttribueeA(lecture: lecture, tache: tache)
                    }
                    if tache.aVerifier {
                        AVerifier(preuves: tache.preuves, lecture: lecture) {
                            lecture.choisir(false, \.aVerifier, tache.id, \.taches, annulation: annulation)
                        }
                    }
                    if lecture.enCorrection {
                        BoutonDeRetrait("Supprimer cette tâche") { lecture.retirer(tache.id, \.taches, annulation: annulation) }
                    } else if tache.manuelle {
                        AjouteeParVous()
                    }
                }
                .padding(.bottom, 6).id(tache.id)
            }
            if lecture.enCorrection { LigneDatee { Button("Ajouter une tâche", action: ajouter).auBordDesChamps() } }
        } else {
            SansCompteRendu(lecture: lecture, taches: true)
        }
    }

    private func ajouter() {
        lecture.ajouter(
            Tache(action: "", responsable: .nonPrecise, echeance: nil, preuves: [], manuelle: true), \.taches, annulation: annulation)
    }
}

private struct AttribueeA: View {
    let lecture: Lecture
    let tache: Tache

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                responsable.fixedSize()
                echeance.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                responsable
                echeance
            }
        }
        .font(Police.controle)
        .foregroundStyle(Couleur.secondaire)
        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore).accessibilityLabel(lecture.quiEtQuand(tache))
        .padding(.top, 2)
    }

    private var responsable: some View {
        let nom = lecture.etiquettes.nom(tache.responsable)
        return Label(nom ?? "Responsable non précisé", systemImage: "person")
            .fontWeight(nom == nil ? .regular : .semibold)
    }

    private var echeance: some View {
        Label(tache.echeance.map(lecture.etiquettes.afficher) ?? "Date non précisée", systemImage: "calendar")
    }
}

extension Lecture {
    /// « Karim, au plus tard vendredi 20 novembre ». Ce qui n'a pas été dit est écrit comme tel.
    package func quiEtQuand(_ t: Tache) -> String {
        "\(etiquettes.nom(t.responsable) ?? "Responsable non précisé"), \(t.echeance.map(etiquettes.afficher) ?? "date non précisée")"
    }

    func echeance(_ tache: UUID) -> Binding<String> {
        Binding { [self] in
            etiquettes.afficher(compteRendu?.taches.first { $0.id == tache }?.echeance ?? "")
        } set: { [self] saisie in
            changer(\.taches, tache) { [self] in
                var texte = $0.echeance ?? ""
                retaper(&texte, saisie)
                $0.echeance = texte.estVide ? nil : texte
            }
        }
    }

    /// Un nom effacé redevient « Responsable non précisé », jamais un responsable sans nom.
    func autreNom(_ tache: UUID) -> Binding<String> {
        Binding { [self] in
            compteRendu?.taches.first { $0.id == tache }?.nomTape ?? ""
        } set: { [self] saisi in
            // « Autre nom… » choisi, puis rien de tapé : la personne d'avant reste.
            changer(\.taches, tache) { if saisi != $0.nomTape { $0.responsable = saisi.estVide ? .nonPrecise : .nom(saisi) } }
        }
    }
}

extension Tache {
    fileprivate var nomTape: String { if case .nom(let n) = responsable { n } else { "" } }
}

private struct QuiEtQuand: View {
    let lecture: Lecture
    let tache: Tache
    @State private var saisieLibre: Bool
    @Environment(\.undoManager) private var annulation

    init(lecture: Lecture, tache: Tache) {
        self.lecture = lecture
        self.tache = tache
        let nomSaisi = if case .nom = tache.responsable { true } else { false }
        _saisieLibre = State(initialValue: nomSaisi)
    }

    var body: some View {
        HStack(spacing: 8) {
            MenuDeChoix(
                "Responsable", valeur: saisieLibre ? "Autre nom" : lecture.etiquettes.nom(tache.responsable) ?? "Responsable non précisé"
            ) {
                ForEach(lecture.personnes, id: \.self) { voix in
                    Button(lecture.etiquettes.nom(voix)) { choisir(.voix(voix)) }
                }
                Divider()
                Button("Responsable non précisé") { choisir(.nonPrecise) }
                Button("Autre nom…") { saisieLibre = true }
            }
            .fixedSize()
            if saisieLibre { Champ(nom: "Nom", texte: lecture.autreNom(tache.id), deborde: false).frame(width: 130) }
            Champ(nom: "Date, comme elle a été dite", texte: lecture.echeance(tache.id), deborde: false)
        }
        .font(Police.controle)
        .auBordDesChamps()
    }

    private func choisir(_ responsable: Responsable) {
        saisieLibre = false
        lecture.choisir(responsable, \.responsable, tache.id, \.taches, annulation: annulation)
    }
}

extension Lecture {
    /// Une voix par personne : deux voix au même nom ne sont proposées qu'une fois.
    package var personnes: [Int] {
        voix.reduce(into: []) { liste, v in if !liste.contains(where: { etiquettes.nom($0) == etiquettes.nom(v) }) { liste.append(v) } }
    }
}
