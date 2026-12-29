// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let apparence = Target.Dependency.product(name: "Apparence", package: "Noyau")
let doublures = Target.Dependency.product(name: "Doublures", package: "Noyau")

let package = Package(
    name: "EcransSeance",
    platforms: [.macOS(.v15)],
    products: [.library(name: "EcransSeance", targets: ["EcransSeance"])],
    dependencies: [.package(path: "../Noyau")],
    targets: [
        .target(name: "EcransSeance", dependencies: ["Noyau", apparence], swiftSettings: strict),
        // Services dont les essais et le rendu tiennent les commandes. Jamais livré.
        .target(name: "BancSeance", dependencies: ["EcransSeance", apparence, doublures], swiftSettings: strict),
        // Dessine chaque état de `BancSeance` dans un fichier, sans fenêtre visible. Jamais livré.
        .executableTarget(name: "rendu-seance", dependencies: ["BancSeance"], swiftSettings: strict),
        .testTarget(
            name: "EcransSeanceTests", dependencies: ["BancSeance", .product(name: "EcranInvisible", package: "Noyau")], swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
