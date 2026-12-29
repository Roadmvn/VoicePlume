// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let noyau = Target.Dependency.product(name: "Noyau", package: "Noyau")
let doublures = Target.Dependency.product(name: "Doublures", package: "Noyau")
let lots = ["Capture", "Stockage", "Assemblage", "Preparation", "EcransSeance", "EcransReunions", "EcransFiche"]

let package = Package(
    name: "Application",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Reunions", targets: ["Reunions"])],
    dependencies: [.package(path: "../Noyau")] + lots.map { .package(path: "../\($0)") },
    targets: [
        // Tout ce qui se teste : services, fenêtres, menus, purge, sortie.
        .target(
            name: "Coquille",
            dependencies: lots.map { .product(name: $0, package: $0) } + [
                noyau, .product(name: "Apparence", package: "Noyau"), .product(name: "Export", package: "Stockage"),
            ],
            swiftSettings: strict),
        .executableTarget(name: "Reunions", dependencies: ["Coquille", noyau], swiftSettings: strict),

        // Jamais livrés. Un faux enregistreur qui écrit de vrais fichiers, et de quoi ouvrir les vraies fenêtres sans les montrer.
        .target(
            name: "BancApplication", dependencies: ["Coquille", noyau, doublures, .product(name: "Capture", package: "Capture")],
            swiftSettings: strict),
        // Dessine un vrai dossier de réunions dans des images.
        .executableTarget(name: "rendu-application", dependencies: ["BancApplication", "Coquille", noyau], swiftSettings: strict),
        // La vraie application, sans fenêtre visible ni appareil, interrogée par les tests.
        .executableTarget(
            name: "essai-coquille", dependencies: ["BancApplication", "Coquille", noyau], path: "Tests/essai-coquille",
            swiftSettings: strict),
        .testTarget(
            name: "CoquilleTests",
            dependencies: [
                "BancApplication", "Coquille", "essai-coquille", noyau, doublures, .product(name: "moteur-factice", package: "Noyau"),
                .product(name: "EcranInvisible", package: "Noyau"), .product(name: "Simulation", package: "Capture"),
            ] + lots.map { .product(name: $0, package: $0) },
            swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
