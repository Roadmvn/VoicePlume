import AppKit
import Apparence
import Noyau
import SwiftUI
import UniformTypeIdentifiers

/// Ce que la personne choisit dans la fenêtre d'enregistrement.
@MainActor @Observable
package final class ChoixExport {
    package enum Partie: CaseIterable {
        case compteRendu, transcription, complet, taches

        var nom: String {
            switch self {
            case .compteRendu: "Compte rendu"
            case .taches: "Tâches seules"
            case .transcription: "Transcription"
            case .complet: "Compte rendu et transcription"
            }
        }
    }

    /// Seulement ce qui existe. Vide : rien à exporter.
    package let parties: [Partie]
    package var partie: Partie
    package var detaille: Bool

    package init(_ presence: Presence, partie: Partie? = nil, detaille: Bool = false) {
        let compteRendu = !presence.versions.isEmpty
        let existantes = Partie.allCases.filter {
            switch $0 {
            case .compteRendu, .taches: compteRendu
            case .transcription: presence.transcription
            case .complet: compteRendu && presence.transcription
            }
        }
        parties = existantes
        self.partie = partie.flatMap { existantes.contains($0) ? $0 : nil } ?? existantes.first ?? .compteRendu
        self.detaille = detaille
    }

    /// Ne jamais élargir le partage si la partie affichée disparaît avant le clic.
    package static func depuis(_ onglet: Onglet, dans lecture: Lecture) -> ChoixExport? {
        let partie: Partie
        switch onglet {
        case .resume: partie = .compteRendu
        case .taches: partie = .taches
        case .transcription: partie = .transcription
        case .notes: return nil
        }
        let choix = ChoixExport(lecture.presence, partie: partie, detaille: lecture.detaille)
        return choix.parties.contains(partie) ? choix : nil
    }

    var avecResume: Bool { partie == .compteRendu || partie == .complet }

    package var contenu: Contenu {
        switch partie {
        case .compteRendu: .compteRendu(detaille: detaille)
        case .taches: .taches
        case .transcription: .transcription
        case .complet: .complet(detaille: detaille)
        }
    }
}

@MainActor
package struct Export {
    /// Questions posées par macOS, à part pour essayer la suite des étapes sans fenêtre.
    @MainActor
    package struct Questions {
        let destination: (ChoixExport) async -> URL?
        let accepterLaSortie: () async -> Bool
        let choisirAilleurs: () async -> Bool

        package init(
            destination: @escaping (ChoixExport) async -> URL?, accepterLaSortie: @escaping () async -> Bool,
            choisirAilleurs: @escaping () async -> Bool
        ) {
            self.destination = destination
            self.accepterLaSortie = accepterLaSortie
            self.choisirAilleurs = choisirAilleurs
        }
    }

    private let lecture: Lecture

    package init(_ lecture: Lecture) { self.lecture = lecture }

    /// Vrai si le document est écrit.
    package func lancer(_ choix: ChoixExport, _ questions: Questions? = nil) async -> Bool {
        guard !choix.parties.isEmpty else { return false }
        let exportateur = lecture.contexte.exportateur
        let questions = questions ?? .duMac(nom: exportateur.nomDeFichier(lecture.reunion))
        while let url = await questions.destination(choix) {
            if exportateur.sortDuMac(url.deletingLastPathComponent()), !(await questions.accepterLaSortie()) { continue }
            do {
                try exportateur.word(lecture.document(), choix.contenu).write(to: url, options: .atomic)
                return true
            } catch {
                if !(await questions.choisirAilleurs()) { return false }
            }
        }
        return false
    }
}

extension Export.Questions {
    fileprivate static func duMac(nom: String) -> Self {
        let fenetre = NSApp.keyWindow
        return Self(
            destination: { choix in
                let panneau = NSSavePanel()
                panneau.nameFieldStringValue = nom
                panneau.allowedContentTypes = UTType(filenameExtension: "docx").map { [$0] } ?? []
                panneau.isExtensionHidden = false
                let options = NSHostingView(rootView: OptionsExport(choix: choix).racineDeFenetre())
                options.frame.size = options.fittingSize
                panneau.accessoryView = options
                let reponse = if let fenetre { await panneau.beginSheetModal(for: fenetre) } else { await panneau.begin() }
                return reponse == .OK ? panneau.url : nil
            },
            accepterLaSortie: { await !Self.demander(.sortieDuMac, fenetre) },
            choisirAilleurs: { await Self.demander(.exportRate, fenetre) })
    }

    /// Vrai pour le premier bouton, celui que la touche Retour choisit.
    private static func demander(_ alerte: AlerteExport, _ fenetre: NSWindow?) async -> Bool {
        let a = alerte.fenetre
        let reponse = if let fenetre { await a.beginSheetModal(for: fenetre) } else { a.runModal() }
        return reponse == .alertFirstButtonReturn
    }
}

package struct AlerteExport {
    let titre: String
    let phrase: String
    let boutons: [String]

    package static let sortieDuMac = AlerteExport(
        titre: "Le document va sortir de ce Mac", phrase: "Ce dossier est copié en ligne, partagé ou sur un disque externe.",
        boutons: ["Choisir un autre dossier", "Exporter quand même"])
    package static let exportRate = AlerteExport(
        titre: "Le document n'a pas été enregistré", phrase: "Choisissez un autre dossier ou libérez de la place.",
        boutons: ["Choisir un autre dossier", "Annuler"])

    @MainActor package var fenetre: NSAlert {
        let a = NSAlert()
        a.messageText = titre
        a.informativeText = phrase
        boutons.forEach { a.addButton(withTitle: $0) }
        return a
    }
}

/// Partie ajoutée sous la fenêtre d'enregistrement de macOS.
package struct OptionsExport: View {
    @Bindable private var choix: ChoixExport

    package init(choix: ChoixExport) { self.choix = choix }

    package var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text("Contenu").gridColumnAlignment(.trailing)
                MenuDeChoix("Contenu", $choix.partie, parmi: choix.parties, nom: \.nom).fixedSize()
            }
            // Toujours en place : la fenêtre de macOS ne change pas de hauteur.
            GridRow {
                Text("Résumé")
                Picker("Résumé", selection: $choix.detaille) {
                    Text("Court").tag(false)
                    Text("Détaillé").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .opacity(choix.avecResume ? 1 : 0)
            .disabled(!choix.avecResume)
            .accessibilityHidden(!choix.avecResume)
            Label("L’en-tête indique le titre, la date, la durée et les participants connus.", systemImage: "person.2")
                .font(Police.detail).foregroundStyle(Couleur.secondaire)
                .fixedSize(horizontal: false, vertical: true)
                .gridCellColumns(2)
            Label("Les notes privées sont exclues.", systemImage: "lock")
                .font(Police.detail).foregroundStyle(Couleur.secondaire)
                .gridCellColumns(2)
        }
        .padding(16)
        .frame(width: 380)
    }
}
