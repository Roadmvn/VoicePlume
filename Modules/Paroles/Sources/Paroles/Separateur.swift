import FluidAudio
import Foundation
import Noyau

public final class SeparateurPyannote: SeparateurDeVoix {
    private let pyannote: OfflineDiarizerManager

    /// L'empreinte de chaque fichier est contrôlée d'abord, comme pour la transcription.
    public init(modeles base: URL, _ manifeste: ManifesteModeles) throws {
        try manifeste.verifier([manifeste.voix], dans: base)
        let voix = base.appending(path: manifeste.voix)
        guard
            let j = try? JSONSerialization.jsonObject(with: Data(contentsOf: voix.appending(path: "plda-parameters.json"))) as? [String: Any],
            let b64 = ((j["tensors"] as? [String: Any])?["psi"] as? [String: Any])?["data_base64"] as? String,
            let octets = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), octets.count == 128 * MemoryLayout<Float>.size
        else { throw ErreurReunions.moteur(.modeleAbime) }
        pyannote = OfflineDiarizerManager(models: OfflineDiarizerModels(
            segmentationModel: try charger(voix.appending(path: "Segmentation.mlmodelc"), .cpuAndNeuralEngine),
            fbankModel: try charger(voix.appending(path: "FBank.mlmodelc"), .cpuOnly),
            embeddingModel: try charger(voix.appending(path: "Embedding.mlmodelc"), .cpuAndNeuralEngine),
            pldaRhoModel: try charger(voix.appending(path: "PldaRho.mlmodelc"), .cpuAndNeuralEngine),
            pldaPsi: octets.withUnsafeBytes { $0.bindMemory(to: Float.self).map(Double.init) }))
    }

    public func separer(_ wav: URL, sans passages: [Intervalle], _ avancement: @escaping Avancement) async throws -> VoixSeparees {
        guard let son = try? DiskBackedAudioSampleSource(wav: wav) else { throw ErreurReunions.moteur(.sonIllisible) }
        let prepare: PreparedDiarization, premier: [Tour]
        do {
            prepare = try await pyannote.prepare(audioSource: son) { fait, total in avancement(0.8 * Double(fait) / Double(total)) }
            premier = Self.tours(try pyannote.cluster(prepare, numSpeakers: nil, exclusiveSegments: true))
        } catch OfflineDiarizationError.noSpeechDetected {
            return .vide
        }
        guard !premier.isEmpty else { return .vide }
        let nombre = Set(premier.map(\.voix)).count
        let regroupements = try [premier] + [nombre + 1, nombre + 2].map {
            Self.tours(try pyannote.cluster(prepare, numSpeakers: $0, exclusiveSegments: true))
        }
        let melees = Self.superpositions(try pyannote.cluster(prepare, numSpeakers: nil, exclusiveSegments: false))
        avancement(1)
        return VoixSeparees(
            variantes: regroupements.map { Variante(tours: $0, extraits: Self.extraits($0, hors: melees, sans: passages)) },
            superpositions: melees,
            reponsesBreves: prepare.shortResponses.map { Intervalle($0.lowerBound, $0.upperBound) })
    }

    /// Numérote les voix dans l'ordre d'apparition.
    static func tours(_ segments: [TimedSpeakerSegment]) -> [Tour] {
        var numeros: [String: Int] = [:]
        return segments.sorted { $0.startTimeSeconds < $1.startTimeSeconds }.map { s in
            let voix = numeros[s.speakerId] ?? numeros.count + 1
            numeros[s.speakerId] = voix
            return Tour(voix: voix, Double(s.startTimeSeconds), Double(s.endTimeSeconds))
        }
    }

    /// Passages d'au moins une demi-seconde où deux voix différentes parlent en même temps.
    static func superpositions(_ segments: [TimedSpeakerSegment]) -> [Intervalle] {
        let tries = segments.sorted { $0.startTimeSeconds < $1.startTimeSeconds }
        var sortie: [Intervalle] = []
        for (i, a) in tries.enumerated() {
            for b in tries[(i + 1)...].prefix(while: { $0.startTimeSeconds < a.endTimeSeconds }) where a.speakerId != b.speakerId {
                let commun = Intervalle(Double(b.startTimeSeconds), Double(min(a.endTimeSeconds, b.endTimeSeconds)))
                if commun.duree >= 0.5 { sortie.append(commun) }
            }
        }
        return sortie.sorted { $0.debut < $1.debut }.reduce(into: []) { liste, i in
            if let d = liste.last, i.debut <= d.fin { liste[liste.count - 1] = Intervalle(d.debut, max(d.fin, i.fin)) } else { liste.append(i) }
        }
    }

    /// Pour chaque voix, le plus long passage où elle parle seule : à deux voix, on ne reconnaît personne.
    /// Sans une seconde entière à elle, une voix garde son plus long tour : plus court, il n'y aurait rien à reconnaître.
    /// Aucun extrait ne touche `passages` : une phrase à distance reprise par le micro y resterait audible après sa suppression.
    static func extraits(_ tours: [Tour], hors melees: [Intervalle], sans passages: [Intervalle] = []) -> [Int: Intervalle] {
        func plusLong(_ passages: [Intervalle]) -> Intervalle? { passages.max { $0.duree < $1.duree } }
        return Dictionary(grouping: tours, by: \.voix).compactMapValues { siens in
            let entiers = siens.flatMap { retirer(passages, de: Intervalle($0.debut, $0.fin)) }
            let seuls = entiers.flatMap { retirer(melees, de: $0) }
            return (plusLong(seuls.filter { $0.duree >= 1 }) ?? plusLong(entiers)).map { Intervalle($0.debut, min($0.fin, $0.debut + Seuils.extrait)) }
        }
    }

    /// Ce qui reste d'un passage. `trous` est dans l'ordre du temps.
    private static func retirer(_ trous: [Intervalle], de passage: Intervalle) -> [Intervalle] {
        var debut = passage.debut, morceaux: [Intervalle] = []
        for t in trous where t.debut < passage.fin && passage.debut < t.fin {
            if t.debut > debut { morceaux.append(Intervalle(debut, t.debut)) }
            debut = t.fin
        }
        return debut < passage.fin ? morceaux + [Intervalle(debut, passage.fin)] : morceaux
    }
}
