import Doublures
import Foundation
import Noyau
import Testing

@testable import Redaction

// MARK: Textes et contrôles

@Test(arguments: [
    ("douze mille cinq cents euros", ["12500"]), ("12 500 €", ["12500"]), ("12,5 k€", ["12500"]),
    ("trois cent soixante-dix euros par mois", ["370"]), ("quatre-vingt-dix-sept", ["97"]), ("vingt et un appels", ["21"]),
    ("deux, trois jours", ["2", "3"]), ("le premier décembre et le 1er mars", ["1"]), ("neuf heures et demie", ["9"]),
    ("deux cent soixante mille kilomètres", ["260000"]), ("en deux mille vingt", ["2020"]), ("un contrat", []),
    ("deux camions de 20 m³, prix : 1 900 € la journée", ["2", "20", "1900"]), ("6 548 €", ["6548"]),
    ("de neuf heures à midi", ["9", "12"]), ("cet après-midi", []),
])
func nombresEnLettres(texte: String, attendus: [String]) {
    #expect(Texte.nombres(texte) == Set(attendus))
}

@Test func nombreDateOuNomInventeRefuse() {
    let source = "On valide douze mille cinq cents euros avec Karim avant le 5."
    #expect(Controle.tient("Le budget est de 12 500 euros, dit Karim.", selon: source))
    #expect(!Controle.tient("Le budget est de 14 000 euros.", selon: source))
    #expect(!Controle.tient("Le budget est validé avec Bernard.", selon: source))
    #expect(!Controle.tient("Le budget est validé avant le 5 mars.", selon: source))
}

@Test func motsJamaisDits() {
    let source = "Je passe chez le graveur samedi avec le logo."
    #expect(Controle.partInconnue("Aller chez le graveur avec le logo", selon: source) == 0)
    #expect(Controle.partInconnue("Appeler les clients pour le logo", selon: source) >= 0.5)
}

