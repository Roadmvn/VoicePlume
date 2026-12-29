import Foundation
import Noyau

/// Du son au compte rendu, puis les mesures. Faux si le résultat est moins bon que la référence gardée.
@MainActor func chaine(_ o: Options) async throws -> Bool {
    try dossierNeuf(o.sortie)
    let verite = try Verite.lire(o.sujet), banc = try Banc(o.sortie, o)
    let id = try banc.ajouter(o.sujet, verite), dossier = banc.catalogue.rangement.dossier(id)
    banc.atelier.demarrer()
    var echec: (any Error)?
    do { try await banc.attendre(id) } catch { echec = error }
    await banc.atelier.arreter()
    print("Réunion \(verite.id), \(minutes(dossier.duree(prise: 1))) de son\n")
    afficher(banc.releves)
    if let echec { throw echec }
    let fautes = try mesurer(dossier, verite, o)
    // À côté des dossiers de réunion : l'identifiant change à chaque essai.
    for nom in [DossierReunion.Fichier.transcription.chemin, DossierReunion.Sous.comptesRendus.rawValue]
    where FileManager.default.fileExists(atPath: dossier.url.appending(path: nom).path) {
        try FileManager.default.createSymbolicLink(
            atPath: o.sortie.appending(path: nom).path, withDestinationPath: "\(id.uuidString)/\(nom)")
    }
    var reference = try Reference(o.reference)
    return try reference.juger(verite.id, fautes, garder: o.garder)
}

func mesurer(_ dossier: DossierReunion, _ verite: Verite, _ o: Options) throws -> [String: Int] {
    let transcription = try dossier.lire(Transcription.self, .transcription), controle = try dossier.lire(Controle.self, .controle)
    let noms = Qualite.noms(transcription, verite), separation = try dossier.lire(Separation.self, .separation)
    // Aucune réunion d'essai n'a les deux.
    let (groupe, personnes) = verite.eloignes.isEmpty ? ("anglais", verite.anglophones) : ("loin du Mac", verite.eloignes)
    var fautes: [String: Int] = [:], aPart = (faux: 0, total: 0)

    for (piste, nom, mesure) in [(Piste.autres, "son du Mac", "visio"), (.moi, "micro", "micro")] {
        let attendus = verite.repliques.filter { $0.piste == piste }
            .flatMap { p in Qualite.mots(p.texte).map { (mot: $0, aPart: personnes.contains(p.qui)) } }
        let lus = Qualite.mots(transcription.visibles.filter { $0.piste == piste }.map(\.texte).joined(separator: " "))
        let faux = Qualite.fautes(attendus, lus), voix = Qualite.bienAttribuees(transcription, piste, verite, noms)
        fautes["mots faux, \(mesure)"] = faux.toutes
        fautes["prises de parole mal attribuées" + (piste == .moi ? ", micro" : "")] = voix.total - voix.justes
        aPart = (aPart.faux + faux.aPart, aPart.total + attendus.count { $0.aPart })
        let trouvees = separation.variantes(piste).map(\.nombreDeVoix), vraies = verite.participants.count { $0.piste == piste }
        print("Mots faux, \(nom) : \(part(faux.toutes, attendus.count))")
        print("Voix du \(nom) : \(trouvees) trouvées pour \(vraies)")
        print("Prises de parole bien attribuées, \(nom) : \(part(voix.justes, voix.total))")
    }
    if aPart.total > 0 {
        fautes["mots faux, \(groupe)"] = aPart.faux
        print("Mots faux, \(groupe) : \(part(aPart.faux, aPart.total))")
    }
    print("Voix nommées : " + noms.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))
    print("Échos masqués : \(transcription.repliques.count(where: \.echo))")
    let raisons = Dictionary(grouping: controle.aRelire, by: \.raison).map { "\($0.value.count) \($0.key.rawValue)" }.sorted()
    print("À relire : \(raisons.isEmpty ? "rien" : raisons.joined(separator: ", ")). Pistes vides : \(controle.pistesVides.map(\.rawValue))")

    guard dossier.existe(.compteRendu(version: 1)) else {
        guard o.manifeste.redactions.isEmpty else { throw ErreurEssai(raison: "moteur-texte est là, mais aucun compte rendu n'est écrit.") }
        print("Pas de compte rendu : arrêt à la transcription.")
        return fautes
    }
    let points = try Points.noter(dossier.url(.compteRendu(version: 1)), o.sujet.appending(path: "verite.json"), noms, avec: o.noter)
    fautes["points oubliés"] = points.attendues - points.trouvees
    fautes["points inventés"] = points.inventees
    print("Points trouvés : \(points.trouvees) sur \(points.attendues), \(points.inventees) inventés, \(points.enDouble) en double")
    return fautes
}

// MARK: Affichage

func afficher(_ releves: [Releve]) {
    func ligne(_ cases: [String]) -> String {
        zip(cases, [26, 9, 10, 10, 12, 8, 9]).map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) }.joined()
    }
    print(ligne(["Étape", "Durée", "Mémoire", "Neural", "Verrouillée", "Libre", "Messages"]))
    for r in releves {
        print(ligne([
            r.nom, String(format: "%.1f s", r.secondes), r.mesure.map { "\($0.picMo) Mo" } ?? "arrêté", r.mesure.map { "\($0.picNeuralMo) Mo" } ?? "",
            "+\(r.verrouilleMo) Mo", "\(Int(r.libre * 100)) %", "\(r.avancements)",
        ]))
    }
    print(String(format: "Total %@\n", minutes(releves.reduce(0) { $0 + $1.secondes })))
}

private func minutes(_ secondes: Double) -> String { "\(Int(secondes) / 60) min \(Int(secondes) % 60) s" }

private func part(_ nombre: Int, _ total: Int) -> String {
    "\(nombre) sur \(total)" + (total > 0 ? String(format: ", %.1f %%", 100 * Double(nombre) / Double(total)) : "")
}
