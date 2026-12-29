import Foundation

/// Contrôles faits par le code sur ce qui a été dit et sur ce que le modèle a écrit.
/// Tous lisent un texte passé par `Texte.plat` : minuscules, sans accents.
enum Controle {
    // MARK: Ce que le modèle a écrit

    /// Nombres, dates et noms propres jamais dits dans la source.
    static func inventions(_ phrase: String, selon source: String) -> [String] {
        let dits = Set(Texte.mots(source))
        return (Texte.nombres(phrase).subtracting(Texte.nombres(source)).sorted()
            + Texte.dates(phrase).union(nomsPropres(phrase)).subtracting(dits).sorted())
    }

    static func tient(_ phrase: String, selon source: String) -> Bool { inventions(phrase, selon: source).isEmpty }

    /// Part des mots importants de la ligne qui n'ont pas été dits. Le verbe qui ouvre une action est souvent reformulé : il ne compte pas.
    static func partInconnue(_ ligne: String, selon source: String) -> Double {
        let verbe = Texte.plat(ligne).firstMatch(of: /^[a-z]+(er|ir|re)\b/).map { Texte.cles(String($0.output.0)) } ?? []
        let voulues = Texte.cles(ligne).subtracting(verbe)
        guard !voulues.isEmpty else { return 0 }
        return Double(voulues.subtracting(Texte.cles(source)).count) / Double(voulues.count)
    }

    static func estMotPourMot(_ passage: String, dans source: String) -> Bool {
        " \(Texte.mots(source).joined(separator: " ")) ".contains(" \(Texte.mots(passage).joined(separator: " ")) ")
    }

