import AppKit
import Apparence
import Noyau
import SwiftUI

/// Ce que l'application sait d'elle-même et de son Mac.
package struct Installation: Sendable {
    let machine: Machine
    let version: String
    /// Absents tant que le fichier n'est pas livré : leur bouton ne s'affiche pas.
    let notice: String?
    let licences: String?

    package init(machine: Machine, version: String, notice: String?, licences: String?) {
        self.machine = machine
        self.version = version
        self.notice = notice
        self.licences = licences
    }

    static var actuelle: Installation {
        func texte(_ nom: String) -> String? {
            Bundle.main.url(forResource: nom, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        return Installation(
            machine: .actuelle, version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            notice: texte("Notice"), licences: texte("Licences"))
    }
}

/// Fenêtre des réglages, ouverte par Commande et virgule.
public struct EcranReglages: View {
    private let contexte: Contexte

    public init(_ contexte: Contexte) { self.contexte = contexte }

    public var body: some View {
        let installation = Installation.actuelle
        TabView {
            ForEach(PageDeReglages.Onglet.allCases, id: \.self) { onglet in
                Tab(onglet.titre, systemImage: onglet.image) { PageDeReglages(contexte, installation, onglet) }
            }
        }
        .racineDeFenetre()
    }
}

/// Contenu d'un onglet, à sa hauteur naturelle.
package struct PageDeReglages: View {
    package enum Onglet: CaseIterable {
        case general, vocabulaire, autorisations, confidentialite, aPropos

        var titre: String {
            switch self {
            case .general: "Général"
            case .vocabulaire: "Vocabulaire"
            case .autorisations: "Autorisations"
            case .confidentialite: "Confidentialité"
            case .aPropos: "À propos"
            }
        }

        var image: String {
            switch self {
            case .general: "gearshape"
            case .vocabulaire: "character.book.closed"
            case .autorisations: "mic"
            case .confidentialite: "lock"
            case .aPropos: "info.circle"
            }
        }
    }

    private let contexte: Contexte
    private let installation: Installation
    private let onglet: Onglet
    private let copie: Bool
    @State private var ouverture: Ouverture
    @State private var essai: EssaiDuSon

    /// Les trois derniers : ce qu'une personne a déjà fait dans la page, pour dessiner cet état.
    package init(
        _ contexte: Contexte, _ installation: Installation, _ onglet: Onglet, ouverture: Ouverture = Ouverture(),
        essai: EssaiDuSon = EssaiDuSon(), copie: Bool = false
    ) {
        self.contexte = contexte
        self.installation = installation
        self.onglet = onglet
        self.copie = copie
        _ouverture = State(initialValue: ouverture)
        _essai = State(initialValue: essai)
    }

    package var body: some View {
        Group {
            switch onglet {
            case .general: OngletGeneral(contexte: contexte, machine: installation.machine, ouverture: ouverture)
            case .vocabulaire: OngletVocabulaire(contexte)
            case .autorisations: OngletAutorisations(contexte, essai)
            case .confidentialite: OngletConfidentialite(contexte: contexte, notice: installation.notice, copie: copie)
            case .aPropos: OngletAPropos(usage: contexte.usage, installation: installation)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 560, alignment: .topLeading)
        .background(Couleur.page)
    }
}

// MARK: Général

/// Ouverture avec la session. macOS peut refuser : la case montre ce qui est vraiment réglé.
@MainActor @Observable
package final class Ouverture {
    private(set) var active = false
    private(set) var refusee = false

    package init() {}

    func lire(_ gestes: any GestesSysteme) { (active, refusee) = (gestes.ouvreALaSession, false) }

    package func regler(_ voulue: Bool, _ gestes: any GestesSysteme) {
        refusee = (try? gestes.ouvrirALaSession(voulue)) == nil
        active = gestes.ouvreALaSession
    }
}

/// Un micro renommé garde son identifiant : c'est bien celui qui est choisi. Débranché, il reste dans la liste et le dit.
struct ListeDesMicros {
    let choisi: Micro?
    let proposes: [Micro?]
    private let branches: [Micro]

    /// Ce que fait l'enregistreur de ce choix.
    var effet: String {
        choisi == nil
            ? "Automatique : celui du Mac, ou celui de votre réunion à distance." : "S'il n'est pas branché, celui du Mac."
    }

    init(_ branches: [Micro], garde: Micro?) {
        self.branches = branches
        let choisi = branches.first { $0.id == garde?.id } ?? garde
        self.choisi = choisi
        proposes = [nil] + branches + [choisi].filter { $0.map(branches.contains) == false }
    }

    func nom(_ micro: Micro?) -> String {
        guard let micro else { return "Automatique" }
        return branches.contains(micro) ? micro.nom : "\(micro.nom) (débranché)"
    }
}

private struct OngletGeneral: View {
    let contexte: Contexte
    let machine: Machine
    let ouverture: Ouverture
    @State private var nom = ""
    @State private var micros: [Micro] = []
    @FocusState private var nomActif: Bool

    var body: some View {
        @Bindable var catalogue = contexte.catalogue
        VStack(alignment: .leading, spacing: 18) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    Text("Votre nom dans les comptes rendus")
                    TextField("Votre nom dans les comptes rendus", text: $nom, prompt: Text("Prénom et nom"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .focused($nomActif)
                        .onSubmit(enregistrerLeNom)
                        .onChange(of: nomActif) { if !nomActif { enregistrerLeNom() } }
                }
                GridRow {
                    Text("Micro")
                    VStack(alignment: .leading, spacing: 6) {
                        let liste = ListeDesMicros(micros, garde: contexte.catalogue.reglages.micro)
                        MenuDeChoix(
                            "Micro", Binding { liste.choisi } set: { m in contexte.catalogue.regler { $0.micro = m } },
                            parmi: liste.proposes, nom: liste.nom)
                        Text(liste.effet).font(Police.detail).foregroundStyle(Couleur.secondaire)
                    }
                }
            }
            Filet()
            VStack(alignment: .leading, spacing: 6) {
                Toggle(
                    "Ouvrir \(Emplacements.nomAffiche) quand j'ouvre ma session",
                    isOn: Binding { ouverture.active } set: { ouverture.regler($0, contexte.gestes) })
                if !ouverture.active {
                    Text(TextesConformite.sansOuverture).font(Police.detail).foregroundStyle(Couleur.secondaire)
                }
                if ouverture.refusee {
                    Avertissement(
                        "Votre Mac a refusé ce changement. Réessayez depuis Réglages Système, puis Général, puis Ouverture.")
                }
                Toggle("Proposer d'enregistrer quand une réunion à distance commence", isOn: $catalogue.propose)
            }
            .toggleStyle(CaseACocher())
            if machine.juste {
                Filet()
                Text(
                    "Mémoire de ce Mac : \(machine.memoireGo) Go. Fermez les applications inutiles pendant la préparation "
                        + "d'un compte rendu.")
                    .foregroundStyle(Couleur.secondaire)
            }
        }
        // macOS garde cette fenêtre en mémoire une fois fermée : elle doit relire ce qui a changé entre-temps.
        .onAppear {
            nom = contexte.catalogue.reglages.nom
            micros = contexte.enregistreur.micros()
            ouverture.lire(contexte.gestes)
        }
        // Un micro branché pendant que la page est ouverte apparaît sans rien faire.
        .task { while (try? await Task.sleep(for: .seconds(2))) != nil { micros = contexte.enregistreur.micros() } }
        .onDisappear(perform: enregistrerLeNom)
    }

    private func enregistrerLeNom() {
        let net = nom.trimmingCharacters(in: .whitespacesAndNewlines)
        if net != contexte.catalogue.reglages.nom { contexte.catalogue.regler { $0.nom = net } }
    }
}

extension Catalogue {
    /// L'application propose d'enregistrer une réunion à distance qui commence. Non, tant que la personne ne l'a pas demandé.
    var propose: Bool {
        get { reglages.proposerADistance == true }
        set { regler { $0.proposerADistance = newValue } }
    }
}

/// Même dessin que les boutons. Celle de macOS grise dans une fenêtre inactive et prend la couleur choisie dans le Mac.
private struct CaseACocher: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                Coche(cochee: configuration.isOn)
                configuration.label
            }
            .frame(minHeight: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
        }
    }

    private struct Coche: View {
        let cochee: Bool
        @Environment(\.colorSchemeContrast) private var contraste

        var body: some View {
            let forme = RoundedRectangle(cornerRadius: 4)
            forme.fill(cochee ? Couleur.action : Couleur.page)
                .overlay {
                    if cochee {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Couleur.surBouton)
                    } else {
                        // Sans texte dedans, le bord fin des boutons ne se verrait pas assez.
                        forme.strokeBorder(Couleur.secondaire.opacity(contraste == .increased ? 1 : 0.6))
                    }
                }
                .frame(width: 16, height: 16)
        }
    }
}

