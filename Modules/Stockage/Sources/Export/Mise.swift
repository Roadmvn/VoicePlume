import AppKit
import Noyau

/// Met une réunion en page, pour Word comme pour une copie.
struct Mise {
    let texte = NSMutableAttributedString()
    private let document: DocumentReunion
    private let etiquettes: Etiquettes

    init(_ document: DocumentReunion, _ contenu: Contenu) {
        self.document = document
        let nom = document.proprietaire.trimmingCharacters(in: .whitespacesAndNewlines)
        // « Moi » ne veut rien dire pour celui qui reçoit le document.
        etiquettes = Etiquettes((nom.isEmpty ? [:] : [0: nom]).merging(document.reunion.noms.filter { !$0.value.allSatisfy(\.isWhitespace) }) { $1 })

        entete()
        if contenu == .notes {
            titre("Notes privées")
            ligne(document.notes)
            return
        }
        // La relecture porte sur le compte rendu : une transcription n'est jamais dite relue.
        if contenu != .transcription {
            let depasse = document.compteRendu.map { $0.aRevoir(pour: document.reunion.revision) } ?? false
            if depasse { ligne(TextesConformite.compteRenduDepasse, .gras) }
            ligne(TextesConformite.mention(reluLe: depasse ? nil : document.compteRendu?.reluLe, par: nom.isEmpty ? "l'organisateur" : nom), .mention)
        }
        switch contenu {
        case .compteRendu(let detaille): compteRendu(detaille: detaille)
        case .transcription: transcription()
        case .complet(let detaille):
            compteRendu(detaille: detaille)
            transcription()
        case .taches: document.compteRendu.map(taches) ?? compteRenduAbsent()
        case .notes: break
        }
    }

    private func entete() {
        let r = document.reunion
        ligne(r.titre, .grandTitre)
        ligne("\(Horaire.jour(r.debut)), \(Horaire.heure(r.debut)). Durée : \(Horaire.instant(r.duree)).")
        let participants = etiquettes.participants(document.transcription?.voix ?? r.noms.keys.sorted())
        if !participants.isEmpty { ligne("Participants : \(participants.joined(separator: ", ")).") }
    }

    // MARK: Compte rendu

    private func compteRendu(detaille: Bool) {
        guard let c = document.compteRendu else { return compteRenduAbsent() }
        for partie in ModeleCompteRendu.trouver(c.modele).ordre {
            switch partie {
            case .resume: resume(c, detaille: detaille)
            case .decisions: liste("Décisions", c.decisions, vide: "Aucune décision relevée.")
            case .questions: liste("Questions restées ouvertes", c.questions, vide: "Aucune question restée ouverte.")
            case .taches: taches(c)
            }
        }
    }

    private func compteRenduAbsent() { ligne("Le compte rendu n'est pas disponible.") }

    private func resume(_ c: CompteRendu, detaille: Bool) {
        titre("Résumé")
        if detaille, !c.sujets.isEmpty {
            for s in c.sujets {
                ligne(etiquettes.afficher(s.titre), .gras)
                ligne(etiquettes.afficher(s.texte))
            }
        } else {
            ligne(c.resume.isEmpty ? "Il n'y a pas assez de paroles pour un résumé." : etiquettes.afficher(c.resume))
        }
    }

    private func liste(_ nom: String, _ lignes: [Ligne], vide: String) {
        titre(nom)
        if lignes.isEmpty { ligne(vide) }
        for l in lignes { puce(etiquettes.afficher(l.texte), l.preuves, aVerifier: l.aVerifier) }
    }

    private func taches(_ c: CompteRendu) {
        titre("Tâches")
        if c.taches.isEmpty { ligne("Aucune tâche relevée.") }
        for t in c.taches {
            let qui = etiquettes.nom(t.responsable) ?? "responsable non précisé"
            puce("\(etiquettes.afficher(t.action)) : \(qui), \(t.echeance.map(etiquettes.afficher) ?? "date non précisée")", t.preuves, aVerifier: t.aVerifier)
        }
    }

    private func puce(_ texte: String, _ preuves: [Double], aVerifier: Bool) {
        let precisions = [preuves.first.map(Horaire.instant), aVerifier ? "à vérifier" : nil].compactMap(\.self)
        ligne("• " + texte + (precisions.isEmpty ? "" : " (\(precisions.joined(separator: ", ")))"))
    }

    // MARK: Transcription

    private func transcription() {
        titre("Transcription")
        guard let t = document.transcription else { return ligne("La transcription n'est pas disponible.") }
        ligne(TextesConformite.mentionDeTranscription, .mention)
        if t.visibles.isEmpty { ligne("Aucune parole reconnue dans cette réunion.") }
        for r in t.visibles {
            ligne("\(Horaire.instant(r.debut)) \(etiquettes.nom(r.voix))", .gras)
            ligne(etiquettes.afficher(r.texte))
        }
    }

    // MARK: Paragraphes

    private enum Style { case grandTitre, titre, gras, normal, mention }

    private func titre(_ t: String) { ligne(t, .titre) }

    private func ligne(_ contenu: String, _ style: Style = .normal) {
        let paragraphe = NSMutableParagraphStyle()
        paragraphe.paragraphSpacing = style == .gras ? 0 : 6
        paragraphe.paragraphSpacingBefore = style == .titre ? 12 : 0
        let taille: CGFloat = switch style {
        case .grandTitre: 18
        case .titre: 14
        case .mention: 10
        case .gras, .normal: 11
        }
        let trait: NSFontTraitMask = switch style {
        case .grandTitre, .titre, .gras: .boldFontMask
        case .mention: .italicFontMask
        case .normal: []
        }
        // La police du Mac n'existe pas ailleurs : un document ouvert sur un autre ordinateur changerait d'aspect.
        let police = NSFontManager.shared.font(withFamily: "Arial", traits: trait, weight: 5, size: taille) ?? .systemFont(ofSize: taille)
        texte.append(NSAttributedString(string: contenu + "\n", attributes: [.font: police, .paragraphStyle: paragraphe]))
    }
}
