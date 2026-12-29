import Foundation
import Noyau

/// Parcourt les fichiers à chaque recherche : un index serait une seconde copie des textes, à purger elle aussi.
public struct RechercheFichiers: Recherche {
    private let rangement: any Rangement

    public init(_ rangement: any Rangement) { self.rangement = rangement }

    @concurrent public func chercher(_ texte: String) async throws -> [Trouvaille] {
        let mots = MotsCherches(saisie: texte)
        guard !mots.debuts.isEmpty else { return [] }
        return try rangement.inventaire().reunions.flatMap { r in
            // La personne tape encore : une autre recherche a remplacé celle-ci.
            try Task.checkCancellation()
            return trouvailles(mots, dans: r)
        }
    }

    private func trouvailles(_ mots: MotsCherches, dans r: Reunion) -> [Trouvaille] {
        let etiquettes = Etiquettes(r.noms), transcription = transcription(r)
        var trouvees: [Trouvaille] = []
        func essayer(_ partie: Trouvaille.Partie, _ texte: String, instant: Double? = nil, personne: String? = nil) {
            // Le responsable d'une tâche compte, le nom de celui qui parle non : il sortirait à chaque prise de parole.
            guard mots.tousPresents(dans: partie == .taches ? "\(texte) \(personne ?? "")" : texte) else { return }
            trouvees.append(Trouvaille(
                reunion: r.id, partie: partie, instant: instant, personne: personne, extrait: mots.extrait(texte)))
        }
        essayer(.titre, r.titre)
        // Seulement les noms donnés : « Moi » ou « Personne 1 » sortiraient dans toutes les réunions.
        for nom in Set(r.noms.values.map(\.surUneLigne)).sorted() { essayer(.participants, nom, personne: nom) }
        for l in lignes(r, etiquettes) {
            essayer(l.partie, l.texte, instant: transcription == nil ? nil : l.preuves.first, personne: l.personne)
        }
        for replique in transcription?.visibles ?? [] {
            essayer(.transcription, etiquettes.poserLesNoms(replique.texte), instant: replique.debut, personne: etiquettes.nom(replique.voix))
        }
        for ligne in ((try? rangement.notes(r.id)) ?? "").split(whereSeparator: \.isNewline) { essayer(.notes, String(ligne)) }
        return trouvees
    }

    /// Seulement des prises de parole : la réponse doit citer ce qui a été dit. Le compte rendu sert à les trouver, les notes
    /// privées ne sont jamais lues. Chaque passage retenu vient avec ses voisins, dans l'ordre de la réunion : la réponse suit
    /// souvent la question.
    @concurrent public func passages(pour question: String, limite: Int) async throws -> [Passage] {
        let mots = MotsCherches(question: question)
        guard !mots.debuts.isEmpty else { return [] }
        var reunions: [(fiche: Reunion, repliques: [Replique])] = [], candidats: [Candidat] = []
        for r in try rangement.inventaire().reunions {
            try Task.checkCancellation()
            guard let transcription = transcription(r) else { continue }
            let etiquettes = Etiquettes(r.noms), visibles = transcription.visibles
            let noms = Dictionary(uniqueKeysWithValues: transcription.voix.map { ($0, mots.presents(dans: etiquettes.nom($0))) })
            var trouves = visibles.map { mots.presents(dans: etiquettes.poserLesNoms($0.texte)).union(noms[$0.voix] ?? []) }
            let lisible = Transcription(repliques: visibles)
            for l in lignes(r, etiquettes) {
                let presents = mots.presents(dans: "\(l.genre) \(l.personne ?? "") \(l.texte)")
                guard !presents.isEmpty else { continue }
                for preuve in l.preuves {
                    guard let replique = lisible.replique(a: preuve), let rang = visibles.firstIndex(of: replique) else { continue }
                    trouves[rang].formUnion(presents)
                }
            }
            let titre = mots.presents(dans: r.titre)
            for (rang, presents) in trouves.enumerated() where !presents.isEmpty {
                candidats.append(Candidat(reunion: reunions.count, rang: rang, mots: presents, titre: titre.subtracting(presents)))
            }
            reunions.append((r, visibles))
        }
        return choisir(candidats, parmi: reunions, limite: limite)
    }