// MARK: Autorisations

/// Essai du son du Mac. Le résultat est gardé : macOS ne dit pas si l'accès est refusé.
@MainActor @Observable
package final class EssaiDuSon {
    private(set) var enCours = false

    package init() {}

    package func lancer(_ contexte: Contexte) async {
        guard !enCours, contexte.seance.etat.libre else { return }
        enCours = true
        defer { enCours = false }
        let recu = await contexte.autorisations.essayerVisio { _ in }
        guard !Task.isCancelled, contexte.seance.etat.libre else { return }
        contexte.catalogue.noterLEssai(recu: recu)
    }

    static func phrase(_ essai: Reglages.EssaiVisio?) -> String {
        guard let essai else { return "Son du Mac : jamais vérifié" }
        guard essai.aJour else { return "Son du Mac : à vérifier de nouveau après une mise à jour" }
        return essai.recu
            ? "Son du Mac : reçu à la dernière vérification, le \(Horaire.moment(essai.date))"
            : "Son du Mac : non reçu à la dernière vérification"
    }
}

/// Signe devant une autorisation.
enum Voyant: String {
    case bon = "checkmark.circle.fill"
    case defaut = "exclamationmark.triangle"
    case neutre = "circle"

    /// Jamais vérifié n'est pas un défaut : sans réunion à distance, le micro suffit.
    @MainActor
    init(sonDuMac catalogue: Catalogue) {
        self = catalogue.reglages.essaiVisio == nil ? .neutre : catalogue.sonDuMacRecu ? .bon : .defaut
    }