    /// Mots à majuscule, sauf en début de phrase.
    private static func nomsPropres(_ phrase: String) -> Set<String> {
        let noms = phrase.matches(of: /[a-zà-ÿ0-9,;)»’'] ?[’']?([A-ZÀ-ÖØ-Þ][A-Za-zÀ-ÿ]+)/).map { Texte.plat(String($0.output.1)) }
        return Set(noms.filter { $0.allSatisfy { ("a"..."z").contains($0) } })
    }

    /// Le modèle glisse parfois les numéros de ses répliques dans ses phrases : « la garantie (12) (13) ». Pas « les gardes (24, 25 et 31) ».
    static func sansNumeros(_ texte: String) -> String { texte.replacing(/\ ?\( ?(\d{1,3} ?|[Rr]épliques? \d[^)]*)\)/, with: "") }

    /// Une phrase montrée au lecteur ne contient ni numéro de réplique, ni mot de la consigne, ne tourne pas en rond et n'est pas coupée.
    static func lisible(_ phrase: String) -> Bool {
        let p = Texte.plat(phrase)
        guard !phrase.isEmpty, phrase.count < 200 || phrase.count < 400 && phrase.contient(/[.!?…»]$/),
            phrase.unicodeScalars.allSatisfy(Texte.estLatin),
            !phrase.contient(/\||\b(CONSTAT|MOTS|NATURE|CHOIX|ACTION|SUJET|RESUME|PARCOURS|VERIFICATION|DECISION|TACHE|QUESTION|FAIT PAR|POUR QUAND|LIGNE|REPONSE)\b/),
            !p.contient(/\brepliques? \d|^\d+ \w+ :|[.!…] ?\?$/),
            // Quatre nombres de suite sont des numéros de répliques, sauf dans un numéro de téléphone.
            !p.contient(/\b\d{1,3}( \d{1,3}){3}\b/) || p.contient(/\b0\d( \d\d){4}\b/),
            !p.contient(/\bphrase complete\b|\bpoint d'interrogation\b|\bnon precise\b|\brepliques (ci-dessus|suivantes)\b|\bmots (exacts|au plus)\b|\bverbe a l'infinitif\b|\btitre court\b|\bresume corrige\b/)
        else { return false }
        let mots = Texte.mots(phrase)
        guard mots.count > 4 else { return true }
        // « Le portail le portail » : les mêmes mots repris aussitôt.
        guard !(2...4).contains(where: { n in mots.indices.dropLast(2 * n - 1).contains { mots[$0..<$0 + n] == mots[$0 + n..<$0 + 2 * n] } }) else { return false }
        let suites = mots.indices.dropLast(4).map { mots[$0...($0 + 4)].joined(separator: " ") }
        return Set(suites).count == suites.count
    }

    /// « Il », « cela », « ce choix » : la phrase ne se comprend qu'avec celle d'avant.
    static func renvoieAvant(_ phrase: String) -> Bool {
        let p = Texte.plat(phrase)
        return p.contient(/^(il|elle|ils|elles|celui-ci|celle-ci|ceux-ci|celles-ci|cela|ca|ce|cet|cette|ces|son|sa|ses|leurs?)\b/)
            && !p.contient(/^il (faut|faudra|faudrait|y a|reste|manque|est (prevu|convenu|decide|demande|question))\b|^(ce|cet|cette|ces) (matin|soir|semaine|mois|annee|printemps|ete|automne|hiver)\b/)
    }

    /// Le texte sans ses phrases fausses, ni celles qui les suivent et y renvoient : « il » ne désignerait plus personne.
    static func retirer(de texte: String, _ fausse: (String) -> Bool) -> String {
        var coupe = false
        return Texte.phrases(texte).filter { phrase in
            coupe = fausse(phrase) || coupe && renvoieAvant(phrase)
            return !coupe
        }.joined(separator: " ")
    }

    // MARK: Travail à faire

    /// « Je m'en occupe », « je t'envoie ça jeudi », « moi c'est la benne » : la personne parle d'un travail qu'elle fera.
    /// Large : sert à confirmer l'avis du modèle, jamais à créer une ligne.
    static func sEngage(_ texte: String) -> Bool {
        let p = Texte.plat(texte)
        if p.contient(/\bje m'(en (occupe|charge)|y (mets|colle))\b|\bc'est (pour )?moi\b|\bmoi,? c'est (?!toujours|pareil|bon|non|oui|la meme|le meme)|\bon s'en (occupe|charge)\b|\bc'est note\b|\bcompte sur moi\b/) { return true }
        // « Je lui dis demain », « je leur en parle ».
        if p.contient(/\bje (lui|leur) (en )?(dis|parle|propose)\b/) { return true }
        return verbesDits(p).contains { verbe, suite in promet(verbe == "peux" ? "vais" : verbe, suite) }
    }

    /// « Je passe la commande ce soir et je dépose les draps lundi » : deux promesses. Vide s'il n'y en a qu'une.
    static func promesses(_ texte: String) -> [String] {
        let toutes = Texte.phrases(texte).flatMap { $0.replacing(/(,| et|, et) (?=je |j')/, with: "\n").split(separator: "\n").map(String.init) }
            .filter { phraseEngage($0) && engagements($0) > 0 && !Texte.plat($0).contient(/\bje m'(en|y) \w+\W*$/) }
        return toutes.count > 1 ? toutes : []
    }

    /// « Je lui en parlerai », « je m'en occupe » : le pronom renvoie à ce qui vient d'être dit.
    static func leFera(_ texte: String) -> Bool {
        sEngage(texte) && Texte.plat(texte).contient(/\bje (m'en|m'y|le|la|les|lui|leur|l'|t'|te|vous) ?/)
    }

    /// Verbes conjugués avec « je », et ce qui suit chacun. « je te l'envoie jeudi » donne « envoie » et « jeudi ».
    private static func verbesDits(_ p: String) -> [(String, Substring)] {
        p.matches(of: verbeAvecJe).map {
            (String($0.output.1), p[$0.range.upperBound...])
        }
    }

    nonisolated(unsafe) private static let verbeAvecJe = /\b(?:je |j')(?:(?:l'|les? |la |leur |lui |te |t'|vous |nous |me |m'|en |y )*)([a-z]+)/

    /// Ces verbes ne disent jamais un travail promis : état, avis, déplacement, présence.
    private static let etats = Set("""
        ai aurai serai suis ne n pas pense crois sais saurai trouve vois verrai comprends veux prefere connais entends ecoute deteste adore aime espere doute \
        peux pourrai imagine suppose sens parie jure devrai dois souviens plaisante insiste resume recapitule note retiens repense propose \
        pars partirai rentre rentrerai arrive arriverai reviens reviendrai viens viendrai reste resterai dors mange travaille
        """.split(separator: " ").map(String.init))

    /// Ceux-là n'en disent un qu'avec un moment à venir : « je retiens que le samedi marche », mais « je vous confirme ça lundi ».
    private static let paroles = Set("""
        dis mets tiens finis promets confirme redis explique garde lis tente irai
        """.split(separator: " ").map(String.init))

    /// Verbe à la première personne et ce qui le suit : promesse d'un travail, quel que soit le verbe.
    private static func promet(_ verbe: String, _ suite: Substring) -> Bool {
        if verbe == "vais" { return suite.contient(/^ ?((l'|les? |la |leur |lui |te |t'|vous |m'en |en |y )*)(?!etre|avoir|dire|voir|essayer|mentir|parler|pas)\w+(er|ir|re)\b/) }
        // « Je regardais », « j'aimerais » : ni l'imparfait ni le conditionnel ne promettent.
        return !etats.contains(verbe) && (!verbe.hasSuffix("ais") || verbe.hasSuffix("fais"))
            && (!paroles.contains(verbe) || suite.split(separator: " ").prefix(4).joined(separator: " ").contains(delai))
    }

    /// Engagement assez net pour être proposé à la vérification même si le parcours n'en a rien tiré.
    static func engage(_ texte: String) -> Bool { Texte.phrases(texte).contains(where: phraseEngage) }

    static func phraseEngage(_ phrase: String) -> Bool {
        let p = Texte.plat(phrase)
        if p.contient(/\bje m'(en (occupe|charge)|y (mets|colle))\b|\bc'est pour moi\b/) { return true }
        guard !p.contains("?") else { return false }
        if verbesDits(p).contains(where: { verbe, suite in
            promet(verbe, suite) && (verbe == "vais" || verbe.hasSuffix("rai") || demarches.contains(verbe) || aUnDelai(suite))
        }) { return true }
        // « Il faut le faire avant fin avril », « chacun envoie ses textes avant le 5 ».
        return p.firstMatch(of: /\bil (faut|faudra|faudrait)\b|\bchacun\b/).map { aUnDelai(p[$0.range.upperBound...]) } ?? false
    }

    /// Démarches qui se passent de date : « j'appelle le peintre ».
    private static let demarches = Set("""
        appelle rappelle envoie renvoie prepare commande recommande reserve demande contacte relance verifie transmets redige imprime publie \
        reponds organise cree installe achete recupere previens inscris planifie corrige termine
        """.split(separator: " ").map(String.init))

    /// « La poste, je fais la réexpédition lundi » : première personne et moment à venir, dans la même proposition.
    /// Assez net pour contredire le modèle quand il n'y voit qu'une information.
    static func promet(_ texte: String) -> Bool {
        Texte.phrases(texte).contains { phrase in
            !phrase.contains("?") && verbesDits(Texte.plat(phrase)).contains { verbe, suite in
                let ici = suite.firstRange(of: /\b(que|c'est|parce|car|mais|sinon|si|quand|et (il|elle|on|tu|vous|ils|elles))\b/).map { suite[..<$0.lowerBound] } ?? suite
                return aUnDelai(ici) && promet(verbe, ici)
            }
        }
    }

    /// Un moment à venir plus loin dans la phrase. Sans ponctuation, au-delà de quatorze mots, il parle d'autre chose.
    private static func aUnDelai(_ suite: Substring) -> Bool {
        let ponctuee = suite.contient(/[,;:.!…]/)
        return (ponctuee ? String(suite) : suite.split(separator: " ").prefix(14).joined(separator: " ")).replacing(habitude, with: "").contains(delai)
    }

    /// « Je passe la commande le lundi », « tous les mardis » : une habitude, pas un moment à venir.
    nonisolated(unsafe) private static let habitude = #/
        \b(tous\ les|toutes\ les|chaque)\ \w+
        |\ble\ (lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\b(?!\ (\d|premier|deux|trois|quatre|cinq|six|sept|huit|neuf|dix|onze|douze|treize|quatorze|quinze|seize|vingt|trente|prochain))
        /#

    /// « Il faut que quelqu'un vide les placards », « on verra qui » : un travail que personne n'a pris.
    static func resteAPrendre(_ texte: String) -> Bool {
        // « Est-ce que quelqu'un y voit un inconvénient ? » consulte le groupe, « est-ce que quelqu'un peut s'en charger ? » cherche un volontaire.
        Texte.plat(texte).replacing(/\best-ce que quelqu'un (?!peut|pourrait|veut|voudrait|se|s'en)/, with: "").contient(#/
            \bquelqu'un\ (doit|devra|vide|peut|s'en|se\ charge|qui)|\bque\ quelqu'un\b|\b(trouver(a|ons)?|faut|faudra|faudrait|besoin\ de|cherche|manque)\ quelqu'un\b|\b(on\ verra|on\ ne\ sait\ pas\ (encore\ )?|reste\ a\ (voir|savoir|trouver))\ ?qui\b
            |\bqui\ (s'en|se)\ (occupe|charge)\b|\bsans\ nom\b|\bun\ volontaire\b
            /#)
    }

    /// « Il faut inscrire deux personnes », « chacun envoie ses textes ».
    static func besoin(_ texte: String) -> Bool {
        resteAPrendre(texte) || Texte.plat(texte).contient(#/
            \bil\ (nous\ |vous\ |me\ )?(va\ )?fa(ut|udra|udrait|lloir)\b|\bon\ (doit|devra|devrait)\b|\breste\ a\b|\bchacun\b|\btout\ le\ monde\b|\ba\ faire\b
            |\bpensez\ a\b|\bn'oubli\w+\ pas\b|\bvous\ (me|m'|nous|lui)\b
            /#)
    }

    /// « Chacun me donne ses dates avant le 8 » : le travail de tous, donc de personne en particulier.
    static func demandeAChacun(_ texte: String) -> Bool { Texte.plat(texte).contient(/\bchacun\b/) }

    /// « Il faut l'imprimer pour la fin février » : dit comme un travail, pas comme un état à atteindre.
    static func besoinDUneAction(_ texte: String) -> Bool {
        Texte.plat(texte).contient(/\bil (faut|faudra|faudrait) ((aussi|donc|encore|juste|bien|absolument|vite|l'|les?|la|leur|lui|en|y) ?)*\w+(er|ir|re)\b|\bchacun\b/)
    }

    /// « Pour enlever l'air, il faut couper la pompe, puis attendre » : une façon de faire, pas un travail à prendre.
    static func explique(_ phrase: String) -> Bool {
        Texte.plat(phrase).contient(#/
            \b(pour|avant\ de|avant\ d')\ ?((l'|les?|la|se|s'|en|y|ne|pas)\ ?)*\w+(er|ir|re)\b[^.?!]{0,80}\bil\ faut\ (?!que\b)
            |\b(quand|normalement|en\ general|d'habitude)\b[^.?!]{3,80}\bil\ faut\ (?!que\b)|\bil\ faut\ (compter|attendre)\b
            /#)
    }

    /// « Perrine, tu nous parles des chambres ? » : la parole est donnée, la réponse vient tout de suite.
    static func donneLaParole(_ texte: String) -> Bool {
        Texte.plat(texte).contient(#/
            \b(tu|vous)\ (peux\ |pouvez\ |veux\ |voulez\ )?(nous|me|m'|m'en)\ ?(en\ )?(parle|racont|expliqu|presente|partage|dis\b|dites|resum|montre|fai(s|tes|re)\ (un|le)\ (point|tour|topo|etat))
            |\ba\ (toi|vous)\b|\bla\ parole\b|\b(tu|vous)\ commence|\b(tu|vous)\ en\ etes?\ ou\b|\bvas-y\b
            /#)
    }

    /// « Présenter les chambres », « faire le point sur le linge » : ce qui se fait en parlant.
    static func estUnePriseDeParole(_ action: String) -> Bool {
        Texte.plat(action).contient(/^(presenter|expliquer|raconter|exposer|detailler|resumer|commencer|montrer|partager|dire|parler (de|du|des|d')|faire (un|le) (point|tour|topo|etat)|donner (des|les) (nouvelles|explications))\b/)
    }

    /// « C'est le fabricant qui vient », « c'est eux qui s'occupent de tout ».
    static func faitParUnTiers(_ texte: String) -> Bool {
        Texte.plat(texte).contient(/\bc'est (eux|elles|lui|elle|(le |la |les |l'|leur |notre |un )\w+) qui (?!a\b|ont\b|est\b|avait)\w+/)
    }

    /// « Tu peux l'écrire ? », « tu t'occupes de la benne ».
    static func demande(_ texte: String) -> Bool {
        Texte.plat(texte).contient(#/
            \btu\ (peux|pourrais|pourras|veux\ bien|vas|devrais|dois|t'en|t'occupes|te\ charges|nous|me|m'|lui|leur|l'|le|la|les|as\ le\ temps|fais|prends|regardes|vois|demandes|appelles|envoies)
            |\bvous\ (pouvez|pourriez|devez)\b|\best-ce\ que\ (tu|vous)\b|\bque\ (tu|vous)\b|\bje\ (te|vous)\ (laisse|confie|demande)\b
            /#)
    }

    /// Le nom sert à parler à la personne ou à dire ce qu'elle fait. « L'équipe de Thierry », « avec Thierry » ne lui demandent rien.
    static func interpelle(_ nom: String, _ texte: String) -> Bool {
        let (n, p) = (Texte.mots(nom).joined(separator: " "), " " + Texte.mots(texte).joined(separator: " ") + " ")
        return p.ranges(of: " \(n) ").contains { place in
            let avant = p[..<place.lowerBound].split(separator: " ").last.map(String.init) ?? ""
            return !["de", "d", "a", "avec", "chez", "par", "sans", "comme", "et", "ni"].contains(avant)
        }
    }

    /// « Oui », « ça marche », « pas de souci » en tête de réplique.
    static func accepte(_ texte: String) -> Bool {
        Texte.plat(texte).contient(#/
            ^((ah|bon|euh|alors|et|moi|ben|bah|hum|mais)\b[,.]?\ )*(oui|ouais|ok|okay|d'accord|ca\ (marche|roule|me\ va)|pas\ de\ (souci|probleme)|bien\ sur|volontiers|parfait|tres\ bien|entendu
            |c'est\ (note|bon|bien|oui|parfait|ca)|avec\ plaisir|nickel|super|genial|exact\w*|carrement|evidemment|allez|vas-y|pareil|moi\ aussi|je\ suis\ (pour|d'accord)|bonne\ idee|adopte|vendu|banco|merci)\b
            /#)
    }

    /// « Ce n'est pas mon domaine », « moi je peux pas ».
    static func refuse(_ texte: String) -> Bool {
        Texte.plat(texte).contient(#/
            \bpeux\ pas\b|\bpas\ (mon\ domaine|moi|envie|le\ temps)\b|\bsans\ moi\b|\bmoi\ non\ plus\b|^(ah\ |euh\ )?(moi\ \?\ )?non\b(?!\ (plus|mais\ oui))
            /#)
    }

    /// « Ce n'est plus Julien », « à la place de Julien ».
    static func passeLaMain(de nom: String, _ texte: String) -> Bool {
        let (n, p) = (Texte.plat(nom), Texte.plat(texte))
        return ["plus \(n)", "plus a \(n)", "place de \(n)", "pas \(n)"].contains { p.contains($0) }
    }

    /// Ce que le groupe abandonne : « on oublie le 12 » vise le 12, pas le logiciel ni l'affiche. Mots et nombres de la phrase.
    /// « On laisse tomber » vise ce qui vient d'être nommé.
    static func abandonnes(_ texte: String) -> Set<String> { abandonsConnus.lire(texte) { lireAbandonnes(texte) } }

    private static let abandonsConnus = Memoire<String, Set<String>>()

    private static func lireAbandonnes(_ texte: String) -> Set<String> {
        let phrases = Texte.phrases(texte).map(Texte.plat)
        var vises: Set<String> = []
        for (i, phrase) in phrases.enumerated() {
            for m in phrase.matches(of: abandon) {
                var dit = String(phrase[m.range.upperBound...].prefix { !".!?,;".contains($0) })
                if Texte.sujet(dit).isEmpty, Texte.nombres(dit).isEmpty {
                    let avant = [String(phrase[..<m.range.lowerBound])] + phrases[max(0, i - 3)..<i].reversed()
                    dit = avant.first { !Texte.sujet($0).isEmpty } ?? ""
                }
                // « On oublie le 23 novembre » vise le 23, pas tout ce qui tombe en novembre.
                let nombres = Texte.nombres(dit)
                vises.formUnion(nombres.isEmpty ? Texte.cles(dit) : nombres.union(Texte.sujet(dit)))
            }
        }
        return vises
    }

    nonisolated(unsafe) private static let abandon = #/
        \b(au\ lieu|a\ la\ place)\ d[eu']|\b(oubli\w+|annul\w+|abandon\w+|renonc\w+(\ a)?|laiss\w*\ tomber|plus\ besoin\ de|remplac\w+|n'est\ plus|plus\ question\ de
        |on\ (ne\ |n')(le\ |la\ |les\ |l'|y\ )?(fait|va|prend|garde|lance|change|organise|achete)\ (pas|plus))(?!\w)
        /#

    /// Même genre de repère, valeurs différentes : « le 12 janvier » et « le 2 février ».
    static func seContredisent(_ a: String, _ b: String) -> Bool {
        let jours = Set(jours.split(separator: "|").map(String.init))
        return [Texte.nombres, { Texte.dates($0).intersection(jours) }, { Texte.dates($0).subtracting(jours) }].contains { (repere: (String) -> Set<String>) in
            !repere(a).isEmpty && !repere(b).isEmpty && repere(a).isDisjoint(with: repere(b))
        }
    }

    /// « On pourrait », « un jour, peut-être » : une possibilité, pas un travail.
    static func eventuel(_ texte: String) -> Bool {
        Texte.plat(texte).contient(/\b(pourrai[ts]|pourrions|pourraient|peut-etre|eventuellement|un jour|si jamais|j'aimerais|je voudrais|promets rien|on verra|on y reflechit)\b/)
    }

    /// « J'ai appelé la ressourcerie hier » : fini, sauf si la réplique annonce aussi un travail.
    static func raconteLePasse(_ texte: String) -> Bool {
        let p = Texte.plat(texte)
        // « J'ai le plan » n'est pas un passé : un article suit, pas un participe.
        return p.contient(/\b(j'|je l'|je les |je lui |je leur |je vous |je t'|on |on l'|on les |tu |tu l'|tu les |vous |vous l'|vous les )(ai|as|a|avez|avais|avait) (deja |bien |tout |juste )?(?!(les?|la|des?|une?|du|mes|mon|ma|ces?|cette|plus|pas|peu|trois|envie|besoin)\b)\w+(e|es|is|it|u|us|i|ert)\b/)
            && !sEngage(texte) && !besoin(texte)
    }

    static func ditCEstFait(_ texte: String) -> Bool {
        Texte.plat(texte).contient(/\bc'est (deja )?(fait|regle)\b|\b(je|on) (l'|les |vous |t')?(ai|a) deja \w+(e|es|is|it|u)\b|\bdeja (fait|prevenu|envoye|commande|reserve)/)
    }

    /// « Participer au stand », « être présent mardi » : une disponibilité, pas un travail.
    static func estUnePresence(_ action: String) -> Bool { Texte.plat(action).contient(/^(participer|assister|etre|venir|rester|attendre|avoir|tenir compte)\b/) }

    /// Nombre d'actions promises dans une réplique : « je relis le bail et j'appelle l'agence » en compte deux.
    /// « Je m'en charge, j'envoie la lettre » n'en compte qu'une.
    static func engagements(_ texte: String) -> Int {
        let promis = verbesDits(Texte.plat(texte)).filter { promet($0.0, $0.1) }
        return promis.isEmpty ? 0 : max(1, promis.filter { !["occupe", "charge"].contains($0.0) || $0.1.hasPrefix(" d") }.count)
    }

    /// « Préparer la note » est bien ce que dit « je prépare la note ».
    static func ditJe(_ action: String, _ texte: String) -> Bool {
        guard let verbe = Texte.mots(action).first else { return false }
        return verbesDits(Texte.plat(texte)).contains { dit, _ in memeVerbe(verbe, dit) }
    }

    /// « envoyer » et « envoie », « faire » et « fais ».
    static func memeVerbe(_ a: String, _ b: String) -> Bool {
        let communs = Texte.plat(a).commonPrefix(with: Texte.plat(b)).count
        return communs > 3 || communs == 3 && min(a.count, b.count) == 4
    }

    // MARK: Délais

    private static let jours = "lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche"
    nonisolated(unsafe) private static let delai = #/
        \b(demain|aujourd'hui|ce\ soir|cet\ apres-midi|tout\ a\ l'heure|tout\ de\ suite|dans\ la\ (foulee|semaine|journee)|cette\ semaine|ce\ mois|week-end|la\ rentree|noel|paques
        |(la\ |le\ |l'|les\ )?(semaine|mois|annee|ete|automne|printemps|hiver)\ prochaine?|prochaine?s?\ (reunion|fois|semaine|jours|mois|point|comite)
        |d'ici|avant|au\ plus\ tard|des\ (que|qu'|demain|lundi|mardi|mercredi|jeudi|vendredi)
        |lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|janvier|fevrier|mars|avril|mai|juin|juillet|aout|septembre|octobre|novembre|decembre
        |(debut|fin|mi)[\ -]\w+|dans\ (un|une|deux|trois|quatre|cinq|six|dix|quinze|quelques|les|\d+)\ (\w+\ )?(heures?|jours?|semaines?|mois))\b
        /#

    static func contientUnDelai(_ texte: String) -> Bool { Texte.plat(texte).contains(delai) }

    /// Le délai d'une promesse qui n'en dit qu'un : « je passe les voir jeudi ».
    static func seulDelai(_ texte: String) -> String? {
        let trouves = texte.matches(of: /\b((avant|d'ici|dès|pour) )?(demain|ce soir|cet après-midi|cette semaine|ce week-end|(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)( prochain)?)( matin| soir)?\b(?! \d)/)
        guard promet(texte), trouves.count == 1, Texte.plat(texte).matches(of: delai).count == 1 else { return nil }
        return String(trouves[0].output.0)
    }

    /// Un moment à venir : ni « hier », ni « pendant deux jours », ni « à faire ».
    static func estUnDelai(_ quand: String) -> Bool {
        let q = Texte.plat(quand)
        return q.contains(delai) && !q.contient(/^(avant|d'ici|des)$|\b(hier|derniere?s?|passee?s?|il y a|depuis|pendant|durant|avait|sauf|l'an dernier)\b/)
    }

    /// Les mots exacts du délai dans la réplique : « avant vendredi » écrit pour « vendredi » redevient « vendredi ».
    /// Aucun jour, mois ou nombre ne se perd en route : « le 31 mars » n'est pas dit par « la fin mars ».
    static func delaiDit(_ quand: String, dans replique: String) -> String? {
        let mots = quand.trimmingCharacters(in: .punctuationCharacters).split(separator: " ")
        func reperes(_ t: String) -> Set<String> { Texte.dates(t).union(Texte.nombres(t)) }
        return mots.indices.lazy.map { mots[$0...].joined(separator: " ") }
            .first { estMotPourMot($0, dans: replique) && estUnDelai($0) && lisible($0) && reperes($0) == reperes(quand) }
    }

    static func demandeQuand(_ texte: String) -> Bool { texte.contains("?") && Texte.plat(texte).contient(/\bquand\b|\bquelle date\b/) }

    /// « Réserver la salle pour le 22 janvier » : la date dit ce qu'il faut réserver, pas quand le faire.
    static func faitPartieDuTravail(_ quand: String, action: String, replique: String) -> Bool {
        guard Texte.plat(action).contient(/^(reserv|lou|bloqu|organis|planifi|invit|inscri|fix|cal|reten|prev|annonc|prend|convoqu)\w*/) else { return false }
        let (q, r) = (Texte.mots(quand).joined(separator: " "), Texte.mots(replique).joined(separator: " "))
        guard !Texte.dates(quand).isEmpty, !Texte.plat(quand).contient(/^(avant|d'ici|au plus tard)/) else { return false }
        // « Je fixe une date jeudi » dit quand le faire, « la date du 12 » et « pour le vendredi 12 » disent laquelle.
        let jour = q.firstMatch(of: /\d.*/).map { String($0.output) } ?? q
        return q.hasPrefix("pour ") || r.ranges(of: jour).contains { r[..<$0.lowerBound].contient(/\b(pour|du|au)( le)?( (\w+di|dimanche))? $/) }
    }

    /// « J'appelle l'électricien demain pour qu'il passe avant mars » : mars est le délai de l'électricien.
    static func estLeDelaiDUnAutre(_ quand: String, dans replique: String) -> Bool {
        Texte.phrases(replique).contains { phrase in
            let (q, r) = (Texte.mots(quand).joined(separator: " "), Texte.mots(phrase).joined(separator: " "))
            return r.range(of: q).map { r[..<$0.lowerBound].contient(/\bpour qu(e|oi)?\b/) } ?? false
        }
    }

    // MARK: Choix du groupe

    /// Mots par lesquels un groupe revient sur ce qu'il a dit.
    static func annonceUnChangement(_ texte: String) -> Bool {
        changementsConnus.lire(texte) { Texte.plat(texte).contient(#/
            \b(finalement|plutot|oubli\w+|chang\w+|a\ la\ place|au\ lieu|annul\w+|abandon\w+|renonc\w+|report\w+|repouss\w+|decal\w+|remplac\w+|laiss\w*\ tomber|tant\ pis)\b
            |\bon\ (ne\ |n')(le\ |la\ |les\ |l'|y\ )(fait|va|prend|garde|lance)\ (pas|plus)\b|\bplus\ besoin\b|\bn['e]\ ?(est|ai|a|sont)\ plus\b|\breviens?\ sur\b|\brevenir\b|\bca\ ne\ (passe|tient)\w*\ pas\b
            /#) }
    }

    private static let changementsConnus = Memoire<String, Bool>()

    /// « On décale d'une semaine », « ça passe au 8 » : la date change, pas le projet.
    static func decale(_ texte: String) -> Bool { Texte.plat(texte).contient(/\b(decal|report|repouss|avanc)(e|er|ons|ee|es|ez)\b|\bchange\w* (la|de) date\b/) }

    /// « Non, c'est moi », « pardon, Rachid » : quelqu'un rectifie ce qui vient d'être dit.
    static func rectifie(_ texte: String) -> Bool {
        annonceUnChangement(texte) || Texte.plat(texte).contient(/^(ah |euh |moi \? )?non\b|\bpardon\b|\ben fait\b|\bc'est (pas )?moi\b|\bpas moi\b|\bc'est pas\b|\bje me trompe\b/)
    }

    /// « C'est décidé », « va pour celui-là », « alors on ferme deux semaines ».
    static func tranche(_ texte: String) -> Bool { !phrasesTranchees(texte).isEmpty }

    private static func phraseTranche(_ phrase: String) -> Bool {
        let p = Texte.plat(phrase)
        if demandeAccord(phrase) { return true }
        return !p.contains("?") && !changeDeSujet(phrase) && p.contient(#/
            \S+\ \S+\ \S+,\ c'est\ regle\b|^((ah|bon|euh|alors|et|donc|allez|moi|ok|okay|oui)\b,?\ )*(va|ok|okay|d'accord|partant)\ pour\b|\b(banco|vendu|adjuge)\b|\bon\ (fait|part)\ (comme\ )?(ca|la-dessus)\b
            |\bc'est\ (donc\ )?(decide|valide|acte|adopte|oui)\b|^adopte\b|^non,?\ (non,?\ )?(seulement|uniquement)\b|\bje\ tranche\b|\bon\ tranche\b
            |\b(alors|donc|du\ coup|allez|bon|ok|okay|tres\ bien|parfait)\b[,.]?\ ((ben|bah|bon|alors|donc|moi|ecoutez)[,]?\ )*((le|la|les|l'|pour)\ ?\w+(\ \w+)?,\ )?on\ (l'|les?\ |la\ |en\ )?(?!n'|(a|est|cherche|va|verra|ne|n|passe|en|y|recapitule|resume|reprend|continue|commence
            |peut|pourrait|avait|etait|se|s|dirait|attend|arrive|devrait|doit|disait|voit|parle|avance|recommence|finit|aura|sera|fait\ une\ pause)\b)\w+
            |\bon\ (annule|abandonne|laisse\ tomber|oublie|renonce)\b|\bon\ (decale|reporte|repousse)\b|\bon\ avance\ (a|au|le|la|les)\b|\bon\ ne\ change\ rien\b
            |\bon\ (valide|part\ sur|choisit|prend|garde|retient|confirme|maintient|arrete|dit)\b(?!\ (ca\ en\ tete|l'idee|que))
            /#)
    }

    /// « La visite aura lieu le mardi 19 janvier » : un choix, ou une simple annonce. À faire juger.
    static func fixeUneDate(_ phrase: String) -> Bool {
        !phrase.contains("?") && Texte.plat(phrase).contient(/\b(aura lieu|se fera|est fixee?)\b/) && contientUnDelai(phrase)
    }

    /// « On n'arrête rien aujourd'hui », « on en reparle » : le contraire d'un choix.
    static func remetAPlusTard(_ phrase: String) -> Bool {
        Texte.plat(phrase).contient(/\bon (ne |n')(arrete|decide|fixe|tranche|valide) rien\b|\bon (en reparle|verra|y reflechi\w*)\b/)
    }

    /// « Donc deux séances de deux heures. », « allez, le 12 janvier. » : un choix dit sans verbe.
    /// Trop proche d'une annonce de sujet (« donc, la compta ») pour créer une ligne : sert seulement à en confirmer une.
    static func trancheSansVerbe(_ texte: String) -> Bool {
        Texte.phrases(texte).contains { phrase in
            let mots = Texte.mots(phrase)
            return !phrase.contains("?") && Set(mots).isDisjoint(with: verbes)
                && mots.joined(separator: " ").contient(/^((ah|eh bien|bon|ok|okay|allez|donc|alors|parfait|super) )+(le |la |les |pour |a |au )?(une? |\d|lundi|mardi|mercredi|jeudi|vendredi|samedi)/)
        }
    }

    private static let verbes = Set("""
        est sont etait a ont avait va vont fait font faut peut peuvent doit doivent dit reste coute prend met arrive vient passe serait aurait sera aura
        """.split(separator: " ").map(String.init))

    /// Phrases où le groupe tranche.
    /// « Bon, on n'a pas le choix. On prend le grand modèle. » : le mot qui ouvre la réplique vaut pour les phrases d'après.
    static func phrasesTranchees(_ texte: String) -> [String] {
        let phrases = Texte.phrases(texte)
        let ouverte = Texte.plat(phrases.first ?? "").contient(/^(bon|alors|donc|ok|okay|allez|parfait|du coup)\b/)
        return phrases.filter { phraseTranche($0) || ouverte && $0.hasPrefix("On ") && phraseTranche("Bon, " + $0) }
    }

    static func demandeAccord(_ phrase: String) -> Bool {
        Texte.plat(phrase).contient(/\b(ca|cela) vous va\b|\btout le monde est d'accord\b|\bc'est bon pour (tout le monde|vous)\b/)
    }

    /// « On laisse tomber », « l'achat est annulé ».
    static func renonce(_ texte: String) -> Bool {
        Texte.plat(texte).contient(/\b(laiss\w+ tomber|abandon\w*|renonc\w+|annul\w+|on oublie)\b|\b(ecarter|rejeter)\b/)
    }

    static func neParleQueDUnePartie(_ texte: String) -> Bool {
        Texte.plat(texte).contient(/\b(premiere?|deuxieme|seconde?|troisieme|derniere?|une partie|la moitie)\b/)
    }

    // MARK: Déroulé

    /// « Le sol, qui le paie ? », « ils m'ont demandé si la prime tombait en janvier ». Une relance de quatre mots ne compte pas.
    static func poseUneQuestion(_ phrase: String) -> Bool {
        // La transcription oublie parfois le point d'interrogation : « est-ce que » suffit.
        Texte.mots(phrase).count > 4 && (phrase.hasSuffix("?") || Texte.plat(phrase).contient(/\best-ce qu/)
            // Pas de \b après une apostrophe : pour Swift, « m'ont » est un seul mot.
            || Texte.plat(phrase).contient(/[ '](ont|a|me|se|nous|lui|leur) demand\w+\b.{0,30}\b(si|quand|combien|comment|ou|qui|quel\w*)\b|\b(savoir|la question)\b.{0,30}\b(si|quand|combien|comment|ou|qui|quel\w*)\b/))
    }

    static func ditSansReponse(_ phrase: String) -> Bool {
        Texte.plat(phrase).contient(/\bsans reponse\b|\brest\w+ (ouverte?|en suspens)\b|\bpersonne ne (sait|savait)\b|\bpas de reponse\b/)
    }

    /// Présente un choix comme encore à confirmer.
    static func ditIncertain(_ phrase: String) -> Bool {
        Texte.plat(phrase).contient(/\b(confirmer|verifier|incertain\w*|pas (encore )?(sur|tranche|arrete|decide|certain)\w*|envisag\w+|propos\w+|discut\w+|hesit\w+|pourrai\w*|remis\w* en cause)\b/)
    }

    /// Tournure de question. « Rachid ne sait pas si le chauffage se règle ? » n'en est pas une.
    static func interroge(_ phrase: String) -> Bool {
        Texte.plat(phrase).contient(#/
            ^((a|de|pour|dans|avec|sur|par)\ )?(est-ce|qui|que|qu'|quoi|quel\w*|lequel|laquelle|quand|combien|comment|ou|d'ou|pourquoi)\b|-(t-)?(il|elle|ils|elles|on|ce|nous|vous)\b
            /#)
    }

    /// « Combien », « quand », « qui »... `nil` : une question à laquelle on répond par oui ou non.
    static func motInterrogatif(_ question: String) -> Substring? {
        Texte.plat(question).firstMatch(of: /\b(combien|quand|qui|comment|pourquoi|quel)/).map { $0.output.1 }
    }

    static func annonceUnRappel(_ texte: String) -> Bool {
        Texte.plat(texte).contient(/\brecapitul|\b(on|je) resume\b|\bpour resumer\b|\ben resume\b|\bon refait le (tour|point)\b|\bje refais la liste\b/)
    }

    static func changeDeSujet(_ texte: String) -> Bool {
        Texte.plat(texte).contient(/\b(autre (sujet|point)|change\w* (completement )?de sujet|on passe (a|au)|passons (a|au)|dernier (point|sujet)|avant que j'oublie|prochain point)\b/)
    }

    nonisolated(unsafe) private static let aveux = #/
        \b(je\ |j'|on\ |personne\ )(ne\ |n'en\ |n'\ ?)?(en\ )?sai[st]\ (toujours\ |vraiment\ |franchement\ )?(pas|rien)\b(?!\ (vous|toi|pour\ (vous|toi)|ce\ que\ vous|pourquoi|comment\ dire))|\bpersonne\ ne\ sait\b
        |\baucune\ idee\b|\bpas\ d'idee\b|\bquestion\ (reste\ )?ouverte\b|\blaisse\ la\ question\b|\b(pas|rien)\ (encore\ |toujours\ )?(eu\ )?(la|de)\ reponse\b
        |\bpeux\ pas\ (vous|te)\ (repondre|dire)\b|\bj'ai\ pas\ trouve\b|\bon\ (n'a|a)\ (encore\ |toujours\ )?pas\ (encore\ )?la\ reponse\b
        /#

    /// « Aucune idée », « on n'a pas la réponse ». Rend ce qui suit l'aveu dans la phrase, qui dit parfois sur quoi il porte.
    /// « Je ne sais pas vous, mais » ou « je ne sais plus qui » n'avouent rien.
    static func aveu(_ texte: String) -> String? {
        let p = Texte.plat(texte)
        guard let trouve = p.firstMatch(of: aveux) else { return nil }
        return String(p[trouve.range.upperBound...].prefix { !".!?,;".contains($0) })
    }
}
