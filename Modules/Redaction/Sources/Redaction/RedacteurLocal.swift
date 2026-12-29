import CryptoKit
import Foundation
import Noyau

/// Rédige un compte rendu avec un petit modèle, en trois temps :
/// 1. parcours : la réunion est lue par morceaux, sujet par sujet ;
/// 2. vérification : chaque ligne trouvée est jugée seule, et le code cherche dans la réunion les mots qui la prouvent ;
/// 3. assemblage : doublons et lignes dépassées retirés, résumés relus, puis résumé court écrit à partir de ce qui reste.
/// Un petit modèle trouve bien mais range mal et invente des accords : il propose, la réplique décide.
public struct RedacteurLocal: Redacteur {
    /// Taille d'un morceau, en octets : six minutes de réunion environ. À dix minutes, le modèle fond les sujets
    /// et oublie des lignes. Plus court, il écrit davantage et prend plus de temps.
    /// Pas en tokens : la réunion se découpe au même endroit avec tous les modèles, et sans modèle.
    private static let morceau = 5400

    public init() {}

    public func rediger(
        _ transcription: Transcription, _ demande: DemandeDeRedaction, avec modele: any ModeleDeLangue,
        dans dossier: DossierReunion, _ avancement: Avancement
    ) throws -> CompteRendu {
        let noms = demande.noms.mapValues(Texte.nomSimple)
        let lecture = Lecture(transcription.visibles, noms: noms)
        guard !lecture.prises.isEmpty else { throw ErreurReunions.moteur(.reponseRefusee) }
        let etape = Etape(lecture: lecture, type: demande.modele, modele: modele)

        let morceaux = decouper(lecture)
        func fichier(_ rang: Int) -> DossierReunion.Fichier { .morceau(version: demande.version, numero: rang) }
        let empreintes = morceaux.map { Self.empreinte(etape.demandeDeParcours($0)) }
        var releves = morceaux.indices.map { rang -> Releve? in
            guard let garde = try? dossier.lire(Morceau.self, fichier(rang)), garde.empreinte == empreintes[rang] else { return nil }
            return garde.releve
        }
        let absents = morceaux.indices.filter { releves[$0] == nil }
        try etape.parcourir(Dictionary(uniqueKeysWithValues: absents.map { ($0, morceaux[$0]) }), { avancement(0.6 * $0) }) { rang, releve in
            releves[rang] = releve
            try dossier.ecrire(Morceau(empreinte: empreintes[rang], releve: releve), fichier(rang))
        }
        var tout = Releve()
        for r in releves.compactMap({ $0 }) { tout.ajouter(r) }
        tout.parties.sort { $0.debut < $1.debut }
        tout.parties = raccorder(tout, morceaux)
        let (lignes, sujets) = try etape.verifier(tout, morceaux) { avancement(0.6 + 0.35 * $0) }

        let (elements, remplaces, retours) = try etape.reunir(lignes)
        let parties = signaler(retours, dans: sujets.map { signaler($0, remplaces, lecture) }, lecture)
        avancement(0.95)
        let resume = try etape.resumer(parties, elements)
        avancement(1)
        return assembler(resume, parties, elements, lecture, demande, Etiquettes(noms), transcription.voix)
    }

    /// Un morceau déjà lu, et l'empreinte de ce qui a été demandé : autre texte, autres noms ou autre consigne, il est relu.
    private struct Morceau: Codable {
        let empreinte: String
        let releve: Releve
    }