@Test(arguments: [
    ("En revanche, je vais demander un devis à l'imprimeur.", true), ("Oui, je m'en charge.", true), ("Je vous envoie ça jeudi.", true),
    ("Il faut le faire avant fin avril.", true), ("Je vais être franc, ça ne va pas.", false), ("J'ai testé les deux en octobre.", false),
    ("Je suis chez un client lundi.", false), ("Je peux venir jeudi ?", false), ("Le site est en panne depuis lundi.", false),
    ("Chacun envoie ses textes avant le 5 février.", true), ("Je demande un devis à l'électricien.", true),
    ("Moi, je ponce les volets mercredi.", true), ("Je descendrai les cartons.", true), ("Je pars en vacances lundi.", false),
    ("Je graisse les rails, et comme il y a deux portes que personne n'a ouvertes depuis des années, je montre le verrou à Paul vendredi.", true),
])
func engagementNet(phrase: String, attendu: Bool) { #expect(Controle.engage(phrase) == attendu) }

@Test(arguments: [
    ("La poste, je fais la réexpédition du courrier lundi.", true), ("Je vous explique où on en est.", false),
    ("Ce que je retiens, c'est que le samedi marche bien.", false), ("Il faut souscrire l'assurance un mois avant.", false), ("Je vais fermer la fenêtre.", false),
    ("Moi, je ponce les volets mercredi.", true), ("Je ponce les volets le mercredi.", false), ("Je ponce les volets le mercredi 3 mars.", true), ("Je vous confirme le nombre lundi.", true), ("Je rentre de Lyon jeudi.", false),
    ("Je regarde les prix, parce que tout augmente en mars.", false),
])
func promesseNette(phrase: String, attendu: Bool) { #expect(Controle.promet(phrase) == attendu) }

@Test(arguments: [
    ("Bon, alors on ferme deux semaines complètes.", true), ("Fermeture du 3 au 14, ça vous va ?", true), ("C'est décidé.", true),
    ("Alors on passe au budget.", false), ("Non, c'est réglé.", false), ("Oui, la location c'est plus simple, c'est réglé.", true),
    ("On prend lequel ?", false), ("Ok, va pour la location.", true), ("Allez, banco, le serveur va dans la réserve.", true),
    ("Alors les bureaux, on les donne.", true), ("Ils sont d'accord pour prendre les bureaux.", false), ("On garde ça en tête.", false),
    ("La fibre sera branchée le 9 février.", false), ("Non non, seulement les volets du bas.", true), ("Bon, on n'a pas le choix. On prend le grand portail.", true), ("Alors, on change de sujet.", false),
])
func choixArrete(phrase: String, attendu: Bool) { #expect(Controle.tranche(phrase) == attendu) }

@Test(arguments: [
    ("Je ne sais pas du tout.", true), ("Ah ça, j'en sais rien du tout.", true), ("Franchement, je n'en sais rien.", true), ("Aucune idée.", true), ("On n'a pas encore la réponse.", true),
    ("Je ne sais pas vous, mais moi j'ai faim.", false), ("Je ne sais plus pourquoi.", false), ("Je sais.", false),
])
func aveuDIgnorance(phrase: String, attendu: Bool) { #expect((Controle.aveu(phrase) != nil) == attendu) }

@Test(arguments: [
    ("vendredi", true), ("avant", false), ("avant fin avril", true), ("d'ici la prochaine réunion", true), ("dans la foulée", true), ("à faire", false),
    ("mardi dernier", false), ("deux jours", false), ("hier", false), ("pendant une semaine", false),
])
func momentAVenir(quand: String, attendu: Bool) { #expect(Controle.estUnDelai(quand) == attendu) }

@Test func sujetSansDateNiVerbeVide() {
    #expect(Texte.sujet("Faire la mise à jour des mentions légales avant jeudi 26 novembre") == ["menti", "legal"])
    #expect(Texte.sujet("Karim appellera les trois clients pilotes", sauf: ["karim"]) == ["appel", "clien", "pilot"])
}

@Test func changementAnnonce() {
    #expect(Controle.annonceUnChangement("Bon alors on oublie l'occasion, on prend la location."))
    #expect(Controle.annonceUnChangement("Je reviens sur la date."))
    #expect(!Controle.annonceUnChangement("Alors on y va, on choisit celui-là."))
}

@Test func choixSansVerbe() {
    #expect(Controle.trancheSansVerbe("Ah, ça ne se refuse pas. Donc deux séances de deux heures pour l'équipe."))
    #expect(Controle.trancheSansVerbe("Allez, le 12 janvier."))
    #expect(!Controle.trancheSansVerbe("Donc le matériel est arrivé vendredi."))
    #expect(!Controle.trancheSansVerbe("Donc deux camions, ça ne passe pas."))
}

@Test func nomQuiNeDemandeRien() {
    #expect(Controle.interpelle("Omar", "Merci. Omar, tu peux écrire aux clients ?") && Controle.interpelle("Omar", "Omar écrit le mail."))
    #expect(!Controle.interpelle("Omar", "Donc deux séances pour l'équipe de Omar."))
}

@Test func ceQuiEstAbandonne() {
    #expect(Controle.abandonnes("Ok, alors on oublie le 12, on ouvre les rendez-vous le 2 février.") == ["12"])
    #expect(Controle.abandonnes("On oublie le 23 novembre.") == ["23"])
    #expect(Controle.abandonnes("Bon alors on oublie l'occasion, on loue.") == ["occasi"])
    #expect(Controle.seContredisent("Ouvrir le 12 janvier", "Ouvrir le 2 février"))
    #expect(Controle.seContredisent("Déménager avec deux camions", "Prendre trois camions"))
    #expect(!Controle.seContredisent("Prendre le deuxième logiciel", "Ouvrir le 2 février"))
    #expect(!Controle.seContredisent("Une soirée par mois de mars à juin", "La première soirée a lieu en mars"))
}

@Test func annulationSansRedireLaChose() {
    #expect(Controle.abandonnes("Bon, le goûter, ce n'est pas raisonnable. On laisse tomber.").contains("gouter"))
    #expect(Controle.abandonnes("Le goûter, on ne le fait pas.").contains("gouter"))
    #expect(Controle.abandonnes("Le site, c'est réglé. On oublie le 12.") == ["12"])
}

@Test(arguments: [
    ("Quel est le délai de livraison du portail ?", true), ("La remise passe à 10 % (dix clients concernés).", true),
    ("Quel est le délai, en une phrase complète ?", false), ("NATURE | sans réponse", false),
    ("Le portail est livré quand le portail est livré quand le portail est livré quand ?", false), ("Voir la réplique 12.", false), ("", false),
    ("le portail le portail le portail", false), ("Réparer le portail 12 13 14 15", false), ("Appeler le 06 12 34 56 78 pour le portail", true),
    ("Réparer le portail 会议", false), ("une phrase de 25 mots au plus", false), ("Un devis de 1 900 € à l'ancienne, d'après Zoé…", true),
])
func phraseLisible(phrase: String, attendu: Bool) { #expect(Controle.lisible(phrase) == attendu) }

@Test func tournureDeQuestion() {
    #expect(["Qui paie le portail ?", "Le portail est-il garanti ?", "Est-ce que le portail ferme ?", "Pour quand faut-il le portail ?", "Y a-t-il un code ?"].allSatisfy(Controle.interroge))
    #expect(!Controle.interroge("Omar ne sait pas si le portail ferme ?") && !Controle.lisible("Omar ne sait pas. ?"))
}

@Test func phraseRetireeAvecCellesQuiYRenvoient() {
    let texte = "Paul présente le portail. Il coûte 900 euros. Il faut le commander en mars. Le jardin est fini."
    #expect(Controle.retirer(de: texte) { $0.contains("portail") } == "Il faut le commander en mars. Le jardin est fini.")
    #expect(Controle.retirer(de: texte) { $0.contains("jardin") } == "Paul présente le portail. Il coûte 900 euros. Il faut le commander en mars.")
}

@Test func objectionNEstPasUnTravailAPrendre() {
    #expect(!Controle.resteAPrendre("Est-ce que quelqu'un y voit un inconvénient ?"))
    #expect(Controle.resteAPrendre("Est-ce que quelqu'un peut s'en charger ?") && Controle.resteAPrendre("Il faut que quelqu'un le fasse."))
    #expect(!Controle.resteAPrendre("On pourrait fermer l'atelier, mais garder quelqu'un pour le téléphone.") && Controle.resteAPrendre("Il faudra quelqu'un pour la caisse."))
}

@Test func facondeFaireOuTravail() {
    #expect(Controle.explique("Pour vider la cuve, il faut fermer la vanne et attendre dix minutes."))
    #expect(!Controle.explique("Il faut vider la cuve avant mars.") && !Controle.explique("Pour ouvrir plus tôt, il faut que quelqu'un prépare la salle."))
}

@Test func dateDuTravailOuDateDeLaChose() {
    #expect(!Controle.faitPartieDuTravail("jeudi", action: "Fixer une date avec le traiteur", replique: "Je fixe une date jeudi avec le traiteur."))
    #expect(Controle.faitPartieDuTravail("12 janvier", action: "Réserver la salle", replique: "Je réserve la salle à la date du 12 janvier."))
    #expect(Controle.faitPartieDuTravail("le 22 janvier", action: "Réserver la salle", replique: "Le 22 janvier, je regarde, oui. Je réserve la salle pour le vendredi 22 janvier."))
    #expect(!Controle.faitPartieDuTravail("le 22 janvier", action: "Réserver la salle", replique: "Je réserve la salle le 22 janvier."))
}

// MARK: Preuves cherchées dans la réunion

private let noms = [0: "Léa", 1: "Omar", 2: "Inès"]

private func reunion(_ lignes: [(Int, String)]) -> Transcription {
    Transcription(repliques: lignes.enumerated().map { i, l in
        Replique(numero: i + 1, piste: l.0 == 0 ? .moi : .autres, voix: l.0, debut: Double(i * 10), fin: Double(i * 10 + 9), texte: l.1)
    })
}

private func lecture(_ lignes: [(Int, String)]) -> Lecture { Lecture(reunion(lignes).repliques, noms: noms) }

@Test func preneurCherche() {
    let l = lecture([
        (0, "Omar, tu peux écrire aux clients ?"), (1, "Oui, pas de souci."), (0, "Le menuisier passe jeudi pour les étagères."), (2, "Très bien."),
        (0, "Inès, tu vides les placards ?"), (2, "Je peux pas, j'ai déjà la benne."), (0, "Il faut que quelqu'un le fasse."),
    ])
    #expect(l.preneur(verifie: "Omar", propose: nil, constat: "Omar accepte", citee: 2, preuve: 1) == ("Omar", .engagement))
    // Celui qui demande n'est pas celui qui fait.
    #expect(l.preneur(verifie: "Léa", propose: "Omar", constat: "Omar accepte", citee: 2, preuve: 2).qui == "Omar")
    #expect(l.preneur(verifie: "Menuisier", propose: nil, constat: "Le menuisier passe", citee: 3, preuve: 3).appui == .aucun)
    #expect(l.preneur(verifie: nil, propose: "Inès", constat: "Personne ne prend", citee: 7, preuve: 7) == (nil, .besoin))
}

@Test func preneurQuiRepond() {
    let l = lecture([(0, "Et le gardien, il faut lui dire pour les soirs."), (1, "Je lui en parlerai demain."), (0, "Il faut trier la réserve."), (1, "Oui, il pleut.")])
    #expect(l.preneur(verifie: nil, propose: nil, constat: "Le gardien doit être prévenu", citee: 1, preuve: 1).qui == "Omar")
    #expect(l.preneur(verifie: nil, propose: nil, constat: "La réserve est à trier", citee: 3, preuve: 3) == (nil, .besoin))
}

@Test func voixSansNom() {
    // « moi » dans une phrase ne désigne pas la voix « Moi ».
    let l = Lecture(reunion([(1, "Moi je trouve ça bien."), (0, "Le facteur passe demain."), (1, "Moi aussi.")]).repliques, noms: [:])
    #expect(l.preneur(verifie: "Moi", propose: nil, constat: "Le facteur passe", citee: 2, preuve: 2).appui == .aucun)
}

@Test func delaiJamaisRaccourciAuPointDeChangerDeSens() {
    #expect(Controle.delaiDit("avant le 31 mars", dans: "il faut l'envoyer avant la fin mars") == nil)
    #expect(Controle.delaiDit("avant vendredi", dans: "je le fais vendredi") == "vendredi")
}

/// Deux motifs écrits sur la même ligne ne se confondent pas.
@Test func motifsGardesPrets() {
    let trouves = ["portail", "jardin"].map { ($0.contient(/port/), $0.contient(/jard/)) }
    #expect(trouves[0] == (true, false) && trouves[1] == (false, true))
}

@Test func delaiSansSigneEnTrop() {
    #expect(Controle.delaiDit("jeudi.", dans: "je le fais jeudi") == "jeudi")
    #expect(Controle.delaiDit("jeudi 会议", dans: "je le fais jeudi") == nil)
}

@Test func responsableJamaisIllisible() {
    let l = lecture([(0, "Il faut que Marc envoie le devis.")])
    #expect(l.responsable("Marc", pres: [1]) == .nom("Marc") && l.responsable("会议", pres: [1]) == .nonPrecise && l.responsable("Paul", pres: [1]) == .nonPrecise)
}

@Test func memePrenom() {
    let l = Lecture(reunion([(0, "Julien Martin, tu peux trier la réserve ?"), (0, "Il pleut."), (1, "Encore."), (2, "Oui.")]).repliques, noms: [0: "Inès", 1: "Julien", 2: "Julien Martin"])
    #expect(l.preneur(verifie: "Julien Martin", propose: nil, constat: "Julien Martin trie la réserve", citee: 1, preuve: 1).qui == "Julien Martin")
}

@Test(arguments: [
    ("N'Golo d’Arc", "N'Golo d’Arc"), ("Jean-Noël Œuvrard", "Jean-Noël Œuvrard"), ("Karim (2) | Compta", "Karim 2 Compta"), ("Paul \"Le Grand\" \\", "Paul Le Grand"),
    ("Łukasz Żak", "Lukasz Zak"), ("Le\u{301}a", "Léa"), ("Jean\nPaul", "Jean Paul"), ("???", ""),
])
func nomQueLeModelePeutEcrire(nom: String, attendu: String) { #expect(Texte.nomSimple(nom) == attendu) }

@Test func delaiDeCetteTacheSeulement() {
    let l = lecture([
        (0, "Je réserve la salle pour le 22 janvier."), (1, "J'appelle le peintre demain. Le salon est le 9 mars."), (0, "Tu le veux pour quand ?"), (1, "Mi-janvier."),
    ])
    #expect(l.delai("pour le 22 janvier", action: "Réserver la salle", citee: 1, preuve: 1) == nil)
    #expect(l.delai("demain", action: "Appeler le peintre", citee: 2, preuve: 2)?.texte == "demain")
    #expect(l.delai("avant vendredi", action: "Appeler le peintre", citee: 2, preuve: 2) == nil)
    #expect(l.delai("mi-janvier", action: "Écrire le mail", citee: 3, preuve: 3)?.numero == 4)
}

@Test func delaiDUnAutre() {
    let l = lecture([(0, "J'appelle le maçon demain matin pour qu'il passe avant le 1er février.")])
    #expect(l.delai("avant le 1er février", action: "Appeler le maçon", citee: 1, preuve: 1) == nil)
    #expect(l.delai("demain matin", action: "Appeler le maçon", citee: 1, preuve: 1)?.texte == "demain matin")
}

@Test func choixEtTravailDansLaMemeReplique() {
    let oublis = lecture([(0, "Ok, on tire un câble. J'appelle l'électricien demain matin.")]).oublis([], dans: 1...1, sauf: [])
    #expect(oublis.map(\.texte) == ["Ok, on tire un câble.", "J'appelle l'électricien demain matin."])
}

@Test func promesseDeCeTravail() {
    let l = lecture([(0, "Ok, on tire un câble. J'appelle l'électricien demain matin."), (1, "Je m'en occupe."), (2, "Oui, ça me va.")])
    #expect(!l.promet("Léa", "Tirer un câble", 1, 1) && l.promet("Léa", "Appeler l'électricien", 1, 1))
    #expect(l.promet("Omar", "Tirer un câble", 1, 1) && !l.promet("Inès", "Tirer un câble", 3, 3))
}

@Test func dejaFaitSeulementSiCEstLaMemeChose() {
    let l = lecture([
        (0, "Je demande un devis avant vendredi."), (1, "Au fait, mon écran ?"), (0, "Oui, c'est fait."), (1, "J'ai appelé la ressourcerie hier."),
        (0, "Tu peux réparer la chaise cassée ?"), (1, "C'est fait, je l'ai recollée samedi."),
    ])
    #expect(!l.estDejaFait(1, 1) && l.estDejaFait(4, 4) && l.estDejaFait(5, 5))
    #expect(!Controle.raconteLePasse("J'ai le plan, mais il me manque les captures.") && Controle.raconteLePasse("On a vu le devis hier."))
}

@Test func repliquesOubliees() {
    let l = lecture([
        (0, "On part sur le modèle bleu."), (0, "D'accord, j'appelle le fournisseur jeudi."), (0, "L'année dernière, il pleuvait."),
        (0, "Et les placards, il faut que quelqu'un les vide."), (0, "Je vais bien, merci."),
    ])
    let oublis = l.oublis([], dans: 1...5, sauf: [])
    #expect(oublis.map(\.genre) == [.decision, .tache, .tache])
    #expect(oublis.map { $0.preuves[0] } == [1, 2, 4])
    // Une ligne voisine d'une autre personne ne couvre pas la tâche.
    let voisine = Releve.Element(genre: .tache, texte: "Payer le fournisseur", preuves: [1], qui: "Inès")
    #expect(l.oublis([voisine], dans: 1...5, sauf: []).contains { $0.preuves[0] == 2 })
}

@Test func questionsSansReponse() {
    let l = lecture([
        (0, "Est-ce que le plancher supporte les armoires ?"), (1, "Oui, cinq cents kilos."), (0, "Et le chauffage de l'étage, qui le règle ?"), (1, "Je ne sais pas du tout."),
        (0, "On ouvre le 12 à dix heures ?"), (1, "Oui, mais je sais pas si je serai rentré de la montagne."),
        (0, "Tout le monde a mangé ce midi ?"), (1, "Moi je ne sais pas vous, mais j'ai faim."),
    ])
    #expect(l.sansReponse(dans: 1...8).map(\.question) == [3])
    // Sans ponctuation, comme dans une vraie transcription.
    let brute = lecture([(0, "et l'assurance est-ce qu'elle couvre les saisonniers"), (1, "ah ça j'en sais rien du tout")])
    #expect(brute.sansReponse(dans: 1...2).map(\.question) == [1])
}

@Test func recapitulatifLong() {
    let debut = [
        (0, "On prend le peintre pour le rez-de-chaussée."), (1, "Je demande un devis à l'électricien vendredi."), (2, "Je réserve la benne mardi."),
        (0, "Le serveur va dans la réserve."), (1, "Bien."), (2, "Il a plu hier."), (0, "Encore."),
    ]
    let fin = [
        (0, "Je récapitule. On prend le peintre."), (1, "Oui."), (0, "L'électricien, c'est Inès."), (1, "Non, l'électricien c'est moi."), (0, "Pardon."),
        (2, "Moi c'est la benne."), (0, "Voilà."), (1, "Et le serveur dans la réserve."), (0, "Oui."), (2, "Bon courage."), (1, "Salut."),
    ]
    let lignes: [Releve.Element] = [
        .init(genre: .decision, texte: "Prendre le peintre", preuves: [1]), .init(genre: .tache, texte: "Demander un devis à l'électricien", preuves: [2]),
        .init(genre: .tache, texte: "Réserver la benne", preuves: [3]), .init(genre: .decision, texte: "Mettre le serveur dans la réserve", preuves: [4]),
    ]
    #expect(lecture(debut + fin).recapitulatifs(lignes) == [8...16])
    #expect(lecture(debut).recapitulatifs(lignes).isEmpty)
}

/// « Pour résumer » au milieu d'une réunion n'en fait pas un récapitulatif jusqu'à la fin : les lignes qui suivent seraient perdues.
@Test func pourResumerNEstPasUnRecapitulatif() {
    let sujets = ["le portail bleu", "la toiture neuve", "le jardin anglais", "la cuisine ouverte", "le parking couvert"]
    let debut = sujets.map { (0, "On répare \($0).") } + (1...4).map { (1, "Il pleut, jour \($0).") }
    let lignes = sujets.enumerated().map { Releve.Element(genre: .decision, texte: "Réparer \($1)", preuves: [$0 + 1]) }
    func suite(_ n: Int) -> [(Int, String)] { [(0, "Pour résumer, il fait froid.")] + (0..<n).map { (1, "Et pour \(sujets[$0 % 5]), on avance.") } }
    #expect(lecture(debut + suite(60)).recapitulatifs(lignes).isEmpty)
    #expect(lecture(debut + suite(10)).recapitulatifs(lignes) == [10...20])
}

@Test func parcoursQuiRecommenceEstCoupe() {
    let r = Releve(reponse: """
        SUJET 1-4 | Peinture
        RESUME | Rien n'est décidé.
        DECISION aucune
        TACHE 3 | Appeler le peintre | Omar | non précisé
        SUJET 1-4 | Encore la peinture
        RESUME | Le même résumé.
        DECISION 2 | Peindre
        TACHE aucune
        """, 1...4)
    #expect(r.parties.map(\.titre) == ["Peinture"])
    #expect(r.elements.map(\.texte) == ["Appeler le peintre"])
    #expect(r.elements[0].qui == "Omar" && r.elements[0].quand == nil)
}

/// Aucune réplique ne porte ce numéro.
@Test func numeroImpossible() {
    let r = Releve(reponse: "SUJET 1-2 | Portail\nRESUME | Le portail est réparé.\nDECISION 0 | Réparer le portail\nTACHE 99999999999999999999 | Peindre | Omar | demain", 1...2)
    #expect(r.parties.count == 1 && r.elements.isEmpty)
}

/// Le modèle se répète et sa réponse est coupée : ce qu'il a écrit avant est gardé, seule la suite est relue.
@Test func reponseCoupeeSurUneRepetition() throws {
    final class Bavard: ModeleDeLangue {
        let contexte = 8192
        var lus: [String] = []
        func compter(_ texte: String) -> Int { texte.utf8.count / 3 }
        func ecrire(consigne: String, entree: String, grammaire: String, maximum: Int, _ avancement: Avancement) throws -> String { "" }
        func ecrire(_ demandes: [DemandeAuModele], _ avancement: Avancement, finie: (Int, EcritDuModele) throws -> Void) throws -> [EcritDuModele] {
            try demandes.enumerated().map { i, d in
                lus.append(String(d.entree.split(separator: "\n").last!))
                let ecrit = lus.count > 1
                    ? EcritDuModele(texte: "SUJET 13-24 | Jardin\nRESUME | Le jardin est fini.\nDECISION aucune\nTACHE aucune", complet: true)
                    : EcritDuModele(texte: "SUJET 1-12 | Portail\nRESUME | Omar peint le portail.\nDECISION aucune\nTACHE 2 | Peindre le portail | Omar | demain\nTACHE 2 | Peindre le portail | Omar | demain\n", complet: false)
                try finie(i, ecrit)
                return ecrit
            }
        }
    }
    let modele = Bavard()
    let l = lecture((1...24).map { (0, "Il a encore plu toute la journée, voilà la réplique \($0) de la réunion.") })
    var releves: [Releve] = []
    try Etape(lecture: l, type: .equipe, modele: modele).parcourir([0: 1...24], { _ in }) { releves.append($1) }
    #expect(modele.lus.count == 2 && modele.lus[1].contains("répliques 13 à 24"))
    #expect(releves[0].parties.map(\.titre) == ["Portail", "Jardin"] && releves[0].elements.first?.texte == "Peindre le portail")
}

@Test func doublonsSurs() {
    let l = lecture((0..<12).map { (0, "Réplique \($0).") })
    let etape = Etape(lecture: l, type: .equipe, modele: FauxModeleDeLangue([]))
    func tache(_ texte: String, _ n: Int, _ qui: String, _ quand: String?) -> Releve.Element {
        .init(genre: .tache, texte: texte, preuves: [n], qui: qui, quand: quand, appui: .engagement)
    }
    // La même tâche dite deux fois dans l'échange.
    #expect(etape.dedoubler([tache("Rédiger le guide avec les captures", 3, "Omar", "mercredi"), tache("Terminer le guide", 6, "Omar", "mercredi")]).count == 1)
    // Même verbe, objets différents, même personne : deux tâches.
    #expect(etape.dedoubler([tache("Réserver une benne", 3, "Omar", "mardi"), tache("Réserver les camions", 4, "Omar", "mardi")]).count == 2)
    // Deux personnes qui s'engagent chacune : deux tâches.
    #expect(etape.dedoubler([tache("Envoyer le devis", 3, "Omar", "mardi"), tache("Envoyer le devis", 5, "Inès", "mardi")]).count == 2)
}

// MARK: Rédaction complète, avec un faux modèle

/// Répond selon la demande : la première réponse dont le repère s'y trouve. L'ordre des demandes ne compte pas.
private final class Repondeur: ModeleDeLangue {
    let contexte = 8192
    private(set) var demandes: [String] = []
    private let reponses: KeyValuePairs<String, String>

    init(_ reponses: KeyValuePairs<String, String>) { self.reponses = reponses }

    func compter(_ texte: String) -> Int { texte.utf8.count / 3 }

    func ecrire(consigne: String, entree: String, grammaire: String, maximum: Int, _ avancement: Avancement) throws -> String {
        let sorte = ["pareil": "COMPARER ", "CHANGE": "CONFIRMER ", "ETAT": "CORRIGER ", "40,600": "RÉSUMER "].first { grammaire.contains($0.key) }?.value ?? ""
        let demande = sorte + (entree.range(of: "Demande ", options: .backwards).map { String(entree[$0.lowerBound...]) } ?? entree)
        demandes.append(demande)
        guard let reponse = reponses.first(where: { demande.contains($0.key) }) else { throw ErreurReunions.moteur(.reponseRefusee) }
        return reponse.value
    }
}

/// Choisit aussi si sa réponse est complète.
private final class Ecrivain: ModeleDeLangue {
    let contexte = 8192
    private let repondre: (DemandeAuModele) -> EcritDuModele

    init(_ repondre: @escaping (DemandeAuModele) -> EcritDuModele) { self.repondre = repondre }

    func compter(_ texte: String) -> Int { texte.utf8.count / 3 }
    func ecrire(consigne: String, entree: String, grammaire: String, maximum: Int, _ avancement: Avancement) throws -> String { "" }

    func ecrire(_ demandes: [DemandeAuModele], _ avancement: Avancement, finie: (Int, EcritDuModele) throws -> Void) throws -> [EcritDuModele] {
        let ecrits = demandes.map(repondre)
        for (i, ecrit) in ecrits.enumerated() { try finie(i, ecrit) }
        return ecrits
    }
}

private func rediger(
    _ lignes: [(Int, String)], _ modele: any ModeleDeLangue, dans garde: DossierReunion? = nil, noms: [Int: String] = noms
) throws -> CompteRendu {
    let dossier = garde ?? DossierReunion(racine: .temporaryDirectory, id: UUID())
    defer { if garde == nil { try? FileManager.default.removeItem(at: dossier.url) } }
    let demande = DemandeDeRedaction(version: 1, revision: 3, modele: .equipe, noms: noms)
    return try RedacteurLocal().rediger(reunion(lignes), demande, avec: modele, dans: dossier) { _ in }
}

private func avis(_ mots: String, _ choix: String) -> String { "CONSTAT | Léa tranche et Omar accepte.\nMOTS | \(mots)\nNATURE | décision\nCHOIX | \(choix)" }

private func parcours(_ titre: String, _ resume: String, _ fin: Int, _ lignes: String...) -> String {
    (["SUJET 1-\(fin) | \(titre)", "RESUME | \(resume)"] + lignes).joined(separator: "\n")
}

@Test func redactionComplete() throws {
    let lignes = [
        (0, "On ouvre le magasin le lundi 3 mars, c'est décidé."), (1, "D'accord. Je commande les affiches demain."), (0, "Merci."),
        (1, "Je reviens sur la date, on n'est pas prêts."), (0, "Alors on oublie le 3, on ouvre le magasin le lundi 10 mars."), (1, "Parfait."),
    ]
    let suite: KeyValuePairs = [
        "COMPARER": "remplace", "CONFIRMER": "CHANGE | La date\nA | plus vrai", "RÉSUMER": "Le magasin ouvre le lundi 10 mars, une semaine plus tard que prévu.",
        "Demande PARCOURS": """
            SUJET 1-3 | Ouverture du magasin
            RESUME | Le groupe fixe l'ouverture du magasin au 3 mars. Le budget est de 900 euros.
            DECISION 1 | Ouvrir le magasin le lundi 3 mars
            TACHE 2 | Commander les affiches | Léa | demain
            SUJET 4-6 | Nouvelle date
            RESUME | L'ouverture passe au 10 mars.
            DECISION 5 | Ouvrir le magasin le lundi 10 mars
            TACHE aucune
            """,
        "« Commander les affiches »": "CONSTAT | Omar commande les affiches pour Léa.\nMOTS | Je commande les affiches demain\nNATURE | tâche\nACTION | Commander les affiches\nFAIT PAR | Léa\nPOUR QUAND | vendredi",
        "le lundi 3 mars »": avis("c'est décidé", "Ouvrir le magasin le lundi 3 mars"), "le lundi 10 mars »": avis("on ouvre le magasin le lundi 10 mars", "Ouvrir le magasin le lundi 10 mars"),
        "Demande RESUME": "RESUME | Le groupe fixe l'ouverture du magasin au 3 mars. Le budget est de 800 euros.",
    ]
    let dossier = DossierReunion(racine: .temporaryDirectory, id: UUID())
    defer { try? FileManager.default.removeItem(at: dossier.url) }
    let c = try rediger(lignes, Repondeur(suite), dans: dossier)

    #expect(c.decisions.map(\.texte) == ["Ouvrir le magasin le lundi 10 mars"])
    #expect(c.decisions[0].preuves == [40])
    #expect(c.taches.map(\.responsable) == [.voix(1)])  // Omar dit « je », le modèle seul s'est trompé
    #expect(c.taches[0].echeance == "demain")  // « vendredi » n'a jamais été dit
    #expect(c.taches[0].aVerifier)
    #expect(c.sujets[0].texte.hasSuffix("Ce point a changé ensuite : Ouvrir le magasin le lundi 10 mars."))
    #expect(!c.sujets[0].texte.contains("900") && !c.sujets[0].texte.contains("800"))
    #expect(c.sujets.map(\.debut) == [0, 30])
    #expect(c.revision == 3 && c.version == 1)

    // Après une coupure, les morceaux déjà lus ne sont pas redemandés.
    let reprise = Repondeur(suite)
    #expect(try rediger(lignes, reprise, dans: dossier).decisions.map(\.texte) == c.decisions.map(\.texte))
    #expect(!reprise.demandes.contains { $0.contains("Demande PARCOURS") })

    // Le texte ou un nom a changé : ce qui avait été lu ne vaut plus.
    for (autres, noms) in [(lignes.dropLast() + [(2, "Parfait.")], noms), (Array(lignes), [0: "Léa", 1: "Paul"])] {
        let modele = Repondeur(suite)
        _ = try rediger(autres, modele, dans: dossier, noms: noms)
        #expect(modele.demandes.contains { $0.contains("Demande PARCOURS") })
    }
}

/// Un morceau abîmé sur le disque est relu, sans erreur.
@Test func morceauAbime() throws {
    let dossier = DossierReunion(racine: .temporaryDirectory, id: UUID())
    defer { try? FileManager.default.removeItem(at: dossier.url) }
    try Disque.ecrire(Data("{\"empreinte\":".utf8), dossier.url(.morceau(version: 1, numero: 0)))
    let c = try rediger([(0, "Le portail est réparé."), (1, "Très bien.")], Repondeur(["Demande PARCOURS": parcours("Portail", "Le portail est réparé.", 2)]), dans: dossier)
    #expect(c.sujets.map(\.titre) == ["Portail"])
}

/// Aucune parole : une erreur connue, sans rien demander au modèle.
@Test func reunionVide() throws {
    let muet = Repondeur([:])
    for lignes in [[], [(0, "  ")]] { #expect(throws: ErreurReunions.moteur(.reponseRefusee)) { try rediger(lignes, muet) } }
    #expect(muet.demandes.isEmpty)
}

/// Le modèle ne rend rien, à aucune étape : le compte rendu le dit, sans ligne inventée et sans texte vide.
@Test func modeleMuet() throws {
    let c = try rediger([(0, "On ouvre le 3 mars, c'est décidé."), (1, "Je commande les affiches demain.")], Repondeur([:]))
    #expect(c.sujets.map(\.texte) == [Releve.nonResume] && c.decisions.isEmpty && c.taches.isEmpty && !c.resume.isEmpty)
}

@Test func reunionSansSujet() throws {
    let c = try rediger([(0, "Bonjour."), (1, "Merci, bonne journée.")], Repondeur(["Demande PARCOURS": parcours("Salutations", "Léa dit bonjour.", 2, "DECISION aucune", "TACHE aucune")]))
    #expect(c.sujets.isEmpty && c.resume == "Aucun sujet précis n'a été relevé dans cette réunion.")
}

/// Un résumé vide se voit, et la fin d'un résumé court coupé n'est pas montrée.
@Test func resumeVideOuCoupe() throws {
    let coupe = Ecrivain { d in
        d.grammaire.contains("SUJET")
            ? EcritDuModele(texte: parcours("Portail", " ", 2, "DECISION aucune", "TACHE 1 | Peindre le portail | Omar | jeudi"), complet: true)
            : EcritDuModele(texte: "Le portail sera peint. Il faudra aussi", complet: false)
    }
    let c = try rediger([(1, "Je peins le portail jeudi."), (0, "Merci.")], coupe)
    #expect(c.sujets.map(\.texte) == ["À faire : Peindre le portail."] && c.resume == "Le portail sera peint.")
}

/// Le modèle ne lit que des noms qu'il peut recopier. Le compte rendu garde la voix, donc le vrai nom.
@Test func nomsDifficiles() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Portail", "Lukasz peint le portail et Karim 2 Compta est absent.", 3, "DECISION aucune", "TACHE 1 | Peindre le portail | Lukasz | jeudi"),
        "RÉSUMER": "Lukasz peint le portail.",
    ])
    let c = try rediger([(1, "Je peins le portail jeudi."), (0, "Merci."), (2, "Bien.")], modele, noms: [0: "Léa", 1: "Łukasz", 2: "Karim (2) | Compta"])
    #expect(c.taches.map(\.responsable) == [.voix(1)] && c.resume == "⟦1⟧ peint le portail.")
    #expect(c.sujets.map(\.texte) == ["⟦1⟧ peint le portail et ⟦2⟧ est absent."])
}

/// Trouve une tâche toutes les quatre répliques. S'arrête comme après une coupure si on le lui demande.
private final class Prolixe: ModeleDeLangue {
    let contexte = 4096
    private(set) var morceauxLus = 0
    /// Notes données pour le résumé court, en octets.
    private(set) var notes = 0
    private let coupure: Int

    init(coupure: Int = .max) { self.coupure = coupure }

    func compter(_ texte: String) -> Int { texte.utf8.count / 3 }

    func ecrire(consigne: String, entree: String, grammaire: String, maximum: Int, _ avancement: Avancement) throws -> String {
        if grammaire.contains("40,600") { notes = entree.utf8.count }
        guard let m = entree.firstMatch(of: /répliques (\d+) à (\d+)/), let a = Int(m.output.1), let b = Int(m.output.2) else { throw ErreurReunions.moteur(.reponseRefusee) }
        if morceauxLus == coupure { throw ErreurReunions.moteur(.interrompu) }
        morceauxLus += 1
        return stride(from: a, through: b, by: 4).map { n in
            "SUJET \(n)-\(min(n + 3, b)) | Atelier \(n)\nRESUME | Le groupe parle de l'atelier.\nDECISION aucune\nTACHE \(n) | Préparer la livraison \(n) des étagères de l'atelier | Omar | jeudi"
        }.joined(separator: "\n")
    }
}

private func livraisons(_ n: Int) -> [(Int, String)] {
    (1...n).map { ($0 % 3, "Je prépare la livraison \($0) des étagères de l'atelier jeudi, il faut que tout soit rangé avant.") }
}

/// Chaque ligne est comparée à toutes les autres : le calcul ne doit pas prendre plus de temps que le modèle.
@Test(.timeLimit(.minutes(1))) func longueReunion() throws {
    let modele = Prolixe()
    let (debut, c) = (ContinuousClock.now, try rediger(livraisons(800), modele))
    #expect(c.taches.count > 50 && debut.duration(to: .now) < .seconds(40))
    #expect(modele.notes < modele.contexte * 3 / 2 + 300)
}

/// Rédaction coupée au troisième morceau : les deux premiers sont repris, et le résultat est celui d'une rédaction d'une traite.
@Test func repriseApresCoupure() throws {
    let dossier = DossierReunion(racine: .temporaryDirectory, id: UUID())
    defer { try? FileManager.default.removeItem(at: dossier.url) }
    let entier = Prolixe()
    let attendu = try rediger(livraisons(200), entier)
    #expect(entier.morceauxLus > 3)
    #expect(throws: ErreurReunions.moteur(.interrompu)) { try rediger(livraisons(200), Prolixe(coupure: 2), dans: dossier) }
    let reprise = Prolixe()
    let c = try rediger(livraisons(200), reprise, dans: dossier)
    #expect(reprise.morceauxLus == entier.morceauxLus - 2)
    #expect(c.taches.map(\.action) == attendu.taches.map(\.action) && c.taches.map(\.preuves) == attendu.taches.map(\.preuves) && c.sujets.map(\.texte) == attendu.sujets.map(\.texte))
}

@Test func achatValidePuisAnnule() throws {
    let bavardage = (1...10).map { (1, "Il a encore plu toute la journée numéro \($0) au marché.") }
    let c = try rediger([(0, "Bon, on prend l'imprimante à quatre cents euros.")] + bavardage + [(0, "Finalement, on annule l'achat de l'imprimante.")], Repondeur([
        "COMPARER": "remplace", "CONFIRMER": "CHANGE | L'achat est annulé\nA | plus vrai",
        "Demande PARCOURS": parcours("Imprimante", "L'achat de l'imprimante est validé, puis annulé.", 12, "DECISION 1 | Acheter l'imprimante à 400 euros", "TACHE aucune"),
        "« Acheter l'imprimante à 400 euros »": avis("on prend l'imprimante", "Acheter l'imprimante à 400 euros"),
        "on annule": "CONSTAT | Léa annule l'achat.\nMOTS | aucun\nNATURE | idée",
    ]))
    #expect(c.decisions.isEmpty && c.taches.isEmpty)
    #expect(c.resume == "L'achat de l'imprimante est validé, puis annulé.")  // rien d'autre à dire : pas de second résumé
}

/// Un second avis coupé en route ne retire aucune ligne.
@Test func confirmationCoupee() throws {
    let l = lecture([(0, "On prend l'imprimante."), (1, "Bien."), (0, "Finalement, on annule l'achat de l'imprimante.")])
    let lignes: [Releve.Element] = [
        .init(genre: .decision, texte: "Acheter l'imprimante", preuves: [1]), .init(genre: .decision, texte: "Annuler l'achat de l'imprimante", preuves: [3], renoncement: true),
    ]
    func gardes(_ complet: Bool) throws -> Int {
        let modele = Ecrivain { d in
            d.grammaire.contains("CHANGE") ? EcritDuModele(texte: "CHANGE | L'achat n'est plus vrai", complet: complet) : EcritDuModele(texte: "remplace", complet: true)
        }
        return try Etape(lecture: l, type: .equipe, modele: modele).reunir(lignes).gardes.count
    }
    #expect(try gardes(false) == 1 && gardes(true) == 0)
}

/// Promesse que le modèle prend pour une information, et qu'il écrit deux fois de travers : la réplique est citée.
@Test func promesseMalEcrite() throws {
    let c = try rediger([(1, "La poste, je fais la réexpédition du courrier lundi."), (0, "Merci.")], Repondeur([
        "Demande PARCOURS": parcours("Courrier", "Omar parle du courrier.", 2, "DECISION aucune", "TACHE 1 | Faire la réexpédition du courrier de la poste lundi NATURE | Omar | lundi"),
        "Demande VERIFICATION": "CONSTAT | Omar parle du courrier.\nMOTS | aucun\nNATURE | information",
        "Demande ENGAGEMENT": "ACTION | Une phrase complète\nPOUR QUAND | lundi", "RÉSUMER": "Omar parle du courrier.",
    ]))
    #expect(c.taches.map(\.action) == ["« La poste, je fais la réexpédition du courrier lundi. »"] && c.taches[0].aVerifier)
}

/// « On ferme deux semaines. - Lesquelles ? - Du 3 au 14. » : un seul choix, le dernier.
@Test func choixPreciseAussitot() throws {
    let modele = Repondeur([
        "COMPARER": "remplace",
        "Demande PARCOURS": parcours("Août", "Le groupe fixe la fermeture d'août.", 4, "DECISION 1 | Fermer l'atelier deux semaines complètes", "DECISION 3 | Fermer l'atelier du 3 au 14 août", "TACHE aucune"),
        "« Fermer l'atelier du 3 au 14 août »": avis("On ferme l'atelier du 3 au 14 août", "Fermer l'atelier du 3 au 14 août"),
        "RÉSUMER": "La fermeture d'août est fixée.",
    ])
    let c = try rediger([(0, "Bon, on ferme l'atelier deux semaines complètes."), (1, "Lesquelles ?"), (0, "On ferme l'atelier du 3 au 14 août."), (1, "Ça me va.")], modele)
    #expect(c.decisions.map(\.texte) == ["Fermer l'atelier du 3 au 14 août"])
}

/// « On laisse tomber » ne redit pas quoi : le choix d'avant tombe quand même.
@Test func choixAnnuleSansEtreRedit() throws {
    let bavardage = (1...8).map { (1, "Il a encore plu toute la journée numéro \($0) au marché.") }
    let modele = Repondeur([
        "COMPARER": "remplace", "CONFIRMER": "CHANGE | Le goûter est abandonné\nA | plus vrai",
        "Demande PARCOURS": parcours("Goûter", "Le groupe lance un goûter le mercredi.", 12, "DECISION 1 | Lancer un goûter le mercredi", "TACHE aucune"),
        "On laisse tomber.": "CONSTAT | Léa renonce au goûter.\nMOTS | On laisse tomber\nNATURE | idée",
        "Ligne proposée": "CONSTAT | Léa lance le goûter.\nMOTS | on lance un goûter\nNATURE | décision\nCHOIX | Lancer un goûter le mercredi",
        "RÉSUMER": "Le groupe renonce au goûter du mercredi faute de monde.",
    ])
    let c = try rediger(
        [(0, "Alors on lance un goûter le mercredi.")] + bavardage
            + [(1, "On n'aura jamais assez de monde."), (0, "Bon, le goûter, ce n'est pas raisonnable. On laisse tomber."), (1, "Oui.")], modele)
    #expect(c.decisions.isEmpty)
}

/// Un choix douteux reste marqué, et le résumé court ne le donne pas pour acquis.
@Test func choixDouteuxPasAcquisDansLeResume() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Portail", "Omar décrit le portail.", 4, "DECISION 3 | Peindre le portail en bleu", "TACHE aucune"),
        "Demande VERIFICATION": "CONSTAT | Omar parle du portail bleu.\nMOTS | Le portail bleu, c'est joli\nNATURE | décision\nCHOIX | Peindre le portail en bleu",
        "RÉSUMER": "L'équipe parle du portail. Elle décide de peindre le portail en bleu.",
    ])
    let c = try rediger([(0, "Il a plu."), (1, "Encore."), (1, "Le portail bleu, c'est joli."), (1, "Voilà.")], modele)
    #expect(c.decisions.map(\.aVerifier) == [true])
    #expect(c.resume == "L'équipe parle du portail.")
}

/// Le groupe est consulté, personne ne s'engage : un horaire reste une décision, même si le modèle y voit une tâche.
@Test(arguments: [
    "NATURE | tâche\nACTION | Ouvrir l'accueil à huit heures\nFAIT PAR | Omar\nPOUR QUAND | non précisé",
    "NATURE | décision\nCHOIX | Ouvrir l'accueil à huit heures",
])
func horaireResteUneDecision(suite: String) throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Accueil", "L'accueil ouvre à huit heures.", 3, "DECISION 1 | Ouvrir l'accueil à huit heures", "TACHE aucune"),
        "Demande VERIFICATION": "CONSTAT | Léa fixe l'horaire et Omar accepte.\nMOTS | on ouvre l'accueil à huit heures\n" + suite,
        "RÉSUMER": "L'accueil ouvre à huit heures.",
    ])
    let c = try rediger([
        (0, "Donc on ouvre l'accueil à huit heures. Est-ce que quelqu'un y voit une objection, Omar, tu en dis quoi ?"), (1, "Oui, ça me va."), (2, "Non, rien à dire."),
    ], modele)
    #expect(c.decisions.count == 1 && c.taches.isEmpty)
    #expect(modele.demandes.contains { $0.contains("VERIFICATION") })
}

