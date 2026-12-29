import FluidAudio
import Foundation
import Noyau

public final class TranscripteurParakeet: Transcripteur {
    private let asr: AsrManager
    private let vad: VadManager

    /// L'empreinte de chaque fichier est contrôlée d'abord, 0,4 s : un modèle abîmé s'ouvre parfois sans erreur, puis écrit
    /// n'importe quoi. Toute erreur qui suit est donc une panne, pas un modèle à réinstaller.
    public init(modeles: URL, _ manifeste: ManifesteModeles) throws {
        let silero = manifeste.voix + "/silero-vad-unified-256ms-v6.2.1.mlmodelc"
        try manifeste.verifier([manifeste.transcription, silero], dans: modeles)
        asr = AsrManager(models: try AsrModels(directory: modeles.appending(path: manifeste.transcription)), parallelChunkConcurrency: 4)
        vad = VadManager(vadModel: try charger(modeles.appending(path: silero), .cpuOnly))
    }

    public func transcrire(_ wav: URL, _ avancement: @escaping Avancement) async throws -> PisteTranscrite {
        let son = try SonWav(wav)
        // Parakeet refuse un son plus court : une piste coupée aussitôt ferait échouer toute la réunion.
        guard son.duree >= 0.3 else { return .vide }
        let paroles = try reperer(son)
        guard !paroles.isEmpty else { return .vide }
        avancement(0.1)
        let francais = Self.mots(try await asr.transcribeDiskBacked(wav, language: .french) { avancement(0.1 + 0.4 * $0) }, paroles)
        let libre = Self.mots(try await asr.transcribeDiskBacked(wav, language: nil) { avancement(0.5 + 0.4 * $0) }, paroles)
        let mots = try await Self.relire(Self.choisir(francais, libre, paroles), paroles) { avancement(0.9 + 0.1 * $0) } lireSeul: {
            await lireSeul($0, son, wav)
        }
        return PisteTranscrite(mots: mots, paroles: paroles)
    }

    /// Passages de parole de 14 s au plus, cherchés 5 minutes à la fois pour ne jamais garder toute la piste en mémoire.
    func reperer(_ son: SonWav) throws -> [Intervalle] {
        var paroles: [Intervalle] = []
        for debut in stride(from: 0, to: son.duree, by: 300) {
            for s in try vad.segmentSpeech(son.passage(Intervalle(debut, debut + 300))) {
                paroles.append(Intervalle(debut + s.startTime, debut + s.endTime))
            }
        }
        return paroles
    }

    /// Avance que la lecture sans réglage doit prendre sur le français. Mesuré sur 22 sons : au plus 0,022 quand elle glisse à tort
    /// un mot anglais dans une phrase française nette, au moins 0,061 quand la personne parle vraiment anglais.
    static let marge: Float = 0.03

    /// Garde la lecture la plus sûre de chaque passage de parole.
    static func choisir(_ francais: [Mot], _ libre: [Mot], _ paroles: [Intervalle]) -> [Mot] {
        zip(parPassage(francais, paroles), parPassage(libre, paroles)).flatMap { f, l in confiance(l) > confiance(f) + marge ? l : f }
    }

    /// Relit seul chaque passage très peu sûr. Le modèle lit 15 s à la fois : mêlée à d'autres voix, une personne loin du micro sort
    /// parfois en anglais dans les deux lectures, « Once that all the time » pour « On dit ça tous les ans ». La confiance le voit :
    /// chercher la langue du texte en trouve à peine plus. Mesuré sur 105 sons, 6 h, un passage sur six relu : 45 phrases françaises
    /// lues en anglais au lieu de 77. Une avance plus petite que 0,1 remplace aussi des phrases déjà justes.
    static func relire(
        _ mots: [Mot], _ paroles: [Intervalle], _ avancement: Avancement, lireSeul: (Intervalle) async -> [Mot]
    ) async throws -> [Mot] {
        var sortie: [Mot] = []
        for (rang, avant) in parPassage(mots, paroles).enumerated() {
            // Sans texte, rien à corriger : le contrôle signale ce passage, et relu il devient souvent de l'anglais inventé.
            let seul = avant.isEmpty || confiance(avant) >= 0.75 ? [] : await lireSeul(paroles[rang])
            try Task.checkCancellation()
            sortie += confiance(seul) > confiance(avant) + 0.1 && !oublie(seul, avant) ? seul : avant
            avancement(Double(rang + 1) / Double(paroles.count))
        }
        return sortie
    }

