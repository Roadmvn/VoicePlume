import AppKit
import Apparence
import Doublures
import EcransReunions
import Noyau
import SwiftUI

/// Jamais montrée : elle répond « active » pour que les contrôles soient dessinés comme au premier plan.
private final class FenetreActive: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

@main
@MainActor
enum Rendu {
    static let dossier = URL(filePath: CommandLine.arguments.dropFirst().first ?? "images", directoryHint: .isDirectory)
    /// Second argument : ne dessine que les images dont le nom commence ainsi.
    static let filtre = CommandLine.arguments.dropFirst(2).first ?? ""

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        for creer in principales {
            for taille in [CGSize(width: 1100, height: 720), CGSize(width: 900, height: 600)] {
                try deuxFois { mode in
                    let cas = creer()
                    let nom = "\(cas.nom)-\(Int(taille.width))-\(mode)"
                    guard nom.hasPrefix(filtre) else { return nil }
                    return (AnyView(fenetre(cas)), taille, nom, { cas.ensuite(cas.contexte) })
                }
            }
        }
        for (nom, creer) in panneaux {
            try deuxFois { mode in
                "\(nom)-\(mode)".hasPrefix(filtre) ? (AnyView(creer()), nil, "\(nom)-\(mode)", {}) : nil
            }
        }
        print("fenêtres visibles :", NSApp.windows.filter(\.isVisible).count)
    }

    static func fenetre(_ cas: Cas) -> some View {
        if let q = cas.poser { cas.question.poser(q, cas.contexte) }
        return FenetrePrincipale(cas.contexte, question: cas.question, renommee: cas.renommee) {
            FicheTemoin(contexte: cas.contexte, id: $0)
        }
    }

    private static func deuxFois(_ creer: (String) -> (AnyView, CGSize?, String, () -> Void)?) throws {
        for (mode, apparence) in [("clair", NSAppearance.Name.aqua), ("sombre", .darkAqua)] {
            if let (vue, taille, nom, ensuite) = creer(mode) {
                try dessiner(vue, taille, nom, NSAppearance(named: apparence)!, ensuite)
            }
        }
    }

    private static func dessiner(
        _ vue: AnyView, _ taille: CGSize?, _ nom: String, _ apparence: NSAppearance, _ ensuite: () -> Void
    ) throws {
        let hote = NSHostingView(rootView: vue)
        var t = taille ?? hote.fittingSize
        // Sinon le contenu agrandit la fenêtre et l'image est coupée.
        if taille != nil { hote.sizingOptions = [] }
        let fenetre = FenetreActive(
            contentRect: CGRect(origin: .zero, size: t), styleMask: [.titled], backing: .buffered, defer: false)
        fenetre.isReleasedWhenClosed = false
        fenetre.appearance = apparence
        fenetre.contentView = hote
        fenetre.setContentSize(t)
        hote.layoutSubtreeIfNeeded()
        // Une fenêtre à deux colonnes étend son contenu sous la barre de titre : la taille visée est celle de l'ensemble.
        RunLoop.main.run(until: .now + 0.1)
        fenetre.setContentSize(t)
        ensuite()
        // Laisse finir la recherche, qui attend une pause dans la frappe.
        RunLoop.main.run(until: .now + 0.7)
        // Un message a pu s'ajouter dans la page.
        if taille == nil {
            t = hote.fittingSize
            fenetre.setContentSize(t)
            RunLoop.main.run(until: .now + 0.2)
        }
        hote.layoutSubtreeIfNeeded()
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(t.width * 2), pixelsHigh: Int(t.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        image.size = t
        apparence.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            NSColor(Couleur.page).setFill()
            CGRect(origin: .zero, size: t).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        hote.cacheDisplay(in: hote.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: dossier.appending(path: "\(nom).png"))
        print(nom, Int(hote.bounds.width), "x", Int(hote.bounds.height))
        fenetre.contentView = nil
    }

    // MARK: Fenêtre principale

    private typealias F = Fictives

    private static func preparation(
        _ nom: String, _ etape: EtapePreparation, _ activite: EtatPreparation.Activite, seance: EtatSeance = .repos,
        regler: @escaping (FauxAtelier, Catalogue) -> Void = { _, _ in }
    ) -> () -> Cas {
        {
            let r = F.reunion(nil, F.date(0, 14, 5), minutes: 48, reglee: false)
            let texte = etape.rawValue > EtapePreparation.separer.rawValue
            return Cas(nom: nom, contexte: F.contexte(
                F.contenu(r, texte: texte, redige: false, son: true), etat: EtatPreparation(etape: etape, activite: activite),
                seance: seance, regler: regler))
        }
    }

    /// Une réunion prête, ouverte à droite.
    private static func prete(_ nom: String, _ regler: @escaping (Catalogue) -> Void) -> () -> Cas {
        {
            let r = F.reunion("Ouverture de l'espace client", F.date(0, 14, 5), minutes: 8)
            return Cas(nom: nom, contexte: F.contexte(F.contenu(r)) { _, catalogue in regler(catalogue) })
        }
    }

    private static func recherche(_ nom: String, _ texte: String, _ service: any Recherche, attente: Attente? = nil) -> () -> Cas {
        {
            let c = F.contexte(recherche: service) { atelier, _ in atelier.attenteQuestion = attente }
            c.aiguillage.recherche = texte
            return Cas(nom: nom, contexte: c)
        }
    }

    private static func question(_ nom: String, _ suite: AtelierQuiRepond.Suite, attente: Attente? = nil) -> () -> Cas {
        {
            let base = F.contexte()
            let c = Contexte.exemple(atelier: AtelierQuiRepond(suite, attente: attente), rangement: base.rangement)
            c.aiguillage.recherche = "Quand ouvre l'espace client de Tilverne ?"
            return Cas(nom: nom, contexte: c, poser: c.aiguillage.recherche)
        }
    }

    private static var trouvailles: [Trouvaille] {
        let ids = F.anciennes.map(\.reunion.id)
        return [
            Trouvaille(
                reunion: ids[0], partie: .transcription, instant: 192, personne: "Sophie",
                extrait: "On a reçu le devis de Tilverne hier soir, il est un peu au-dessus de ce qu'on avait prévu."),
            Trouvaille(
                reunion: ids[0], partie: .transcription, instant: 230, personne: "Karim",
                extrait: "Si on garde ce devis, il faut décaler la campagne à janvier."),
            Trouvaille(reunion: ids[0], partie: .compteRendu, extrait: "Le devis de Tilverne est à renégocier avant la fin du mois."),
            Trouvaille(reunion: ids[0], partie: .notes, extrait: "Demander à Karine le devis de l'an dernier."),
            Trouvaille(
                reunion: ids[0], partie: .transcription, instant: 1410, personne: "Antoine", extrait: "Je m'occupe du devis."),
            Trouvaille(reunion: ids[1], partie: .titre, extrait: F.anciennes[1].reunion.titre + ", devis"),
            Trouvaille(
                reunion: ids[2], partie: .transcription, instant: 3734, personne: "Karine",
                extrait: "Les trois devis sont dans le dossier partagé."),
        ]
    }

    static let principales: [() -> Cas] = [
        { Cas(nom: "06-vide-personnel", contexte: F.contexte(autres: [], essai: nil, usage: .personnel)) },
        { Cas(nom: "06-liste-personnel", contexte: F.contexte(usage: .personnel)) },
        { Cas(nom: "06-liste-vide", contexte: F.contexte(autres: [])) },
        { Cas(nom: "06-liste-vide-autorisation", contexte: F.contexte(autres: [], micro: .refuse, essai: nil)) },
        { Cas(nom: "06-aucune-selection", contexte: F.contexte()) },
        {
            let r = F.reunion("Ouverture de l'espace client", F.date(0, 14, 5), minutes: 8, reglee: false)
            return Cas(nom: "06-fiche", contexte: F.contexte(F.contenu(r, relu: false, son: true)))
        },
        // Quatre personnes autour du Mac.
        { Cas(nom: "06-table-voix-a-nommer", contexte: F.contexte(F.table(redige: true))) },
        {
            let table = F.table(redige: false)
            let etat = EtatPreparation(etape: .rediger, activite: .enCours(part: 0.4, resteSecondes: nil))
            return Cas(nom: "12-table-redaction", contexte: F.contexte(table, etat: etat))
        },
        { Cas(nom: "06-son-du-mac-jamais-demande", contexte: F.contexte(autres: [], essai: nil)) },
        seance("06-enregistrement", .enregistrement) { .enregistre($0) },
        seance("06-demarrage", .enregistrement) { .demarrage($0) },
        seance("06-question-de-fin", .enregistrement) { .arretPropose($0, .visioTerminee) },
        seance("06-arret-non-range", .enregistrement) { _ in .repos },
        seance("06-refus-demande", .refusee) { .refus($0) },
        seance("06-rappel", .acceptee) { _ in .rappel(suiteDe: nil) },
        seance("20-suite-demandee", .interrompue) { .rappel(suiteDe: $0) },
        {
            let r = F.reunion("Ouverture de l'espace client", F.date(0, 14, 5), minutes: 8)
            return Cas(nom: "06-autorisation-manquante", contexte: F.contexte(F.contenu(r), micro: .refuse))
        },
        { Cas(nom: "06-mise-au-point", contexte: F.contexte(conformite: nil)) },
        { Cas(nom: "06-renommage", contexte: F.contexte(), renommee: F.anciennes[1].reunion.id) },
        preparation("12-etape-1-sans-mesure", .transcrire, .enCours(part: 0, resteSecondes: nil)),
        preparation("12-etape-2-mesuree", .separer, .enCours(part: 0.4, resteSecondes: 95)),
        preparation("12-etape-3", .rediger, .enCours(part: 0.7, resteSecondes: nil)),
        preparation("12-sans-redaction", .separer, .enCours(part: 0.4, resteSecondes: nil)) { a, _ in a.redactionPossible = false },
        preparation("12-attente-tour", .transcrire, .enAttente(.tour)),
        preparation("12-attente-enregistrement", .separer, .enAttente(.enregistrement), seance: .enregistre(UUID())),
        preparation("12-attente-visio", .rediger, .enAttente(.visio)),
        preparation("12-attente-memoire", .rediger, .enAttente(.memoire)),
        preparation("12-attente-memoire-critique", .rediger, .enAttente(.memoire)) { a, _ in a.memoire = .critique },
        preparation("12-echec-etape-1", .transcrire, .arretee(.disquePlein)) { _, c in c.signaler(.disquePlein) },
        preparation("12-echec-redaction", .rediger, .arretee(.interrompu)),
        preparation("12-son-supprime", .rediger, .enCours(part: 0.7, resteSecondes: nil)) { _, catalogue in
            let id = catalogue.reunions[0].id
            try? catalogue.rangement.supprimer(.son, de: id)
            catalogue.modifier(id) { $0.sonSupprimeLe = F.date(0, 15, 2) }
            catalogue.relire(id)
        },
        preparation("12-son-non-supprime-redaction", .rediger, .enCours(part: 0.7, resteSecondes: nil)) { _, catalogue in
            catalogue.jeterLeSon(catalogue.reunions[0].id)
        },
        preparation("12-son-non-supprime", .supprimerSon, .arretee(.interne)),
        preparation("12-attente-preparation-du-mac", .transcrire, .enAttente(.preparationDuMac)),
        recherche("18-passages", "devis", FausseRecherche(trouvailles)),
        {
            var cas = recherche("18-retour-aux-resultats", "devis", FausseRecherche(trouvailles))()
            cas.ensuite = { $0.aiguillage.montrer(F.anciennes[0].reunion.id, .transcription) }
            return cas
        },
        recherche("18-aucun-passage", "parapluie", FausseRecherche([])),
        recherche("18-attente", "devis", FausseRecherche(trouvailles), attente: .enregistrement),
        recherche("18-attente-visio", "devis", FausseRecherche(trouvailles), attente: .visio),
        recherche("18-echec", "devis", RechercheEnPanne()),
        question("18-question-en-cours", .attend),
        question("18-question-retenue", .attend, attente: .enregistrement),
        question("18-question-trouvee", .reponse(.trouvee(
            texte: "L'espace client ouvre le mardi 1er décembre. La date a été décalée pour renouveler le certificat du site.",
            preuves: [
                Passage(
                    reunion: F.anciennes[0].reunion.id, titre: F.anciennes[0].reunion.titre, date: F.anciennes[0].reunion.debut,
                    instant: 378, texte: "Antoine : On décale donc l'ouverture au mardi 1er décembre."),
                Passage(
                    reunion: F.anciennes[1].reunion.id, titre: F.anciennes[1].reunion.titre, date: F.anciennes[1].reunion.debut,
                    instant: 110, texte: "Karim : Je renouvelle le certificat au plus tard vendredi 20 novembre."),
            ]))),
        question("18-question-pas-trouve", .reponse(.pasTrouve)),
        question("18-question-memoire", .erreur(.moteur(.memoireInsuffisante))),
        retrouvee("20-retrouve-depuis-peu", minutes: 32, son: true, ilYA: 20),
        retrouvee("20-retrouve", minutes: 32, son: true),
        retrouvee("20-retrouve-visio", minutes: 32, son: true, visio: true),
        retrouvee("20-retrouve-appel-micro-refuse", minutes: 32, son: true, visio: true, micro: .refuse),
        retrouvee("20-son-illisible", minutes: 0, son: true),
        {
            let r = F.reunion("Rendez-vous Tilverne", F.date(0, 11, 0), minutes: 12, .refusee)
            return Cas(nom: "11-refus-sans-reponse", contexte: F.contexte(F.contenu(r, texte: false, redige: false, son: true)))
        },
        {
            let r = F.reunion("Rendez-vous Tilverne", F.date(0, 11, 0), minutes: 12, .refusee)
            return Cas(nom: "11-suppression-refusee", contexte: F.resistante(r))
        },
        { Cas(nom: "22-installation", contexte: F.contexte { _, c in c.signaler(.modelesManquants) }) },
        prete("22-installation-abimee") { $0.signaler(.modelesAbimes) },
        prete("22-disque-plein") { $0.signaler(.disquePlein) },
        prete("22-ecriture-refusee") { $0.signaler(.ecritureImpossible) },
        prete("22-suppression-refusee") { $0.signaler(.suppressionImpossible) },
        { Cas(nom: "22-suppression-refusee-sans-selection", contexte: F.contexte { _, c in c.signaler(.suppressionImpossible) }) },
        {
            let r = F.reunion("Ouverture de l'espace client", F.date(0, 14, 5), minutes: 8)
            return Cas(nom: "22-reunion-qui-resiste", contexte: F.resistante(r))
        },
        { Cas(nom: "22-dossier-introuvable", contexte: F.contexte(autres: []) { _, c in c.signaler(.dossierIntrouvable) }) },
        { Cas(nom: "22-reunion-abimee", contexte: F.contexte(abimee: UUID())) },
        {
            let c = F.contexte(abimee: F.anciennes[1].reunion.id)
            return Cas(nom: "22-reunion-abimee-titre-connu", contexte: c)
        },
        { Cas(nom: "22-preparation-du-mac", contexte: F.contexte { a, _ in a.mac = .arrete(.interrompu) }) },
        { Cas(nom: "22-preparation-du-mac-disque-plein", contexte: F.contexte { a, _ in a.mac = .arrete(.disquePlein) }) },
    ]

    private static func seance(_ nom: String, _ statut: Statut, _ etat: @escaping (UUID) -> EtatSeance) -> () -> Cas {
        {
            let r = F.reunion(nil, F.date(0, 14, 5), minutes: statut == .enregistrement ? 0 : 32, statut)
            let finie = statut == .acceptee
            return Cas(nom: nom, contexte: F.contexte(
                F.contenu(r, texte: finie, redige: finie, son: !finie), seance: etat(r.id), visio: true))
        }
    }

    /// `ilYA` : minutes depuis la coupure.
    private static func retrouvee(
        _ nom: String, minutes: Double, son: Bool, ilYA: Double = 90, visio: Bool = false, micro: EtatMicro = .autorise
    ) -> () -> Cas {
        {
            let r = F.reunion(nil, .now - (ilYA + minutes) * 60, minutes: minutes, .interrompue)
            let c = F.contexte(F.contenu(r, texte: false, redige: false, son: son), visio: visio, micro: micro)
            c.catalogue.regler { $0.accueil = 5 }
            return Cas(nom: nom, contexte: c)
        }
    }

    // MARK: Réglages

    private static func reglages(
        _ onglet: PageDeReglages.Onglet, _ contexte: Contexte, go: Int = 16, documents: Bool = true,
        ouverture: Ouverture = Ouverture(), essai: EssaiDuSon = EssaiDuSon(), copie: Bool = false
    ) -> some View {
        PageDeReglages(
            contexte,
            Installation(
                machine: Machine(memoireGo: go, puceApple: true), version: "1.0", notice: documents ? "Notice" : nil,
                licences: documents ? "Licences" : nil),
            onglet, ouverture: ouverture, essai: essai, copie: copie)
            .racineDeFenetre()
    }

    private static var ouvertureRefusee: some View {
        let ouverture = Ouverture()
        return reglages(.general, F.contexte(), ouverture: ouverture).task {
            // La page relit d'abord le réglage du Mac en s'ouvrant.
            try? await Task.sleep(for: .milliseconds(100))
            ouverture.regler(true, GestesRefuses())
        }
    }

    private static var essaiEnCours: some View {
        let essai = EssaiDuSon()
        return reglages(.autorisations, F.contexte(essai: true), essai: essai).task {
            await essai.lancer(.exemple(autorisations: EssaiSansFin()))
        }
    }

    static let panneaux: [(String, () -> any View)] = [
        ("19-general", { reglages(.general, F.contexte()) }),
        ("19-general-8go", { reglages(.general, F.contexte(), go: 8) }),
        ("19-general-micro-debranche", {
            reglages(.general, F.contexte { _, c in c.regler { $0.micro = Micro(id: "ancien", nom: "Casque de la salle Montaigne") } })
        }),
        ("19-general-ouverture-refusee", { ouvertureRefusee }),
        ("19-vocabulaire", {
            reglages(.vocabulaire, F.contexte { _, c in c.regler { $0.vocabulaire.append(Terme("tilverne")) } })
        }),
        ("19-vocabulaire-vide", { reglages(.vocabulaire, F.contexte { _, c in c.regler { $0.vocabulaire = [] } }) }),
        ("19-autorisations", { reglages(.autorisations, F.contexte()) }),
        ("19-autorisations-bloquees", { reglages(.autorisations, F.contexte(micro: .refuse, essai: false)) }),
        ("19-autorisations-enregistrement", { reglages(.autorisations, F.contexte(seance: .enregistre(UUID()), essai: nil)) }),
        ("19-autorisations-a-demander", { reglages(.autorisations, F.contexte(micro: .jamaisDemande, essai: nil)) }),
        ("19-autorisations-mise-a-jour", { reglages(.autorisations, F.contexte(micro: .absent, versions: "ancienne")) }),
        ("19-autorisations-test", { essaiEnCours }),
        ("19-confidentialite", { reglages(.confidentialite, F.contexte()) }),
        ("19-confidentialite-copie", { reglages(.confidentialite, F.contexte(), copie: true) }),
        ("19-confidentialite-mise-au-point", { reglages(.confidentialite, F.contexte(conformite: nil), documents: false) }),
        ("19-confidentialite-personnel", { reglages(.confidentialite, F.contexte(usage: .personnel), documents: false) }),
        ("19-a-propos-personnel", { reglages(.aPropos, F.contexte(usage: .personnel), documents: false) }),
        ("19-a-propos", { reglages(.aPropos, F.contexte()) }),
        ("19-a-propos-mise-au-point", { reglages(.aPropos, F.contexte(conformite: nil), documents: false) }),
        ("19-licences", {
            TexteLong(
                titre: "Licences des composants réutilisés",
                texte: Array(repeating: "Composant fictif, version 1.0\nTexte de sa licence, repris en entier.\n", count: 14)
                    .joined(separator: "\n"))
        }),
    ]
}

/// Tient la place de la fiche, dessinée par un autre module. Son titre est à la même hauteur.
private struct FicheTemoin: View {
    let contexte: Contexte
    let id: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(contexte.catalogue[id]?.titre ?? "").font(Police.titreReunion)
            Text("La fiche de la réunion s'affiche ici.").foregroundStyle(Couleur.secondaire)
        }
        .padding(.horizontal, 24)
        .padding(.top, 54)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
