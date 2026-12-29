import Assemblage
import Noyau
import Paroles

await ServiceMoteur.servir { appel, dire in
    let (modeles, m) = (appel.modeles, appel.manifeste)
    let avancer: Avancement = { dire(.avancement($0)) }
    switch appel.demande {
    case .chauffer:
        try m.verifier([m.transcription, m.voix], dans: modeles)
        avancer(0.2)
        _ = try TranscripteurParakeet(modeles: modeles, m)
        avancer(0.9)
        _ = try SeparateurPyannote(modeles: modeles, m)
    case .transcrire(let dossier):
        let garde = try surveiller(dossier, dire)
        defer { garde.cancel() }
        // Avant d'ouvrir les modèles : un son illisible ou un disque plein se dit tout de suite.
        try preparer(dossier, PreparateurWav())
        avancer(0.1)
        try await transcrire(dossier, try TranscripteurParakeet(modeles: modeles, m), avancer)
    case .separer(let dossier, let vocabulaire):
        let garde = try surveiller(dossier, dire)
        defer { garde.cancel() }
        try await separer(dossier, try SeparateurPyannote(modeles: modeles, m), AssembleurStandard(), vocabulaire, avancer)
    case .rediger, .repondre:
        throw ErreurReunions.moteur(.interne)
    }
}