@Test func paroleDonneeOuFaconDeFaireNeSontPasDesTaches() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours(
            "Cuve", "Omar explique comment vider la cuve.", 4, "DECISION aucune", "TACHE 1 | Présenter la cuve | Omar | non précisé",
            "TACHE 2 | Fermer la vanne | non précisé | non précisé", "TACHE 4 | Vider la cuve | Omar | jeudi"),
        "« Présenter la cuve »": "CONSTAT | Léa demande à Omar de présenter la cuve.\nMOTS | tu nous parles de la cuve\nNATURE | tâche\nACTION | Présenter la cuve\nFAIT PAR | Omar\nPOUR QUAND | non précisé",
        "« Fermer la vanne »": "CONSTAT | Omar dit qu'il faut fermer la vanne.\nMOTS | il faut fermer la vanne\nNATURE | tâche\nACTION | Fermer la vanne\nFAIT PAR | non précisé\nPOUR QUAND | non précisé",
        "RÉSUMER": "Omar vide la cuve jeudi.",
    ])
    let c = try rediger([(0, "Omar, tu nous parles de la cuve ?"), (1, "Pour la vider, il faut fermer la vanne et attendre."), (0, "Bien."), (1, "Je vide la cuve jeudi.")], modele)
    #expect(c.taches.map(\.action) == ["Vider la cuve"] && c.taches[0].echeance == "jeudi" && !c.taches[0].aVerifier)
    // La dernière est dite mot pour mot : le modèle n'a pas eu à la juger.
    #expect(!modele.demandes.contains { $0.contains("« Vider la cuve »") })
}