    private struct Candidat {
        let reunion: Int, rang: Int
        let mots: Set<Int>
        /// Mots de la question lus seulement dans le titre de la réunion.
        let titre: Set<Int>
    }

    private func choisir(_ candidats: [Candidat], parmi reunions: [(fiche: Reunion, repliques: [Replique])], limite: Int) -> [Passage] {
        // Un mot rare en dit plus qu'un mot présent partout.
        let total = Double(reunions.reduce(0) { $0 + $1.repliques.count })
        var presences: [Int: Double] = [:]
        for c in candidats { for mot in c.mots { presences[mot, default: 0] += 1 } }
        func poids(_ mots: Set<Int>) -> Double { mots.reduce(0) { $0 + log(1 + total / presences[$1, default: total]) } }
        let classes = candidats.map { (candidat: $0, note: poids($0.mots) + poids($0.titre) / 2) }
            .sorted { ($1.note, $0.candidat.reunion, $0.candidat.rang) < ($0.note, $1.candidat.reunion, $1.candidat.rang) }
            .map(\.candidat)

        var retenus: [Int: Set<Int>] = [:], nombre = 0
        for c in classes {
            for rang in [c.rang, c.rang + 1, c.rang - 1, c.rang + 2] where nombre < limite && reunions[c.reunion].repliques.indices.contains(rang) {
                if retenus[c.reunion, default: []].insert(rang).inserted { nombre += 1 }
            }
        }
        return retenus.sorted { $0.key < $1.key }.flatMap { rang, rangs in
            let (r, repliques) = reunions[rang], etiquettes = Etiquettes(r.noms)
            return rangs.sorted().map {
                Passage(
                    reunion: r.id, titre: r.titre.surUneLigne, date: r.debut, instant: repliques[$0].debut,
                    texte: "\(etiquettes.nom(repliques[$0].voix)) : \(etiquettes.poserLesNoms(repliques[$0].texte))".surUneLigne)
            }
        }
    }

    // MARK: Lire

    private struct LigneLue {
        let genre: String
        var partie = Trouvaille.Partie.compteRendu
        let texte: String
        var preuves: [Double] = []
        var personne: String?
    }

    /// Lignes du compte rendu que la personne voit, noms posés. Une version plus ancienne n'est pas cherchée.
    private func lignes(_ r: Reunion, _ etiquettes: Etiquettes) -> [LigneLue] {
        guard let version = r.versionAffichee ?? rangement.presence(r.id).versions.last,
            let cr = (try? rangement.compteRendu(r.id, version: version)) ?? nil
        else { return [] }
        func lue(_ genre: String, _ l: Ligne) -> LigneLue {
            LigneLue(genre: genre, texte: etiquettes.poserLesNoms(l.texte), preuves: l.preuves)
        }
        return [LigneLue(genre: "Résumé", texte: etiquettes.poserLesNoms(cr.resume))]
            + cr.sujets.map { LigneLue(genre: "Résumé", partie: .sujets, texte: etiquettes.poserLesNoms("\($0.titre) : \($0.texte)")) }
            + cr.decisions.map { lue("Décision", $0) } + cr.questions.map { lue("Question", $0) }
            + cr.taches.map {
                LigneLue(
                    genre: "Tâche", partie: .taches, texte: etiquettes.poserLesNoms($0.action + ($0.echeance.map { ", \($0)" } ?? "")),
                    preuves: $0.preuves, personne: etiquettes.nom($0.responsable))
            }
    }

    /// Un fichier abîmé ne doit pas arrêter la recherche dans les autres réunions.
    private func transcription(_ r: Reunion) -> Transcription? { (try? rangement.transcription(r.id)) ?? nil }
}

extension Etiquettes {
    /// Peu de textes portent une marque : le test évite de tous les parcourir une seconde fois.
    fileprivate func poserLesNoms(_ texte: String) -> String { texte.octet(de: "⟦") != nil ? afficher(texte) : texte }
}
