// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "EcransFiche",
    platforms: [.macOS(.v15)],
    products: [.library(name: "EcransFiche", targets: ["EcransFiche"])],
    dependencies: [.package(path: "../Noyau")],
    targets: [
        .target(
            name: "EcransFiche",
            dependencies: [.product(name: "Noyau", package: "Noyau"), .product(name: "Apparence", package: "Noyau")],
            swiftSettings: strict),
        // Dessine chaque état dans une image. Jamais livré.
        .executableTarget(
            name: "rendu-fiche",
            dependencies: ["EcransFiche", .product(name: "Doublures", package: "Noyau")],
            swiftSettings: strict + [.defaultIsolation(MainActor.self)]),
        .testTarget(
            name: "EcransFicheTests",
            dependencies: [
                "EcransFiche", "rendu-fiche", .product(name: "Doublures", package: "Noyau"),
                .product(name: "EcranInvisible", package: "Noyau"),
            ],
            swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
