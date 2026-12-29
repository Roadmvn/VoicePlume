import Accelerate
import Foundation
import Noyau
import llama

/// Qwen3.5 lu par llama.cpp, sur la puce graphique.
///
/// - Quatre réponses s'écrivent ensemble. À chaque mot, le modèle entier est relu en mémoire : autant le lire pour quatre.
///   Mesuré sur M4 : 52 ms par mot pour une réponse, 104 ms pour quatre. Deux ensemble ne font rien gagner.
/// - La consigne et le socle restent en mémoire d'une demande à l'autre. Qwen3.5 a des couches récurrentes : on ne peut pas
///   effacer la fin d'une lecture, seulement repartir d'une copie. Une suite est donc réservée à chacun.
/// - Chaque suite prend 50 Mo : six en tout.
public final class ModeleLlama: ModeleDeLangue {
    /// Relevé d'un appel, sans aucun contenu.
    public struct Releve: Sendable {
        public fileprivate(set) var reponses = 0, coupees = 0, lus = 0, ecrits = 0
        public fileprivate(set) var secondesLecture = 0.0, secondesEcriture = 0.0
    }

    public let contexte: Int
    public var releve: ((Releve) -> Void)?

    private struct EnCours {
        let rang: Int
        let suite: llama_seq_id
        let socle: [llama_token]
        let grammaire: UnsafeMutablePointer<llama_sampler>
        /// Places prises par l'entrée et la réponse la plus longue permise.
        let reserve: Int
        let maximum: Int
        var place: Int
        var suivant: llama_token
        var octets: [UInt8] = []
        var ecrits = 0
    }

    private static let ensemble = 4
    private static let parLot = 512
    private static let suiteDeLaConsigne = llama_seq_id(ensemble)
    private static let suiteDuSocle = llama_seq_id(ensemble + 1)

    private let modele: OpaquePointer
    private let calcul: OpaquePointer
    private let vocabulaire: OpaquePointer
    private let lot: OpaquePointer
    private let taille: Int
    private var consigneLue: [llama_token] = []
    private var socleLu: [llama_token] = []
    private var libres = (0..<llama_seq_id(ensemble)).map { $0 }

    public init(fichier: URL, contexte: Int = 16384) throws {
        // Le journal de llama.cpp part sur la sortie d'erreur, que d'autres programmes peuvent lire.
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
        var pm = llama_model_default_params()
        pm.n_gpu_layers = -1
        pm.load_mode = LLAMA_LOAD_MODE_MMAP
        guard let m = llama_model_load_from_file(fichier.path, pm) else { throw ErreurReunions.moteur(.modeleAbime) }
        var pc = llama_context_default_params()
        pc.n_ctx = UInt32(contexte)
        pc.n_batch = UInt32(Self.parLot)
        pc.n_ubatch = UInt32(Self.parLot)
        pc.n_seq_max = UInt32(Self.ensemble + 2)
        // Une prédiction par suite au lieu de 512 : le réglage d'origine réserve 490 Mo pour rien.
        pc.n_outputs_max = pc.n_seq_max
        pc.kv_unified = true  // la consigne est partagée entre les suites au lieu d'être recopiée
        pc.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_ENABLED  // obligatoire si le cache V est compressé
        pc.type_k = GGML_TYPE_Q8_0
        pc.type_v = GGML_TYPE_Q8_0
        guard let c = llama_init_from_model(m, pc) else {
            llama_model_free(m)
            throw ErreurReunions.moteur(.memoireInsuffisante)
        }
        guard let l = llama_batch_ext_init(c), let v = llama_model_get_vocab(m) else {
            llama_free(c)
            llama_model_free(m)
            throw ErreurReunions.moteur(.memoireInsuffisante)
        }
        (modele, calcul, lot, vocabulaire) = (m, c, l, v)
        taille = Int(llama_vocab_n_tokens(v))
        self.contexte = contexte
    }

    /// À libérer avant `exit` : llama.cpp s'arrête en erreur si la puce graphique garde un modèle ouvert.
    deinit {
        llama_batch_ext_free(lot)
        llama_free(calcul)
        llama_model_free(modele)
        llama_backend_free()
    }

    public func compter(_ texte: String) -> Int { tokens(texte).count }

    public func ecrire(
        consigne: String, entree: String, grammaire: String, maximum: Int, _ avancement: Avancement
    ) throws -> String {
        let demande = DemandeAuModele(consigne: consigne, entree: entree, grammaire: grammaire, maximum: maximum)
        let reponse = try ecrire([demande], avancement) { _, _ in }[0]
        guard reponse.complet else { throw ErreurReunions.moteur(.reponseRefusee) }
        return reponse.texte
    }