@Test func demandeAccepteeSansFaireJuger() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Clients", "Omar écrit aux clients.", 2, "DECISION aucune", "TACHE 1 | Écrire aux clients | Omar | non précisé"),
        "RÉSUMER": "Omar écrit aux clients.",
    ])
    let c = try rediger([(0, "Omar, tu peux écrire aux clients ?"), (1, "Oui, pas de souci.")], modele)
    #expect(c.taches.map(\.responsable) == [.voix(1)] && c.taches[0].preuves == [0, 10])
    #expect(!modele.demandes.contains { $0.contains("VERIFICATION") })
}

/// Le parcours se trompe de deux répliques : la preuve est celle où la chose est dite.
@Test func preuveADeuxRepliquesPres() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Draps", "Omar commande les draps.", 3, "DECISION aucune", "TACHE 3 | Commander les draps de la crèche | Omar | lundi"), "RÉSUMER": "Omar commande les draps.",
    ])
    let c = try rediger([(1, "Je commande les draps de la crèche lundi."), (0, "Merci."), (0, "Il pleut encore.")], modele)
    #expect(c.taches.map(\.preuves) == [[0]])
}

/// Le premier choix n'a pas été relevé comme décision : le résumé de son sujet dit quand même que le point est revenu.
@Test func retourSurUnPointDejaResume() throws {
    let modele = Repondeur([
        "Demande PARCOURS": """
            SUJET 1-3 | Départ du camion
            RESUME | Le camion part le 3 mars.
            DECISION aucune
            TACHE aucune
            SUJET 4-7 | Factures
            RESUME | Le départ du camion est repoussé au 10 mars.
            DECISION 6 | Repousser le départ du camion au 10 mars
            TACHE aucune
            """,
        "Demande VERIFICATION": avis("on repousse le départ du camion au 10 mars", "Repousser le départ du camion au 10 mars"), "RÉSUMER": "Le camion part le 10 mars.",
    ])
    let c = try rediger([
        (0, "Le camion part le 3 mars."), (1, "Très bien."), (0, "Voilà."), (1, "Les factures sont là."), (0, "Merci."),
        (0, "Finalement on repousse le départ du camion au 10 mars."), (1, "D'accord."),
    ], modele)
    #expect(c.sujets[0].texte == "Le camion part le 3 mars. Ce point est revenu ensuite : Repousser le départ du camion au 10 mars.")
}

