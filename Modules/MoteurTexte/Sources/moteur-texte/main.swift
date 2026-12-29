import Foundation
import Llama
import Noyau
import Redaction

await ServiceMoteur.servir { appel, dire in
    guard let choix = appel.manifeste.redaction() else { throw ErreurReunions.moteur(.modeleAbsent) }
    func ouvrir() throws -> ModeleLlama {
        let fichier = appel.modeles.appending(path: choix.chemin)
        // llama.cpp ne distingue pas un fichier absent d'un fichier abîmé.
        guard FileManager.default.fileExists(atPath: fichier.path) else { throw ErreurReunions.moteur(.modeleAbsent) }
        return try ModeleLlama(fichier: fichier, contexte: choix.contexte)
    }
    let avancer = parPourCent { dire(.avancement($0)) }
    switch appel.demande {
    case .chauffer:
        // Sans ouvrir le modèle : 2,7 Go à lire pour rien.
        try appel.manifeste.verifier([choix.chemin], dans: appel.modeles)
        avancer(0.5)
        try preparerLaPuceGraphique()
    case .rediger(let dossier, let demande):
        let garde = try surveiller(dossier, dire)
        defer { garde.cancel() }
        let transcription = try dossier.lire(Transcription.self, .transcription)
        let compteRendu = try RedacteurLocal().rediger(transcription, demande, avec: ouvrir(), dans: dossier, avancer)
        try dossier.ecrire(compteRendu, .compteRendu(version: demande.version))
    case .repondre(let question):
        dire(.reponse(try RedacteurLocal().repondre(question, avec: ouvrir())))
    case .transcrire, .separer:
        throw ErreurReunions.moteur(.interne)
    }
}