    private static func empreinte(_ d: DemandeAuModele) -> String {
        SHA256.hash(data: Data((d.consigne + d.entree + d.grammaire).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Des morceaux égaux : un petit reste en fin de réunion serait lu sans son contexte.
    private func decouper(_ lecture: Lecture) -> [ClosedRange<Int>] {
        let tailles = lecture.prises.map { $0.ligne.utf8.count + 1 }
        let total = tailles.reduce(0, +)
        var voulus = (total + Self.morceau - 1) / Self.morceau
        // Quatre réponses s'écrivent aussi vite que deux.
        if voulus > 2 { voulus = max(voulus, 4) }
        var morceaux: [ClosedRange<Int>] = []
        var (debut, somme) = (1, 0)
        for (i, t) in tailles.enumerated() {
            somme += t
            if somme * voulus >= total * (morceaux.count + 1) {
                morceaux.append(debut...(i + 1))
                debut = i + 2
            }
        }
        return morceaux
    }

    /// Un sujet coupé entre deux morceaux est résumé deux fois : garder le plus long. Un sujet compris dans le précédent le répète.
    /// Les salutations et les anecdotes ne servent à rien, sauf si une ligne en sort.
    private func raccorder(_ releve: Releve, _ morceaux: [ClosedRange<Int>]) -> [Releve.Partie] {
        var parties: [Releve.Partie] = []
        for p in releve.parties {
            let vide = !releve.elements.contains { (p.debut...p.fin).contains($0.preuves[0]) }
            if vide, Texte.plat(p.titre).contient(/salutation|remerciement|bavardage|^pause|presence|^(fin|debut|cloture|ouverture) de (la )?(reunion|seance)/)
                || Texte.plat(p.titre + " " + p.texte).contient(/\b(blague|anecdote|plaisant\w*|raconte\w*)\b/) { continue }
            guard let d = parties.last else { parties.append(p); continue }
            if p.fin <= d.fin { continue }
            if morceaux.contains(where: { $0.lowerBound == p.debut }), min(d.fin - d.debut, p.fin - p.debut) < 4,
                !Texte.sujet(d.titre).isDisjoint(with: Texte.sujet(p.titre))
            {
                if p.fin - p.debut > d.fin - d.debut { parties[parties.count - 1] = p }
            } else {
                parties.append(p)
            }
        }
        return parties
    }

    /// Signale un choix changé plus tard, sur le sujet qui en parle et pas sur son voisin.
    private func signaler(_ partie: Releve.Partie, _ remplaces: [Remplacement], _ lecture: Lecture) -> Releve.Partie {
        var phrases = [partie.texte]
        for (ancien, nouveau) in remplaces
        where nouveau.genre == .decision && (partie.debut...partie.fin).contains(ancien.preuves[0]) && nouveau.preuves[0] > partie.fin
            && 2 * communs(ancien, partie, lecture) >= Texte.sujet(ancien.texte, sauf: lecture.motsDesNoms).count
        {
            let suite = nouveau.renoncement ? "Ce choix a été annulé ensuite." : "Ce point a changé ensuite : \(fermer(nouveau.texte))"
            if !phrases.contains(suite) { phrases.append(suite) }
        }
        var signalee = partie
        signalee.texte = phrases.joined(separator: " ")
        return signalee
    }

    /// Le premier choix n'a pas été relevé, ou son remplacement n'est pas sûr : le dire sans l'affirmer, sur le sujet qui en parle le plus.
    private func signaler(_ retours: [Releve.Element], dans parties: [Releve.Partie], _ lecture: Lecture) -> [Releve.Partie] {
        var signalees = parties
        for e in retours {
            let sujet = Texte.sujet(e.texte, sauf: lecture.motsDesNoms).count
            guard let i = parties.indices.filter({ parties[$0].fin < e.preuves[0] }).max(by: { communs(e, parties[$0], lecture) < communs(e, parties[$1], lecture) }),
                signalees[i].texte == parties[i].texte, 2 * communs(e, parties[i], lecture) >= sujet, communs(e, parties[i], lecture) >= min(2, max(sujet, 1)),
                e.renoncement ? !Controle.renonce(parties[i].texte) : Controle.seContredisent(parties[i].texte, e.texte), !parties[i].texte.contains(" ensuite")
            else { continue }
            signalees[i].texte += " Ce point est revenu ensuite : \(fermer(e.texte))"
        }
        return signalees
    }

    private func communs(_ e: Releve.Element, _ partie: Releve.Partie, _ lecture: Lecture) -> Int {
        Texte.sujet(e.texte, sauf: lecture.motsDesNoms).intersection(Texte.sujet(partie.titre + " " + partie.texte, sauf: lecture.motsDesNoms)).count
    }

    private func fermer(_ texte: String) -> String { texte.hasSuffix(".") ? texte : texte + "." }

    private func assembler(
        _ resume: String, _ parties: [Releve.Partie], _ elements: [Releve.Element], _ lecture: Lecture,
        _ demande: DemandeDeRedaction, _ etiquettes: Etiquettes, _ voix: [Int]
    ) -> CompteRendu {
        func poser(_ texte: String) -> String { etiquettes.poser(texte, voix: voix) }
        func instants(_ e: Releve.Element) -> [Double] { e.preuves.sorted().map { lecture.prises[$0 - 1].instant } }
        func lignes(_ genre: Releve.Genre) -> [Ligne] {
            elements.filter { $0.genre == genre }.map { Ligne(texte: poser($0.texte), preuves: instants($0), aVerifier: $0.doute) }
        }
        let taches = elements.filter { $0.genre == .tache }.map { e in
            let qui = lecture.responsable(e.qui, pres: e.preuves)
            return Tache(
                action: poser(e.texte), responsable: qui, echeance: e.quand, preuves: instants(e),
                aVerifier: e.doute)
        }
        return CompteRendu(
            version: demande.version, modele: demande.modele.id, revision: demande.revision, creeLe: .now, resume: poser(resume),
            sujets: parties.map { Sujet(titre: poser($0.titre), texte: poser($0.texte), debut: lecture.prises[$0.debut - 1].instant) }, decisions: lignes(.decision),
            questions: lignes(.question), taches: taches)
    }
}
