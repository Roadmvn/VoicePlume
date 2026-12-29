// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let noyau = Target.Dependency.product(name: "Noyau", package: "Noyau")

let package = Package(
    name: "Preparation",
    platforms: [.macOS(.v15)],
    products: [.library(name: "Preparation", targets: ["Preparation"])],
    dependencies: [.package(path: "../Noyau")],
    targets: [
        .target(name: "Preparation", dependencies: [noyau], swiftSettings: strict),
        // Pour les tests seulement, jamais livrés : un rangement sur disque, et un programme à tuer pendant qu'il travaille.
        .target(name: "Soutien", dependencies: [noyau], path: "Tests/Soutien", swiftSettings: strict),
        .executableTarget(
            name: "programme-d-essai", dependencies: ["Preparation", "Soutien", noyau], path: "Tests/programme-d-essai",
            swiftSettings: strict),
        .testTarget(
            name: "PreparationTests",
            dependencies: [
                "Preparation", "Soutien", "programme-d-essai", noyau, .product(name: "Doublures", package: "Noyau"),
                .product(name: "moteur-factice", package: "Noyau"),
            ],
            swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
