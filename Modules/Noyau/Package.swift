// swift-tools-version: 6.2
import PackageDescription

// Contrats communs à tous les modules. Aucune dépendance externe.
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "Noyau",
    platforms: [.macOS(.v15)],
    products: [
        // Données, fichiers, protocole des moteurs, protocoles des services.
        .library(name: "Noyau", targets: ["Noyau"]),
        // Couleurs et petits éléments partagés par les écrans.
        .library(name: "Apparence", targets: ["Apparence"]),
        // Faux services, exemples et petit disque, pour travailler sans attendre les autres modules. Jamais livré.
        .library(name: "Doublures", targets: ["Doublures"]),
        // Lit et presse un écran jamais affiché, dans les essais. Jamais livré.
        .library(name: "EcranInvisible", targets: ["EcranInvisible"]),
        .executable(name: "moteur-factice", targets: ["moteur-factice"]),
    ],
    targets: [
        .target(name: "Noyau", swiftSettings: strict),
        .target(name: "Apparence", dependencies: ["Noyau"], swiftSettings: strict),
        .target(name: "Doublures", dependencies: ["Noyau"], swiftSettings: strict),
        .target(name: "EcranInvisible", swiftSettings: strict),
        .executableTarget(name: "moteur-factice", dependencies: ["Noyau", "Doublures"], swiftSettings: strict),
        .testTarget(name: "NoyauTests", dependencies: ["Noyau", "Doublures", "moteur-factice"], swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
