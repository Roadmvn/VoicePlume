import Foundation

// Toute la préparation d'une réunion, sans écran ni capture : même rangement, même file et mêmes moteurs que l'application.
setvbuf(stdout, nil, _IOLBF, 0)
do {
    guard CommandLine.arguments.count > 2 else { throw ErreurEssai(raison: Options.usage) }
    let options = try Options(Array(CommandLine.arguments.dropFirst(2)))
    let reussi =
        switch CommandLine.arguments[1] {
        case "chaine": try await chaine(options)
        case "coupures": try await coupures(options)
        case "questions": try await questions(options)
        default: throw ErreurEssai(raison: Options.usage)
        }
    exit(reussi ? 0 : 1)
} catch {
    print((error as? ErreurEssai)?.raison ?? "ÉCHEC : \(error)")
    exit(2)
}
