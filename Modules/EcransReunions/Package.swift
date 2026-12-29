// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "EcransReunions",
    platforms: [.macOS(.v15)],
    products: [.library(name: "EcransReunions", targets: ["EcransReunions"])],
    dependencies: [.package(path: "../Noyau")],
    targets: [
        .target(
            name: "EcransReunions", dependencies: ["Noyau", .product(name: "Apparence", package: "Noyau")], swiftSettings: strict),
        // Dessine chaque état dans un fichier, sans ouvrir de fenêtre. Jamais livré.
        .executableTarget(
            name: "rendu-reunions",
            dependencies: [
                "EcransReunions", .product(name: "Apparence", package: "Noyau"), .product(name: "Doublures", package: "Noyau"),
            ],
            swiftSettings: strict),
        .testTarget(
            name: "EcransReunionsTests",
            dependencies: [
                "EcransReunions", "rendu-reunions", .product(name: "Doublures", package: "Noyau"),
                .product(name: "EcranInvisible", package: "Noyau"),
            ],
            swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