    var couleur: Color {
        switch self {
        case .bon: Couleur.action
        case .defaut: Couleur.ambre
        case .neutre: Couleur.secondaire
        }
    }
}

private struct OngletAutorisations: View {
    private static let rouvrir = "Si votre Mac propose Quitter et rouvrir, acceptez."

    let contexte: Contexte
    let essai: EssaiDuSon
    @State private var micro: EtatMicro

    init(_ contexte: Contexte, _ essai: EssaiDuSon) {
        self.contexte = contexte
        self.essai = essai
        _micro = State(initialValue: contexte.autorisations.micro())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) { partieMicro }
            Filet()
            VStack(alignment: .leading, spacing: 10) { partieSonDuMac }
        }
        // L'autorisation se donne dans les Réglages du Mac ou dans la fenêtre de mise en place : elle est relue au retour.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            micro = contexte.autorisations.micro()
        }
    }

    @ViewBuilder private var partieMicro: some View {
        switch micro {
        case .autorise: etat("Micro : autorisé", .bon)
        case .absent:
            etat("Micro : aucun micro trouvé", .defaut)
            explication("Branchez un micro.")
        case .jamaisDemande:
            etat("Micro : pas encore demandé", .defaut)
            Button("Demander l'accès au micro") { Task { micro = await contexte.autorisations.demanderMicro() } }
        case .refuse:
            etat("Micro : bloqué", .defaut)
            explication(
                "Ouvrez Réglages Système, puis Confidentialité et sécurité, puis Micro, et activez \(Emplacements.nomAffiche). "
                    + Self.rouvrir)
            Button("Ouvrir Réglages Système") { contexte.gestes.ouvrirReglagesDuMac(.micro) }
        }
    }

    @ViewBuilder private var partieSonDuMac: some View {
        if essai.enCours {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("Un instant, VoicePlume vérifie le son du Mac…")
            }
            .frame(minHeight: 28)
        } else {
            let dernier = contexte.catalogue.reglages.essaiVisio
            etat(EssaiDuSon.phrase(dernier), Voyant(sonDuMac: contexte.catalogue))
            explication("Sert à enregistrer les participants à distance.")
            if dernier?.recu == false {
                explication(
                    "Si l’accès est bloqué, ouvrez Réglages Système, puis Confidentialité et sécurité, puis Enregistrement "
                        + "de l’écran et des sons du système. Activez \(Emplacements.nomAffiche) dans la liste "
                        + "Enregistrement des sons du système uniquement. " + Self.rouvrir)
            }
            if contexte.seance.etat.libre {
                HStack(spacing: 8) {
                    Button("Vérifier le son du Mac") { Task { await essai.lancer(contexte) } }
                    if dernier?.recu == false {
                        Button("Ouvrir Réglages Système") { contexte.gestes.ouvrirReglagesDuMac(.sonVisio) }
                    }
                }
            } else {
                explication("La vérification sera possible après l'enregistrement en cours.")
            }
        }
    }

    private func etat(_ texte: String, _ voyant: Voyant) -> some View {
        Label {
            Text(texte)
        } icon: {
            Image(systemName: voyant.rawValue).foregroundStyle(voyant.couleur)
        }
        .font(Police.controle.weight(.medium))
    }

    private func explication(_ texte: String) -> some View {
        Text(texte).foregroundStyle(Couleur.secondaire).textSelection(.enabled)
    }
}