/// Une tâche dite seulement dans le récapitulatif est gardée, et marquée.
@Test func tacheDuRecapitulatif() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours(
            "Travaux", "Omar appelle le peintre demain et la réserve sert aux archives.", 9, "DECISION 2 | Garder la réserve pour les archives",
            "TACHE 1 | Appeler le peintre | Omar | demain"),
        "Demande VERIFICATION": "CONSTAT | Inès annonce qu'elle rend les clés vendredi.\nMOTS | je rends les clés du garage vendredi\nNATURE | tâche\nACTION | Rendre les clés du garage\nFAIT PAR | Inès\nPOUR QUAND | vendredi",
        "CORRIGER": "CONSTAT | rien ne change\nETAT | inchangée", "RÉSUMER": "La réserve est gardée pour les archives.",
    ])
    let c = try rediger([
        (1, "J'appelle le peintre demain."), (0, "Alors on garde la réserve pour les archives."), (1, "D'accord."), (0, "Il fait beau."), (1, "Oui."), (0, "Encore."),
        (0, "Je récapitule. La réserve pour les archives, et Omar appelle le peintre."), (2, "Et moi, je rends les clés du garage vendredi."), (0, "Voilà."),
    ], modele)
    #expect(c.taches.map(\.action) == ["Appeler le peintre", "Rendre les clés du garage"] && c.taches.map(\.aVerifier) == [false, true])
}

