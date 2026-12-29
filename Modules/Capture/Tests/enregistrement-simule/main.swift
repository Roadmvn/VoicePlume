import Capture
import Foundation
import Noyau
import Simulation

// Enregistre un son de synthèse et annonce la durée écrite, jusqu'à être tué. Pour l'essai de l'arrêt forcé.
let enregistreur = EnregistreurMac(MaterielSimule())
_ = try await enregistreur.demarrer(
    dans: DossierReunion(URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)), prise: 1, micro: nil, visio: nil,
    sonDuMac: true)
while true {
    FileHandle.standardOutput.write(Data("\(enregistreur.niveaux.duree)\n".utf8))
    try await Task.sleep(for: .milliseconds(100))
}