    /// Trois mots de suite du premier texte, là où la relecture se tait. Seul, le modèle saute parfois la voix la plus faible, et le
    /// reste paraît plus sûr : « Deux heures par groupe » disparaissait.
    private static func oublie(_ seul: [Mot], _ avant: [Mot]) -> Bool {
        let perdus = avant.filter { a in !seul.contains { $0.debut < a.milieu && a.milieu < $0.fin } }
        return Dictionary(grouping: perdus) { a in seul.count { $0.debut < a.milieu } }.values.contains { $0.count >= 3 }
    }

    /// Vide si la relecture échoue, faute de place sur le disque ou parce que le passage est trop court : le premier texte reste.
    private func lireSeul(_ passage: Intervalle, _ son: SonWav, _ wav: URL) async -> [Mot] {
        let large = Intervalle(max(0, passage.debut - 0.15), passage.fin + 0.15)
        // FluidAudio ne lit qu'un fichier. Après un arrêt brutal, l'application efface au lancement tout ce qui finit par `.partiel`.
        let extrait = wav.deletingLastPathComponent().appending(path: ".\(wav.lastPathComponent).passage.partiel")
        defer { try? FileManager.default.removeItem(at: extrait) }
        guard (try? son.extraire(large, vers: extrait)) != nil,
            let lus = try? await asr.transcribeDiskBacked(extrait, language: nil, progress: { _ in })
        else { return [] }
        return Self.situer(lus, depuis: large.debut, dans: passage)
    }

    /// Remet à l'heure de la piste un extrait qui commence à `depuis`, sans qu'aucun mot sorte du passage.
    static func situer(_ morceaux: [TokenTiming], depuis: Double, dans passage: Intervalle) -> [Mot] {
        func heure(_ t: Double) -> Double { min(max(depuis + t, passage.debut), passage.fin) }
        return mots(morceaux.map { m in
            TokenTiming(token: m.token, startTime: heure(m.startTime), endTime: heure(m.endTime), confidence: m.confidence)
        }, [passage])
    }

    /// Les mots de chaque passage de parole. Un mot tombé entre deux passages va avec le plus proche.
    private static func parPassage(_ mots: [Mot], _ paroles: [Intervalle]) -> [[Mot]] {
        var sortie = [[Mot]](repeating: [], count: paroles.count), rang = 0
        for m in mots {
            while rang + 1 < paroles.count, abs(paroles[rang + 1].debut - m.debut) <= max(0, m.debut - paroles[rang].fin) { rang += 1 }
            sortie[rang].append(m)
        }
        // Les passages sont coupés au quart de seconde : le mot qui ouvre une phrase tombe souvent à la fin du passage d'avant. Relu
        // seul, l'un des deux le perdrait, ou l'autre le dirait une deuxième fois.
        for i in sortie.indices.dropLast() where sortie[i].count > 1 && paroles[i + 1].debut - paroles[i].fin < 0.7 {
            let phraseFinie = ".?!".contains(sortie[i][sortie[i].count - 2].texte.last ?? " ")
            if phraseFinie, paroles[i].fin - sortie[i].last!.debut < 0.5 { sortie[i + 1].insert(sortie[i].removeLast(), at: 0) }
        }
        return sortie
    }

    private static func confiance(_ mots: [Mot]) -> Float { mots.isEmpty ? 0 : mots.reduce(0) { $0 + $1.confiance } / Float(mots.count) }

    /// Un mot est aussi sûr que son morceau le moins sûr. Sa fin est bornée par la parole : le modèle étire le dernier mot
    /// d'une phrase jusqu'au mot suivant.
    static func mots(_ morceaux: [TokenTiming], _ paroles: [Intervalle]) -> [Mot] {
        var bruts: [(texte: String, debut: Double, fin: Double, confiance: Float)] = []
        for m in morceaux {
            if m.token.hasPrefix(" ") || m.token.hasPrefix("▁") || bruts.isEmpty {
                bruts.append((m.token.trimmingCharacters(in: CharacterSet(charactersIn: " ▁")), m.startTime, m.endTime, m.confidence))
            } else {
                let n = bruts.count - 1
                bruts[n].texte += m.token
                bruts[n].fin = m.endTime
                bruts[n].confiance = min(bruts[n].confiance, m.confidence)
            }
        }
        var rang = 0
        // Le modèle rend parfois une espace seule.
        return bruts.filter { !$0.texte.isEmpty }.map { b in
            while rang < paroles.count, paroles[rang].fin < b.debut { rang += 1 }
            let borne = rang < paroles.count && paroles[rang].debut <= b.debut ? paroles[rang].fin : b.debut + 1
            return Mot(b.texte, b.debut, max(b.debut + 0.05, min(b.fin, borne)), confiance: b.confiance)
        }
    }
}