/// Un texte abîmé n'est jamais montré : la question est reprise telle qu'elle a été posée.
@Test func texteAbime() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours(
            "Portail", "Léa demande la garantie du portail. (12) (13) (14)", 2, "DECISION aucune", "TACHE aucune"),
        "Demande QUESTION": "CONSTAT | Léa demande la garantie, Omar ne sait pas.\nMOTS | Aucune idée\nNATURE | sans réponse\nQUESTION | Garantie du portail garantie du portail garantie du portail garantie du portail ?",
        "Demande RESUME": "RESUME | Le résumé corrigé (1) (2).",
    ])
    let c = try rediger([(0, "Et la garantie du portail, elle dure combien de temps ?"), (1, "Aucune idée.")], modele)
    #expect(c.questions.map(\.texte) == ["La garantie du portail, elle dure combien de temps ?"])
    #expect(c.sujets.map(\.texte) == ["⟦0⟧ demande la garantie du portail."])
}

/// « On m'a demandé si elle serait versée en décembre » : le modèle retient une autre question, dite juste après.
@Test func questionRapportee() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Prime", "Léa parle de la prime.", 2, "DECISION aucune", "TACHE aucune"),
        "Demande QUESTION": "CONSTAT | Léa demande la date de la prime, Omar ne sait pas.\nMOTS | je n'ai pas encore la réponse\nNATURE | sans réponse\nQUESTION | Quand aura-t-on les chiffres de la prime ?",
        "RÉSUMER": "Léa parle de la prime.",
    ])
    let c = try rediger([(0, "La prime de fin d'année. On m'a demandé si elle serait versée en décembre."), (1, "Je n'ai pas encore la réponse. Inès, on aura les chiffres quand ?")], modele)
    #expect(c.questions.map(\.texte) == ["« La prime de fin d'année. On m'a demandé si elle serait versée en décembre. »"])
}

