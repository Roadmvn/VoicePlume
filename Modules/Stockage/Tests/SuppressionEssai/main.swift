import Foundation
import Stockage

// suppression-essai <dossier des réunions> <réunion>
let rangement = try RangementFichiers(racine: URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory))
try rangement.supprimer(UUID(uuidString: CommandLine.arguments[2])!)
