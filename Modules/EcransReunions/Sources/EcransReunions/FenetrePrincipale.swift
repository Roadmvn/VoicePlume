import AppKit
import Apparence
import Noyau
import SwiftUI

/// Liste des réunions à gauche, contenu à droite. `fiche` vient du module de la fiche.
public struct FenetrePrincipale<Fiche: View>: View {
    private let contexte: Contexte
    private let fiche: (UUID) -> Fiche
    @State private var question: Interrogation
    @State private var renommee: UUID?
    @State private var micro: EtatMicro
    /// Faux après un clic sur un résultat : la fiche s'affiche, le mot cherché reste dans le champ.
    @State private var resultatsOuverts = true

    public init(_ contexte: Contexte, @ViewBuilder fiche: @escaping (UUID) -> Fiche) {
        self.init(contexte, question: Interrogation(), renommee: nil, fiche: fiche)
    }

    package init(
        _ contexte: Contexte, question: Interrogation, renommee: UUID?, @ViewBuilder fiche: @escaping (UUID) -> Fiche
    ) {
        self.contexte = contexte
        self.fiche = fiche
        _question = State(initialValue: question)
        _renommee = State(initialValue: renommee)
        _micro = State(initialValue: contexte.autorisations.micro())
    }

    public var body: some View {
        Group {
            if contexte.aucuneReunion, contexte.seance.etat.libre {
                detail
            } else {
                NavigationSplitView {
                    Liste(
                        contexte: contexte,
                        enregistrable: enregistrable || (alerteDansLaPage && contexte.microAReautoriser(micro)),
                        renommee: $renommee
                    ) { id in
                        contexte.choisir(id)
                        resultatsOuverts = false
                    }
                    .frame(minWidth: 240)
                    .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 340)
                    .racineDeFenetre()
                } detail: { detail }
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .task { contexte.ouvrirCeQuiAttend() }
        .onChange(of: contexte.aiguillage.recherche) {
            resultatsOuverts = true
            question.arreter()
        }
        // Un onglet choisi dans les menus, une réunion choisie dans la barre de menus : même si c'est la même, la montrer.
        .onChange(of: contexte.aiguillage.appels) { resultatsOuverts = false }
        .onChange(of: contexte.atelier.etats) { avant, apres in annoncerLesComptesRendus(avant, apres) }
        // L'autorisation se donne dans les Réglages du Mac ou dans la fenêtre de mise en place : elle est relue au retour.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            micro = contexte.autorisations.micro()
        }
    }

    private var alerte: Alerte? {
        contexte.alertes(micro, affichee: resultats == nil ? contexte.aiguillage.reunion : nil).first
    }

    private var alerteDansLaPage: Bool {
        guard resultats == nil else { return false }
        switch contexte.droite {
        case .vide: return alerte == .autorisation
        case .rien: return alerte == .dossier
        case .avancement(_, let etat):
            return alerte == .disque && etat.activite == .arretee(.disquePlein)
        case .retrouvee: return alerte == .autorisation && contexte.microAReautoriser(micro)
        default: return false
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            if let alerte, !alerteDansLaPage {
                BandeauDeFenetre(alerte: alerte, principal: aucuneAutreAction) { contexte.reparer(alerte) }
            }
            contenu.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 540)
        .background(Couleur.page)
        .racineDeFenetre()
    }

    private var enregistrable: Bool { !contexte.alertes(micro).contains(where: \.empecheEnregistrer) }
    /// Sans réunion, le champ de recherche a disparu : plus rien ne pourrait fermer les résultats.
    private var recherche: String? { contexte.aucuneReunion ? nil : Mots.cherches(contexte.aiguillage.recherche) }
    private var resultats: String? { resultatsOuverts ? recherche : nil }

    /// Sans autre bouton utile à droite, celui du bandeau est l'action de l'écran.
    private var aucuneAutreAction: Bool {
        switch contexte.droite {
        case .rien, .aucuneSelection: resultats == nil
        case .vide: !enregistrable
        default: false
        }
    }

    @ViewBuilder private var contenu: some View {
        if let resultats {
            Resultats(contexte: contexte, question: question, texte: resultats) { trouvaille in
                contexte.ouvrir(trouvaille)
                resultatsOuverts = false
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let recherche {
                    Button("Revenir aux résultats pour «\u{A0}\(recherche)\u{A0}»", systemImage: "chevron.left") {
                        resultatsOuverts = true
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    Filet()
                }
                partieDroite.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private var partieDroite: some View {
        switch contexte.droite {
        case .rien:
            VStack(spacing: 16) {
                Image(systemName: "folder.badge.questionmark").font(.system(size: 36)).foregroundStyle(Couleur.secondaire)
                    .accessibilityHidden(true)
                Text("Dossier des réunions introuvable").font(Police.titrePartie).accessibilityAddTraits(.isHeader)
                Text(Alerte.dossier.phrase).foregroundStyle(Couleur.secondaire).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(Alerte.dossier.bouton) { contexte.reparer(.dossier) }.boutonPrincipal()
            }
            .frame(maxWidth: 410)
            .padding(24)
        case .vide: AucuneReunion(contexte: contexte, enregistrable: enregistrable, microBloque: alerte == .autorisation)
        case .aucuneSelection: AccueilReunions(contexte: contexte)
        case .abimee(let id): ReunionAbimee(contexte: contexte, id: id)
        case .enregistrement(let r): EnregistrementEnCours(reunion: r, captation: contexte.captation(r.id))
        case .retrouvee(let r):
            EnregistrementRetrouve(
                contexte: contexte, reunion: r, enregistrable: enregistrable, microBloque: contexte.microAReautoriser(micro))
        case .refusee(let r): RefusSansReponse(contexte: contexte, reunion: r)
        case .suppressionRefusee(let r): SuppressionRefusee(contexte: contexte, reunion: r)
        case .avancement(let r, let etat): Avancement(contexte: contexte, reunion: r, etat: etat).id(r.id)
        case .fiche(let id): fiche(id).id(id)
        }
    }

    private func annoncerLesComptesRendus(_ avant: [UUID: EtatPreparation], _ apres: [UUID: EtatPreparation]) {
        let prets = avant.filter { id, e in
            e.etape == .rediger && apres[id] == nil && contexte.catalogue.presences[id]?.versions.isEmpty == false
        }
        if !prets.isEmpty { AccessibilityNotification.Announcement("Compte rendu prêt").post() }
    }
}

/// Le bandeau commun, sur toute la largeur et aligné sur le texte de la page.
private struct BandeauDeFenetre: View {
    let alerte: Alerte
    let principal: Bool
    let action: () -> Void

    var body: some View {
        let bandeau = Bandeau(alerte.phrase, bouton: alerte.bouton, action: action)
        Group {
            if principal { bandeau.boutonPrincipal(alerte == .suppression ? Couleur.rouge : Couleur.action) } else { bandeau }
        }
        .padding(.horizontal, 14)
        .background(Couleur.panneau)
        Filet()
    }
}

struct Filet: View {
    @Environment(\.colorSchemeContrast) private var contraste

    var body: some View {
        Rectangle().fill(contraste == .increased ? Couleur.secondaire : Couleur.filet).frame(height: 1).accessibilityHidden(true)
    }
}