/// « Je passe la commande ce soir et je rends les clés lundi » : deux tâches, chacune avec son délai.
@Test func deuxPromessesDeuxDelais() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Clés", "Omar commande les draps et rend les clés.", 2, "DECISION aucune", "TACHE 2 | Commander les draps et rendre les clés | Omar | ce soir"),
        "« je rends": "CONSTAT | Omar rend les clés lundi.\nMOTS | je rends les clés du garage lundi\nNATURE | tâche\nACTION | Rendre les clés du garage\nFAIT PAR | Omar\nPOUR QUAND | lundi",
        "Demande VERIFICATION": "CONSTAT | Omar commande les draps ce soir.\nMOTS | je commande les draps ce soir\nNATURE | tâche\nFAIT PAR | Omar\nPOUR QUAND | ce soir",
        "RÉSUMER": "Omar commande les draps.",
    ])
    let c = try rediger([(0, "Il reste quoi ?"), (1, "Alors je commande les draps ce soir et je rends les clés du garage lundi.")], modele)
    #expect(c.taches.map(\.action) == ["Commander les draps", "Rendre les clés du garage"])
    #expect(c.taches.map(\.echeance) == ["ce soir", "lundi"])
}

/// « Je réserve l'imprimante. Et j'usine le socle vendredi. » : vendredi n'est pas le délai de la réservation.
@Test func delaiDeLAutrePromesse() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Maquette", "Omar prépare la maquette.", 2, "DECISION aucune", "TACHE 2 | Réserver l'imprimante | Omar | vendredi", "TACHE 2 | Usiner le socle | Omar | vendredi"),
        "« Réserver": "CONSTAT | Omar réserve l'imprimante.\nMOTS | Je réserve l'imprimante\nNATURE | tâche\nFAIT PAR | Omar\nPOUR QUAND | vendredi",
        "Demande VERIFICATION": "CONSTAT | Omar usine le socle.\nMOTS | j'usine le socle vendredi\nNATURE | tâche\nFAIT PAR | Omar\nPOUR QUAND | vendredi", "RÉSUMER": "Omar prépare la maquette.",
    ])
    let c = try rediger([(0, "La maquette, on en est où ?"), (1, "Je réserve l'imprimante. Et moi, j'usine le socle vendredi.")], modele)
    #expect(c.taches.map(\.action) == ["Réserver l'imprimante", "Usiner le socle"] && c.taches.map(\.echeance) == [nil, "vendredi"])
}

/// « Chacun me donne ses dates » ne charge personne en particulier.
@Test func travailDeChacun() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Congés", "Léa demande les dates de congés.", 2, "DECISION aucune", "TACHE 1 | Donner ses dates de congés | Omar | avant le 8 janvier"),
        "Demande VERIFICATION": "CONSTAT | Omar donne ses dates.\nMOTS | chacun me donne ses dates\nNATURE | tâche\nFAIT PAR | Omar\nPOUR QUAND | avant le 8 janvier", "RÉSUMER": "Les congés sont à donner.",
    ])
    let c = try rediger([(0, "Pour les congés, je vous demande vos dates. Chacun me donne ses dates avant le 8 janvier."), (1, "Moi c'est toujours la même semaine.")], modele)
    #expect(c.taches.map(\.responsable) == [.nonPrecise] && c.taches[0].echeance == "avant le 8 janvier")
}

/// La réplique tranche et donne un travail : le modèle ne juge que le travail, le choix reste, marqué.
@Test func choixEtTravailDansLaMemeLigne() throws {
    let modele = Repondeur([
        "Demande PARCOURS": parcours("Accueil", "L'accueil passe au fond.", 3, "DECISION 1 | Mettre l'accueil au fond du couloir", "TACHE 2 | Redessiner le plan | Omar | vendredi"),
        "Demande VERIFICATION": "CONSTAT | Léa demande un plan.\nMOTS | tu peux redessiner\nNATURE | tâche\nACTION | Redessiner le plan\nFAIT PAR | Omar\nPOUR QUAND | vendredi",
        "RÉSUMER": "Omar redessine le plan.",
    ])
    let c = try rediger([(0, "L'accueil passe au fond du couloir. Omar, tu peux redessiner ?"), (1, "Je redessine le plan vendredi."), (2, "Il pleut.")], modele)
    #expect(c.decisions.map(\.texte) == ["Mettre l'accueil au fond du couloir"] && c.taches.map(\.action) == ["Redessiner le plan"])
}

/// « Tu as reçu des gens » demande un compte rendu, et l'engagement d'avant portait sur autre chose.
@Test func questionSurCeQuiEstFait() {
    let l = lecture([(1, "Je vous préviens, je coupe dans une minute."), (0, "Vite alors, le stage. Omar, tu as reçu des gens."), (1, "Trois, dont un très bien.")])
    #expect(l.estDejaFait(2, 2))
    #expect(l.preneur(verifie: "Omar", propose: nil, constat: "Omar reçoit", sujet: ["recev", "gens"], citee: 2, preuve: 2).appui == .demande)
}

@Test func delaiPartageOuNon() {
    let l = lecture([(0, "Je prépare le programme, et je te l'envoie vendredi."), (0, "Je réserve l'imprimante. Et moi, j'usine le socle vendredi.")])
    let promesses = [1, 2].map { Controle.promesses(l.prises[$0 - 1].texte) }
    #expect(promesses.map(\.count) == [2, 2] && Controle.promesses("Oui, je m'en charge. J'envoie la lettre avant mars.").isEmpty)
    #expect(l.contient("Préparer le programme et l'envoyer", promesses[0][1]) && l.contient("Préparer le programme", promesses[0][1]))
    #expect(!l.contient("Réserver l'imprimante", promesses[1][1]) && l.contient("Usiner le socle", promesses[1][1]))
}

@Test func seulDelaiDUnePromesse() {
    #expect(Controle.seulDelai("J'emprunte les tables, je passe les voir jeudi matin.") == "jeudi matin")
    #expect(Controle.seulDelai("Je passe lundi et je rappelle mardi.") == nil && Controle.seulDelai("Il pleut jeudi.") == nil)
}

@Test func deuxVerbesPromisPourLaMemeChose() {
    let l = lecture([(1, "Je prépare la note sur les congés et je l'affiche lundi."), (0, "Merci.")])
    let etape = Etape(lecture: l, type: .equipe, modele: FauxModeleDeLangue([]))
    let lignes = ["Préparer la note sur les congés", "Afficher la note"].map {
        Releve.Element(genre: .tache, texte: $0, preuves: [1], qui: "Omar", quand: "lundi", appui: .engagement)
    }
    #expect(etape.dedoubler(lignes).map(\.texte) == ["Préparer et afficher la note sur les congés"])
}

@Test func questionRedemandeePlusLoin() {
    let pluie = (1...8).map { (1, "Il pleut encore, jour \($0).") }
    let l = lecture([(0, "Les badges sont nominatifs cette année ?")] + pluie + [(0, "Pour les badges, on n'a toujours pas la réponse ?")])
    let lignes = [("Les badges sont-ils nominatifs cette année ?", 1), ("Pour les badges, on n'a toujours pas la réponse ?", 10)].map {
        Releve.Element(genre: .question, texte: $0.0, preuves: [$0.1])
    }
    #expect(Etape(lecture: l, type: .equipe, modele: FauxModeleDeLangue([])).dedoubler(lignes).map(\.texte) == [lignes[0].texte])
}

@Test func montageEtDemontageRestentDeuxTaches() {
    let l = lecture([(1, "Je monte le stand jeudi et je le démonte samedi."), (0, "Merci.")])
    let lignes = [("Monter le stand", "jeudi"), ("Démonter le stand", "samedi")].map {
        Releve.Element(genre: .tache, texte: $0.0, preuves: [1], qui: "Omar", quand: $0.1, appui: .engagement)
    }
    #expect(Etape(lecture: l, type: .equipe, modele: FauxModeleDeLangue([])).dedoubler(lignes).map(\.quand) == ["jeudi", "samedi"])
}

@Test func besoinPuisPersonneQuiSEnCharge() {
    let l = lecture([(0, "Il faudra changer le panneau de la route."), (1, "Je le repeins samedi, le panneau.")])
    let etape = Etape(lecture: l, type: .equipe, modele: FauxModeleDeLangue([]))
    let lignes = etape.dedoubler([
        .init(genre: .tache, texte: "Changer le panneau de la route", preuves: [1], appui: .besoin),
        .init(genre: .tache, texte: "Repeindre le panneau", preuves: [2], qui: "Omar", quand: "samedi", appui: .engagement),
    ])
    #expect(lignes.count == 1 && lignes[0].qui == "Omar" && lignes[0].quand == "samedi")
}

/// Une date décalée retire l'ancienne, pas les choix qui n'en dépendent pas.
@Test func dateDecalee() throws {
    let c = try rediger([
        (0, "Parfait, on installe les caisses à la gare le lundi 1er février."), (1, "Très bien."), (0, "Alors on garde les cartes en carton."), (1, "D'accord."),
        (1, "Le technicien est en congé jusqu'au 5."), (0, "On ne prend pas ce risque. On décale d'une semaine, au lundi 8 février."), (1, "Parfait."),
    ], Repondeur([
        "COMPARER": "remplace", "CONFIRMER": "CHANGE | La date\nA | plus vrai", "RÉSUMER": "Les caisses sont installées le lundi 8 février.",
        "Demande PARCOURS": """
            SUJET 1-4 | Caisses et cartes
            RESUME | Les caisses sont installées à la gare le lundi 1er février. Les cartes restent en carton.
            DECISION 1 | Installer les caisses à la gare le lundi 1er février
            DECISION 3 | Garder les cartes en carton
            TACHE aucune
            SUJET 5-7 | Nouvelle date
            RESUME | L'installation est décalée au lundi 8 février.
            DECISION 6 | Décaler l'installation au lundi 8 février
            TACHE aucune
            """,
        "« Installer": avis("on installe les caisses à la gare", "Installer les caisses à la gare le lundi 1er février"),
        "« Garder": avis("on garde les cartes en carton", "Garder les cartes en carton"), "« Décaler": avis("On décale d'une semaine", "Décaler l'installation au lundi 8 février"),
    ]))
    #expect(c.decisions.map(\.texte) == ["Garder les cartes en carton", "Décaler l'installation au lundi 8 février"])
}

