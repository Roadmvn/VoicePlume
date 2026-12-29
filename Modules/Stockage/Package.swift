// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let doublures = Target.Dependency.product(name: "Doublures", package: "Noyau")

let package = Package(
    name: "Stockage",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Stockage", targets: ["Stockage"]),
        .library(name: "Export", targets: ["Export"]),
    ],
    dependencies: [.package(path: "../Noyau")],
    targets: [
        .target(name: "Stockage", dependencies: ["Noyau"], swiftSettings: strict),
        .target(name: "Export", dependencies: ["Noyau"], swiftSettings: strict),
        // Supprime une réunion, pour être tué en route par les tests. Jamais livré.
        .executableTarget(name: "suppression-essai", dependencies: ["Stockage"], path: "Tests/SuppressionEssai", swiftSettings: strict),
        .testTarget(name: "StockageTests", dependencies: ["Stockage", "suppression-essai", doublures], swiftSettings: strict),
        .testTarget(name: "ExportTests", dependencies: ["Export", doublures], swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