    public func ecrire(_ demandes: [DemandeAuModele], _ avancement: Avancement, finie: (Int, EcritDuModele) throws -> Void) throws -> [EcritDuModele] {
        var reponses = [EcritDuModele?](repeating: nil, count: demandes.count)
        var enCours: [EnCours] = []
        var releve = Releve()
        var prochaine = 0
        defer { for e in enCours { liberer(e) } }
        while prochaine < demandes.count || !enCours.isEmpty {
            let debut = ContinuousClock.now
            while prochaine < demandes.count, enCours.count < Self.ensemble,
                let e = try commencer(demandes[prochaine], prochaine, enCours, &releve)
            {
                enCours.append(e)
                prochaine += 1
            }
            let lu = ContinuousClock.now
            releve.secondesLecture += debut.duration(to: lu) / .seconds(1)

            // Ranger le mot choisi de chaque réponse, sortir celles qui sont finies.
            for i in enCours.indices.reversed() {
                let fini = llama_vocab_is_eog(vocabulaire, enCours[i].suivant)
                if fini || !ranger(&enCours[i]) {
                    let e = enCours.remove(at: i)
                    liberer(e)
                    releve.ecrits += e.ecrits
                    releve.reponses += 1
                    if !fini { releve.coupees += 1 }
                    let ecrit = EcritDuModele(texte: String(decoding: e.octets, as: UTF8.self), complet: fini)
                    reponses[e.rang] = ecrit
                    try finie(e.rang, ecrit)
                }
            }
            let partiel = enCours.reduce(Double(releve.reponses)) { $0 + Double($1.ecrits) / Double($1.maximum) }
            avancement(partiel / Double(demandes.count))
            guard !enCours.isEmpty else { continue }
            llama_batch_ext_clear(lot)
            for e in enCours { try ajouter(e.suivant, e.suite, e.place, prediction: true) }
            try calculer()
            for i in enCours.indices {
                enCours[i].place += 1
                enCours[i].suivant = try choisir(enCours[i].grammaire, Int32(i))
            }
            releve.secondesEcriture += lu.duration(to: .now) / .seconds(1)
        }
        self.releve?(releve)
        return reponses.compactMap { $0 }
    }

    // MARK: Une réponse

    /// Lit la demande et choisit le premier mot. `nil` : pas assez de place tant que d'autres réponses s'écrivent.
    private func commencer(_ d: DemandeAuModele, _ rang: Int, _ enCours: [EnCours], _ releve: inout Releve) throws -> EnCours? {
        // L'entrée passe sans marques spéciales : une réunion ne peut pas fermer son tour de parole et donner des ordres.
        // Le bloc <think> vide coupe la réflexion (gabarit officiel de Qwen3.5, enable_thinking=false).
        let consigne = tokens("<|im_start|>system\n\(d.consigne)<|im_end|>\n<|im_start|>user\n", marques: true)
        let entree = tokens(d.entree) + tokens("<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n", marques: true)
        let socle = d.socle.isEmpty ? [] : tokens(d.socle)
        let reserve = entree.count + d.maximum
        // Un texte partagé n'occupe qu'une fois la mémoire.
        let socles = Set(enCours.map(\.socle) + [socle]).reduce(0) { $0 + $1.count }
        // Une autre consigne attend que les réponses en cours soient finies.
        guard enCours.isEmpty || consigne == consigneLue, enCours.reduce(consigne.count + socles + reserve, { $0 + $1.reserve }) <= contexte
        else {
            if enCours.isEmpty { throw ErreurReunions.moteur(.tropLong) }
            return nil
        }
        let memoire = llama_get_memory(calcul)
        if socle != socleLu || consigne != consigneLue {
            _ = llama_memory_seq_rm(memoire, Self.suiteDuSocle, -1, -1)
            socleLu = []
        }
        if consigne != consigneLue {
            _ = llama_memory_seq_rm(memoire, Self.suiteDeLaConsigne, -1, -1)
            consigneLue = []
            try lire(consigne, suite: Self.suiteDeLaConsigne, depuis: 0)
            consigneLue = consigne
            releve.lus += consigne.count
        }
        if socle != socleLu {
            llama_memory_seq_cp(memoire, Self.suiteDeLaConsigne, Self.suiteDuSocle, -1, -1)
            try lire(socle, suite: Self.suiteDuSocle, depuis: consigne.count)
            socleLu = socle
            releve.lus += socle.count
        }
        guard let g = llama_sampler_init_grammar(vocabulaire, d.grammaire, "root") else { throw ErreurReunions.moteur(.interne) }
        var e = EnCours(
            rang: rang, suite: libres.removeLast(), socle: socle, grammaire: g, reserve: reserve, maximum: d.maximum,
            place: consigne.count + socle.count + entree.count, suivant: 0)
        do {
            llama_memory_seq_cp(memoire, socle.isEmpty ? Self.suiteDeLaConsigne : Self.suiteDuSocle, e.suite, -1, -1)
            try lire(entree, suite: e.suite, depuis: consigne.count + socle.count)
            e.suivant = try choisir(g, -1)
        } catch {
            liberer(e)
            throw error
        }
        releve.lus += entree.count
        return e
    }