/// Le récapitulatif se trompe de personne et quelqu'un rectifie : rien de nouveau, rien de changé.
@Test func recapitulatifFaux() throws {
    let c = try rediger([
        (1, "Je demande un devis au peintre demain."), (0, "Alors on garde la réserve pour les archives."), (1, "D'accord."), (0, "Il fait beau."), (1, "Oui."), (0, "Encore."),
        (0, "Je récapitule. La réserve pour les archives, et je demande un devis au peintre."), (1, "Non, le peintre c'est moi."), (0, "Pardon, oui."),
    ], Repondeur([
        "CORRIGER": "CONSTAT | Léa se trompe, Omar rectifie\nETAT | inchangée", "RÉSUMER": "Omar demande un devis au peintre.",
        "Demande PARCOURS": parcours(
            "Travaux", "Omar demande un devis au peintre demain et la réserve est gardée pour les archives.", 9, "DECISION 2 | Garder la réserve pour les archives",
            "TACHE 1 | Demander un devis au peintre | Omar | demain", "TACHE 7 | Demander un devis au peintre | Léa | non précisé"),
    ]))
    #expect(c.taches.map(\.action) == ["Demander un devis au peintre"] && c.taches[0].responsable == .voix(1) && c.taches[0].echeance == "demain")
    #expect(c.decisions.count == 1)
}

/// Le modèle croit à une tâche, personne ne s'engage : la ligne reste dans le résumé.
@Test func travailDUnTiersRefuse() throws {
    let c = try rediger([(0, "Le menuisier passe jeudi pour poser les étagères."), (1, "Il était temps.")], Repondeur([
        "Demande PARCOURS": parcours("Étagères", "Le menuisier passe jeudi.", 2, "DECISION 1 | Poser les étagères jeudi", "TACHE aucune"),
        "Demande VERIFICATION": "CONSTAT | Léa annonce la venue du menuisier.\nMOTS | Le menuisier passe jeudi\nNATURE | tâche\nACTION | Poser les étagères\nFAIT PAR | Menuisier\nPOUR QUAND | jeudi",
    ]))
    #expect(c.decisions.isEmpty && c.taches.isEmpty && c.sujets.count == 1)
}

// MARK: Question libre

@Test func questionAvecCitationVerifiee() throws {
    let id = UUID()
    let passages = ["Léa : On ouvre le 10 mars.", "Omar : Les affiches coûtent trois cents euros.", "Omar : La garantie, je ne sais pas."].enumerated().map {
        Passage(reunion: id, titre: "Magasin", date: .now, instant: Double($0 * 10), texte: $1)
    }
    let q = Question(texte: "Combien coûtent les affiches ?", passages: passages)
    let ligne = "LIGNE 2 | Les affiches coûtent trois cents euros | Non, les affiches coûtent 300 euros."
    let juste = FauxModeleDeLangue([ligne, "CONSTAT | Omar donne le prix\nREPONSE | juste"])
    #expect(try RedacteurLocal().repondre(q, avec: juste) == .trouvee(texte: "Les affiches coûtent 300 euros.", preuves: [passages[1]]))
    for fausse in [
        "LIGNE aucune", "LIGNE 2 | Les affiches sont gratuites | Elles sont gratuites.",
        "LIGNE 2 | Les affiches coûtent trois cents euros | Les affiches coûtent 400 euros.",
        "LIGNE 3 | La garantie, je ne sais pas | On ne sait pas combien dure la garantie.",
    ] { #expect(try RedacteurLocal().repondre(q, avec: FauxModeleDeLangue([fausse])) == .pasTrouve) }
    // Passage résumé au lieu d'être recopié : retrouvé par ses mots, puis relu.
    let resume = "LIGNE 1 | Omar dit que les affiches coûtent trois cents euros | Les affiches coûtent 300 euros."
    #expect(try RedacteurLocal().repondre(q, avec: FauxModeleDeLangue([resume, "CONSTAT | Omar donne le prix\nREPONSE | juste"]))
        == .trouvee(texte: "Les affiches coûtent 300 euros.", preuves: [passages[1]]))
    // Coupée, ou relecture coupée : rien n'est sûr.
    for (reponse, relecture) in [(false, true), (true, false)] {
        let modele = Ecrivain { d in
            d.entree.contains("RELECTURE") ? EcritDuModele(texte: "CONSTAT | Le prix est juste", complet: relecture) : EcritDuModele(texte: ligne, complet: reponse)
        }
        #expect(try RedacteurLocal().repondre(q, avec: modele) == .pasTrouve)
    }
    let refusee = FauxModeleDeLangue([ligne, "CONSTAT | Personne ne donne le prix\nREPONSE | fausse"])
    #expect(try RedacteurLocal().repondre(q, avec: refusee) == .pasTrouve)
}

/// Posée dans la réunion et restée sans réponse : le dire avec le passage, au lieu de « pas trouvé ».
@Test func questionResteeOuverte() throws {
    let id = UUID()
    let textes = ["Léa : Le portail est bleu.", "Léa : Et la garantie du portail, elle dure combien de temps ?", "Omar : Aucune idée.", "Léa : On verra bien."]
    let passages = textes.enumerated().map { Passage(reunion: id, titre: "Portail", date: .now, instant: Double($0 * 10), texte: $1) }
    func demander(_ texte: String, _ reponse: String) throws -> Reponse {
        try RedacteurLocal().repondre(Question(texte: texte, passages: passages), avec: FauxModeleDeLangue([reponse]))
    }
    let ouverte = Reponse.trouvee(texte: "La question a été posée dans la réunion, mais personne n'avait la réponse à ce moment-là.", preuves: [passages[2]])
    #expect(try demander("Combien de temps dure la garantie du portail ?", "LIGNE aucune") == ouverte)
    #expect(try demander("Combien de temps dure la garantie du portail ?", "LIGNE 3 | Aucune idée | On ne sait pas.") == ouverte)
    #expect(try demander("Qui paie le jardinier ?", "LIGNE aucune") == .pasTrouve)
    #expect(try demander("Combien coûte la garantie du portail ?", "LIGNE aucune") == .pasTrouve)
}

/// Quarante répliques de plusieurs minutes : chacune est ramenée à ce qui parle de la question, et la preuve reste entière.
@Test func passagesTropLongs() throws {
    let bavardage = String(repeating: "Il a encore plu toute la journée au marché. ", count: 60)
    let id = UUID()
    let passages = (0..<40).map { Passage(reunion: id, titre: "Portail", date: .now, instant: Double($0), texte: "Omar : \(bavardage)\($0 == 20 ? "Le portail coûte neuf cents euros. " : "")\(bavardage)") }
    let modele = FauxModeleDeLangue(["LIGNE 21 | Le portail coûte neuf cents euros | Le portail coûte 900 euros.", "CONSTAT | Omar donne le prix\nREPONSE | juste"])
    #expect(try RedacteurLocal().repondre(Question(texte: "Combien coûte le portail ?", passages: passages), avec: modele) == .trouvee(texte: "Le portail coûte 900 euros.", preuves: [passages[20]]))
    #expect(modele.entrees.allSatisfy { $0.utf8.count < modele.contexte * 2 } && modele.entrees[0].contains("21 Omar : ") && modele.entrees[0].contains("neuf cents"))
}

/// « Combien ? » ne se contente pas d'une réponse sans quantité.
@Test func combienAttendUnNombre() throws {
    let p = Passage(reunion: UUID(), titre: "Portail", date: .now, instant: 0, texte: "Omar : Le lecteur du portail reste au même prix.")
    let modele = FauxModeleDeLangue(["LIGNE 1 | reste au même prix | Le portail coûte le même prix que l'ancien.", "CONSTAT | Omar parle du prix\nREPONSE | juste"])
    #expect(try RedacteurLocal().repondre(Question(texte: "Combien coûte le portail ?", passages: [p]), avec: modele) == .pasTrouve)
}

/// Le passage relu est celui que donne le modèle, tant qu'un autre ne contient pas mieux la réponse.
@Test func ligneDuModeleRelueDAbord() throws {
    let id = UUID()
    let textes = ["Léa : Le portail bleu coûte cher.", "Omar : Non, on ne le prend pas, le portail.", "Léa : Le portail bleu est livré en mars."]
    let passages = textes.enumerated().map { Passage(reunion: id, titre: "Portail", date: .now, instant: Double($0 * 10), texte: $1) }
    let modele = FauxModeleDeLangue(["LIGNE 2 | Omar refuse de prendre le portail bleu | Non, le portail n'est pas acheté.", "CONSTAT | Omar refuse\nREPONSE | juste"])
    #expect(try RedacteurLocal().repondre(Question(texte: "Est-ce qu'on achète le portail ?", passages: passages), avec: modele)
        == .trouvee(texte: "Non, le portail n'est pas acheté.", preuves: [passages[1]]))
}
