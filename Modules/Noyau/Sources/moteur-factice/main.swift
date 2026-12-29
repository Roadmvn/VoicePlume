import Doublures
import Foundation
import Noyau

// Moteur sans modèle : suit le vrai protocole et écrit les résultats d'exemple.
// Pour essayer la file, le lancement et le bac à sable sans attendre les vrais moteurs.
// Un moteur ne reçoit aucune variable choisie : la consigne d'essai est dans le fichier `factice.txt` du dossier des modèles.
// muet : vit sans jamais avancer. fige : plus aucun message. tombe : disparaît. Un code d'échec : l'annonce.
// table : les voix d'une réunion autour d'une table.

// Comme llama.cpp, plante si le programme se ferme par `exit` : prouve que ServiceMoteur ne l'appelle jamais.
atexit { abort() }

await ServiceMoteur.servir(signeDeVie: 0.05) { appel, dire in
    let consigne = (try? String(contentsOf: appel.modeles.appending(path: "factice.txt"), encoding: .utf8)) ?? ""
    dire(.avancement(0.5))
    if consigne == "tombe" { kill(getpid(), SIGKILL) }
    if consigne == "fige" { kill(getpid(), SIGSTOP) }
    // Le signal n'arrête pas le fil aussitôt : sans cette attente, le programme finirait son travail.
    if ["muet", "tombe", "fige"].contains(consigne) { try await Task.sleep(for: .seconds(3600)) }
    if let code = CodeEchec(rawValue: consigne) { throw ErreurReunions.moteur(code) }

    switch appel.demande {
    case .chauffer:
        if !appel.manifeste.fichiers.isEmpty {
            try appel.manifeste.verifier([appel.manifeste.transcription], dans: appel.modeles)
        }
    case .transcrire(let dossier):
        try dossier.ecrire(consigne == "table" ? Exemples.motsDeTable : Exemples.mots, .mots)
    case .separer(let dossier, _):
        let table = consigne == "table"
        try dossier.ecrire(table ? Exemples.separationDeTable : Exemples.separation, .separation)
        try dossier.ecrire(table ? Exemples.controleDeTable : Exemples.controle, .controle)
        try dossier.ecrire(table ? Exemples.transcriptionDeTable : Exemples.transcription, .transcription)
    case .rediger(let dossier, let demande):
        let c = Exemples.compteRendu
        try dossier.ecrire(
            CompteRendu(
                version: demande.version, modele: demande.modele.id, revision: demande.revision, creeLe: .now, resume: c.resume,
                sujets: c.sujets, decisions: c.decisions, questions: c.questions, taches: c.taches),
            .compteRendu(version: demande.version))
    case .repondre(let question):
        dire(.reponse(question.passages.first.map { .trouvee(texte: $0.texte, preuves: [$0]) } ?? .pasTrouve))
    }
    dire(.avancement(1))
}
