import Apparence
import AppKit
import Noyau
import SwiftUI

/// Le panneau à montrer, déduit de la séance. `nil` = aucun.
package enum Panneau: Equatable {
    /// `apres` : ce qui restait à dire de l'enregistrement précédent, et que cette proposition cache.
    case proposition(apres: SeanceLocale.Suite?)
    case rappel
    case petiteFenetre(UUID)
    case fin(CauseArret)
    case refus(UUID)
    case suite(SeanceLocale.Suite)

    @MainActor package init?(_ seance: SeanceLocale) {
        switch seance.etat {
        case .proposee: self = .proposition(apres: seance.suite)
        // Le rappel reste jusqu'au premier son écrit : c'est lui qui dit « Démarrage… ».
        case .rappel, .demarrage: self = .rappel
        case .enregistre(let id): self = .petiteFenetre(id)
        case .arretPropose(_, let cause): self = .fin(cause)
        case .refus(let id): self = .refus(id)
        case .repos:
            guard let suite = seance.suite else { return nil }
            self = .suite(suite)
        }
    }

    /// Dit par VoiceOver quand le panneau s'ouvre de lui-même.
    package var annonce: String? {
        switch self {
        case .proposition(let apres):
            [apres?.rappel, "Une réunion à distance a commencé. Voulez-vous l'enregistrer ?"].compactMap(\.self).joined(separator: " ")
        case .petiteFenetre: "Enregistrement en cours"
        case .fin(.visioTerminee): "La réunion à distance semble terminée. L'enregistrement continue."
        case .fin(.silence): "L'application n'entend plus personne. L'enregistrement continue."
        case .fin(.autreVisio): "Une autre réunion à distance a commencé. Avez-vous prévenu tout le monde ?"
        case .fin(.visioReprise): "La réunion à distance a repris. Est-ce la même réunion ?"
        case .fin(.clic): "La réunion est finie ? L'enregistrement continue."
        case .refus: "Enregistrement arrêté. Voulez-vous aussi supprimer ce qui a été enregistré ?"
        case .suite(let suite): [suite.titre, suite.question].compactMap(\.self).joined(separator: ". ")
        case .rappel: nil
        }
    }
}

/// Contenu d'un panneau, avec son fond. Jamais plus haut que l'écran : voir `Defilant`.
package struct VueDePanneau: View {
    let contexte: Contexte
    let seance: SeanceLocale
    let panneau: Panneau
    let hauteurMaximale: CGFloat

    package init(_ contexte: Contexte, _ seance: SeanceLocale, _ panneau: Panneau, hauteurMaximale: CGFloat = .infinity) {
        self.contexte = contexte
        self.seance = seance
        self.panneau = panneau
        self.hauteurMaximale = hauteurMaximale
    }

    package var body: some View {
        Plafond(hauteur: hauteurMaximale) { VStack(spacing: 0) { contenu } }
            .racineDeFenetre()
            .background(Couleur.panneau, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Couleur.filet).allowsHitTesting(false) }
    }

    @ViewBuilder private var contenu: some View {
        switch panneau {
        case .proposition(let apres): Proposition(contexte: contexte, seance: seance, apres: apres)
        case .rappel: PanneauDuRappel(contexte: contexte, seance: seance)
        case .petiteFenetre(let id): PetiteFenetre(contexte: contexte, seance: seance, reunion: id)
        case .fin(let cause): QuestionDeFin(contexte: contexte, seance: seance, cause: cause)
        case .refus(let id): QuestionApresRefus(contexte: contexte, seance: seance, reunion: id)
        case .suite(let suite): SuiteDeLArret(contexte: contexte, seance: seance, suite: suite)
        }
    }
}

/// La taille naturelle du contenu, sans dépasser `hauteur`.
private struct Plafond: Layout {
    let hauteur: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let naturelle = subviews[0].sizeThatFits(.unspecified)
        return CGSize(width: naturelle.width, height: min(naturelle.height, hauteur))
    }

    func placeSubviews(in cadre: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // Sans limite tant que tout tient : un arrondi ne doit pas faire passer au défilement, qui viderait les champs.
        let depasse = subviews[0].sizeThatFits(.unspecified).height > hauteur
        subviews[0].place(at: cadre.origin, proposal: depasse ? ProposedViewSize(width: nil, height: hauteur) : .unspecified)
    }
}

/// Fenêtre sans barre de titre, au-dessus d'une visio même en plein écran, qui accepte le clavier sans prendre la place
/// de l'application au premier plan.
package class FenetreFlottante: NSPanel {
    package init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        (isOpaque, backgroundColor, hasShadow) = (false, .clear, true)
    }

    // Une fenêtre sans barre de titre refuse le clavier par défaut : les notes et la touche Échap en dépendent.
    package override var canBecomeKey: Bool { true }

    /// Garde le coin du haut quand le contenu change de hauteur, sans jamais sortir de l'écran.
    package static func cadre(_ taille: CGSize, depuis ancien: CGRect, dans ecran: CGRect) -> CGRect {
        let x = min(max(ancien.maxX - taille.width, ecran.minX), ecran.maxX - taille.width)
        let y = max(min(ancien.maxY, ecran.maxY) - taille.height, ecran.minY)
        return CGRect(x: x, y: y, width: taille.width, height: taille.height)
    }
}