    /// Ajoute le mot choisi à la réponse. Faux si elle est trop longue ou si elle tourne en rond.
    private func ranger(_ e: inout EnCours) -> Bool {
        guard e.ecrits < e.maximum else { return false }
        llama_sampler_accept(e.grammaire, e.suivant)
        var tampon = [CChar](repeating: 0, count: 256)
        let n = llama_token_to_piece(vocabulaire, e.suivant, &tampon, 256, 0, false)
        e.octets += tampon.prefix(Int(max(n, 0))).map { UInt8(bitPattern: $0) }
        e.ecrits += 1
        guard e.octets.last == 0x0A else { return true }
        // Une longue ligne déjà écrite : le modèle ne s'arrêtera plus.
        let lignes = e.octets.split(separator: 0x0A)
        return (lignes.last?.count ?? 0) <= 40 || !lignes.dropLast().contains(lignes.last!)
    }

    private func liberer(_ e: EnCours) {
        _ = llama_memory_seq_rm(llama_get_memory(calcul), e.suite, -1, -1)
        llama_sampler_free(e.grammaire)
        libres.append(e.suite)
    }

    // MARK: Calcul

    private func tokens(_ texte: String, marques: Bool = false) -> [llama_token] {
        let n = Int32(texte.utf8.count)
        var t = [llama_token](repeating: 0, count: Int(n) + 8)
        let k = llama_tokenize(vocabulaire, texte, n, &t, Int32(t.count), false, marques)
        return Array(t.prefix(Int(max(k, 0))))
    }

    private func lire(_ t: [llama_token], suite: llama_seq_id, depuis: Int) throws {
        for debut in stride(from: 0, to: t.count, by: Self.parLot) {
            llama_batch_ext_clear(lot)
            for i in debut..<min(debut + Self.parLot, t.count) { try ajouter(t[i], suite, depuis + i, prediction: i == t.count - 1) }
            try calculer()
        }
    }

    private func ajouter(_ t: llama_token, _ suite: llama_seq_id, _ place: Int, prediction: Bool) throws {
        var position = llama_pos(place)
        let rang = llama_batch_ext_add_token(lot, suite, t)
        guard rang >= 0 else { throw ErreurReunions.moteur(.interne) }
        _ = llama_batch_ext_set_pos(lot, rang, &position)
        if prediction { _ = llama_batch_ext_set_output_logits(lot, rang, true) }
    }

    private func calculer() throws {
        guard llama_process(calcul, LLAMA_PROCESS_TYPE_DECODE, lot) == 0 else { throw ErreurReunions.moteur(.memoireInsuffisante) }
    }

    /// Toujours le mot le plus probable : une même réunion donne toujours le même compte rendu.
    /// La grammaire ne contrôle que ce mot, puis les suivants s'il est refusé : contrôler les 248 000 mots
    /// à chaque pas prenait 10 ms par mot.
    private func choisir(_ g: UnsafeMutablePointer<llama_sampler>, _ rang: Int32) throws -> llama_token {
        guard let notes = llama_get_logits_ith(calcul, rang) else { throw ErreurReunions.moteur(.interne) }
        var meilleure: Float = 0
        var premier: vDSP_Length = 0
        vDSP_maxvi(notes, 1, &meilleure, &premier, vDSP_Length(taille))
        if let t = permis([llama_token(premier)], notes, g) { return t }
        let proches = (0..<taille).filter { notes[$0] > meilleure - 12 }.map { llama_token($0) }
        if let t = permis(proches, notes, g) ?? permis((0..<taille).map { llama_token($0) }, notes, g) { return t }
        throw ErreurReunions.moteur(.interne)
    }

    /// Le plus probable des mots donnés que la grammaire accepte.
    private func permis(
        _ candidats: [llama_token], _ notes: UnsafeMutablePointer<Float>, _ g: UnsafeMutablePointer<llama_sampler>
    ) -> llama_token? {
        var d = candidats.map { llama_token_data(id: $0, logit: notes[Int($0)], p: 0) }
        return d.withUnsafeMutableBufferPointer { b in
            var liste = llama_token_data_array(data: b.baseAddress, size: b.count, selected: -1, sorted: false)
            llama_sampler_apply(g, &liste)
            return UnsafeBufferPointer(start: liste.data, count: liste.size).filter { $0.logit > -.infinity }.max { $0.logit < $1.logit }?.id
        }
    }
}
