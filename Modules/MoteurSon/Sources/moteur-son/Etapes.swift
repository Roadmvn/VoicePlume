import Foundation
import Noyau

// Le travail de moteur-son dans le dossier d'une réunion. Une piste absente ou muette donne une piste vide, pas un échec :
// le contrôle la signale dans `pistesVides`.

func preparer(_ dossier: DossierReunion, _ preparateur: some PreparateurDeSon) throws {
    let prises = Piste.allCases.map { dossier.prises($0) }
    // Sans aucune prise, une réunion sans texte passerait pour transcrite.
    guard prises.contains(where: { !$0.isEmpty }) else { throw ErreurReunions.moteur(.sonIllisible) }
    for (piste, siennes) in zip(Piste.allCases, prises) {
        for prise in siennes { try verifierLeFormat(prise.fichier) }
        _ = try preparateur.preparer(siennes, vers: dossier.url(.prepare(piste)))
    }
}

/// Un son d'un autre format se lirait comme du bruit, sans aucune erreur. Un fichier plus court que l'en-tête vient d'un
/// enregistrement coupé dès le départ : il ne contient rien.
private func verifierLeFormat(_ caf: URL) throws {
    guard let debut = try? FileHandle(forReadingFrom: caf).read(upToCount: FormatSon.enTete.count) ?? Data(), FormatSon.enTete.starts(with: debut)
    else { throw ErreurReunions.moteur(.sonIllisible) }
}

/// De 0,1 à 1 : la préparation des pistes vient avant.
func transcrire(_ dossier: DossierReunion, _ transcripteur: some Transcripteur, _ avancement: @escaping Avancement) async throws {
    let moi = try await transcripteur.transcrire(dossier.url(.prepare(.moi))) { avancement(0.1 + 0.45 * $0) }
    let autres = try await transcripteur.transcrire(dossier.url(.prepare(.autres))) { avancement(0.55 + 0.45 * $0) }
    try dossier.ecrire(MotsTranscrits(moi: moi, autres: autres), .mots)
}

/// Une piste après l'autre, chacune avec ses propres voix : la mémoire des deux calculs ne s'ajoute pas.
func separer(
    _ dossier: DossierReunion, _ separateur: some SeparateurDeVoix, _ assembleur: some Assembleur, _ vocabulaire: [Terme],
    _ avancement: @escaping Avancement
) async throws {
    let transcrits = try dossier.lire(MotsTranscrits.self, .mots)
    let repetitions = try assembleur.repetitions(
        transcrits, son: SonPrepare(moi: dossier.url(.prepare(.moi)), autres: dossier.url(.prepare(.autres))))
    let mots = assembleur.completer(transcrits, repetitions: repetitions)
    try dossier.ecrire(mots, .mots)
    let parlees = Piste.allCases.filter { !mots[$0].paroles.isEmpty }
    var voix: [Piste: VoixSeparees] = [:]
    for (rang, piste) in parlees.enumerated() {
        voix[piste] = try await separateur.separer(dossier.url(.prepare(piste)), sans: piste == .moi ? repetitions : []) {
            avancement(0.9 * (Double(rang) + $0) / Double(parlees.count))
        }
    }
    let separation = assembleur.reunir(distance: voix[.autres] ?? .vide, micro: voix[.moi] ?? .vide, mots, repetitions: repetitions)
    for piste in parlees {
        let son = try SonWav(dossier.url(.prepare(piste)))
        for passage in Set(separation.variantes(piste).flatMap(\.extraits.values)) {
            try son.extraire(passage, vers: dossier.url(.extrait(piste, passage)))
        }
    }
    let transcription = assembleur.assembler(mots, separation, vocabulaire: vocabulaire)
    try dossier.ecrire(separation, .separation)
    try dossier.ecrire(assembleur.controler(mots, separation, transcription), .controle)
    // En dernier : sa présence dit à l'application que l'étape est finie, et le contrôle doit déjà être là.
    try dossier.ecrire(transcription, .transcription)
}