/// Montre et cache les panneaux au fil de la séance. À garder en vie aussi longtemps que l'application.
@MainActor
public final class PanneauxDeSeance {
    private static let marge = 12.0

    private let contexte: Contexte
    private var visible: Panneau?
    /// Celle qui est à l'écran, déjà dite par VoiceOver.
    private var alerte: Alerte?
    /// En haut à droite, là où la personne l'a laissé.
    private let etroit: FenetreFlottante
    /// Au centre, pour le rappel.
    private let centre: FenetreFlottante
    private let annoncer: (String) -> Void

    public convenience init(_ contexte: Contexte) {
        self.init(contexte, etroit: FenetreFlottante(), centre: FenetreFlottante()) { AccessibilityNotification.Announcement($0).post() }
    }

    /// Les essais donnent des fenêtres qui ne viennent jamais à l'écran, et écoutent les annonces.
    init(_ contexte: Contexte, etroit: FenetreFlottante, centre: FenetreFlottante, annoncer: @escaping (String) -> Void) {
        self.annoncer = annoncer
        self.contexte = contexte
        self.etroit = etroit
        self.centre = centre
        if let seance = contexte.seanceLocale { suivre(seance) }
    }

    private func suivre(_ seance: SeanceLocale) {
        let (voulu, nouvelle) = withObservationTracking {
            (Panneau(seance), seance.enCours == nil ? nil : seance.alerte)
        } onChange: { [weak self] in
            Task { @MainActor in self?.suivre(seance) }
        }
        if voulu != visible { montrer(voulu, seance) }
        // Dans la petite fenêtre comme sous une question, et après le nom d'un panneau qui s'ouvre.
        if let nouvelle, nouvelle != alerte { annoncer(nouvelle.phrase) }
        alerte = nouvelle
    }

    private func montrer(_ voulu: Panneau?, _ seance: SeanceLocale) {
        let ancien = visible
        visible = voulu
        let fenetre = voulu == .rappel ? centre : etroit
        for autre in [etroit, centre] where autre !== fenetre || voulu == nil {
            autre.orderOut(nil)
            autre.contentView = nil
        }
        guard let voulu else { return }
        let vue = VueDePanneau(contexte, seance, voulu, hauteurMaximale: ecran(fenetre)?.height ?? .infinity)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self, weak fenetre] taille in
                if let self, let fenetre { placer(fenetre, taille) }
            }
        let hote = NSHostingView(rootView: vue)
        let taille = hote.fittingSize
        // La taille suit le contenu par `placer`, qui garde le coin du haut en place.
        hote.sizingOptions = []
        fenetre.contentView = hote
        if fenetre.isVisible { placer(fenetre, taille) } else { poser(fenetre, taille) }
        if voulu.appelleLeClavier(apres: ancien) { fenetre.makeKeyAndOrderFront(nil) } else { fenetre.orderFrontRegardless() }
        if let annonce = voulu.annonce, ancien?.annonce != annonce, !voulu.suitUnClicSurArreter(ancien) { annoncer(annonce) }
    }

    /// Le rappel s'ouvre sur l'écran où la personne travaille, la petite fenêtre sur celui où elle l'a laissée.
    private func ecran(_ fenetre: FenetreFlottante) -> CGRect? {
        let actuel = fenetre === centre && !fenetre.isVisible ? nil : fenetre.screen
        return (actuel ?? NSScreen.main)?.visibleFrame
    }

    private func poser(_ fenetre: FenetreFlottante, _ taille: CGSize) {
        guard let ecran = NSScreen.main?.visibleFrame else { return }
        if fenetre === centre {
            fenetre.setFrame(
                CGRect(x: ecran.midX - taille.width / 2, y: ecran.midY - taille.height / 2, width: taille.width, height: taille.height),
                display: true)
        } else {
            let nom = "PanneauDeSeance"
            if fenetre.frameAutosaveName.isEmpty {
                let deja = fenetre.setFrameUsingName(nom)
                fenetre.setFrameAutosaveName(nom)
                if !deja {
                    fenetre.setFrame(ecran.insetBy(dx: Self.marge, dy: Self.marge), display: false)
                }
            }
            placer(fenetre, taille)
        }
    }

    private func placer(_ fenetre: FenetreFlottante, _ taille: CGSize) {
        guard let ecran = ecran(fenetre) else { return }
        // Même à taille égale : l'écran où la personne l'avait laissé a pu être débranché.
        let cadre = FenetreFlottante.cadre(taille, depuis: fenetre.frame, dans: ecran)
        if cadre != fenetre.frame { fenetre.setFrame(cadre, display: true) }
    }
}

extension Panneau {
    /// Faux quand la question d'« Arrêter » revient d'elle-même après une autre réunion : la personne ne l'attend pas.
    fileprivate func suitUnClicSurArreter(_ ancien: Panneau?) -> Bool { self == .fin(.clic) && ancien != .fin(.autreVisio) }

    /// Seulement après un clic de la personne. Une proposition ne prend jamais le clavier pendant qu'elle écrit ailleurs.
    fileprivate func appelleLeClavier(apres ancien: Panneau?) -> Bool {
        switch self {
        case .rappel, .refus: true
        // Revenue d'elle-même, elle prendrait une frappe destinée à l'appel.
        case .fin: suitUnClicSurArreter(ancien)
        case .proposition, .petiteFenetre, .suite: false
        }
    }
}