// MARK: Confidentialité

/// Chaque phrase correspond à ce que fait le code de suppression.
enum Garanties {
    static func phrases(_ conformite: Conformite?) -> [String] {
        var phrases = [
            TextesConformite.promesse,
            TextesConformite.limite,
            "Le son est supprimé quand vous avez relu le compte rendu, au plus tard \(Seuils.joursSon) jours après la réunion. "
                + "Une copie technique peut rester jusqu'à 24 heures sur ce Mac.",
            "Les extraits de voix sont supprimés quand les noms sont enregistrés, au plus tard après \(Seuils.joursSon) jours.",
            TextesConformite.applicationFermee,
            "Aucune voix n'est reconnue d'une réunion à l'autre.",
        ]
        if let c = conformite {
            phrases.append(
                "La transcription est gardée \(c.joursTranscription) jours. Le compte rendu, les participants et vos notes "
                    + "sont gardés \(c.joursReunion) jours.")
        } else {
            phrases.append(TextesConformite.conservationLocale)
        }
        return phrases
    }
}

private struct OngletConfidentialite: View {
    let contexte: Contexte
    let notice: String?
    @State var copie: Bool
    @State private var lecture = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Garanties.phrases(contexte.conformite), id: \.self) { Text($0).textSelection(.enabled) }
            }
            if contexte.usage == .essai { Avertissement(TextesConformite.miseAuPoint) }
            if contexte.usage == .personnel { Label(TextesConformite.personnel, systemImage: "lock") }
            Filet()
            HStack(spacing: 8) {
                boutonDeCopie
                if notice != nil { Button("Lire la notice") { lecture = true } }
            }
        }
        .task(id: copie) {
            guard copie, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            copie = false
        }
        .sheet(isPresented: $lecture) { TexteLong(titre: "Notice", texte: notice ?? "") }
    }

    /// Les deux textes tiennent la même place : le bouton voisin ne bouge pas quand la copie est faite.
    private var boutonDeCopie: some View {
        let (avant, apres) = ("Copier le message pour les participants", "Message copié")
        return Button {
            contexte.exportateur.copier(texte: TextesConformite.messageAuxParticipants(contexte.conformite))
            copie = true
            AccessibilityNotification.Announcement(apres).post()
        } label: {
            ZStack {
                Text(avant).opacity(copie ? 0 : 1)
                Text(apres).opacity(copie ? 1 : 0)
            }
        }
        .accessibilityLabel(copie ? apres : avant)
    }
}

// MARK: À propos

private struct OngletAPropos: View {
    let usage: ProfilLivraison
    let installation: Installation
    @State private var lecture = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Emplacements.nomAffiche).font(Police.titreReunion)
                if !installation.version.isEmpty { Text("Version \(installation.version)").foregroundStyle(Couleur.secondaire) }
            }
            switch usage {
            case .organisation(let conformite):
                Text("Règles de confidentialité de l’organisation, version \(conformite.version).")
            case .personnel:
                Label(TextesConformite.personnel, systemImage: "lock")
                Text("Cette version est réservée aux réunions personnelles, avec l’accord de chaque participant.")
            case .essai:
                Avertissement(TextesConformite.miseAuPoint)
            }
            if installation.licences != nil { Button("Licences des composants réutilisés") { lecture = true } }
        }
        .sheet(isPresented: $lecture) {
            TexteLong(titre: "Licences des composants réutilisés", texte: installation.licences ?? "")
        }
    }
}

/// Texte livré avec l'application, sans lien cliquable. Même habillage que la notice de la mise en place.
package struct TexteLong: View {
    let titre: String
    let texte: String
    @Environment(\.dismiss) private var fermer

    package init(titre: String, texte: String) {
        self.titre = titre
        self.texte = texte
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitreDEtat(titre).padding(20)
            Filet()
            ScrollView {
                Text(verbatim: texte).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            Filet()
            HStack {
                Spacer()
                Button("Fermer") { fermer() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 440)
        .background(Couleur.page)
        .racineDeFenetre()
    }
}
