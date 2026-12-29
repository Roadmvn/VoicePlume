// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let noyau = Target.Dependency.product(name: "Noyau", package: "Noyau")

let package = Package(
    name: "MoteurSon",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "moteur-son", targets: ["moteur-son"])],
    dependencies: [
        .package(path: "../Noyau"), .package(path: "../Paroles"), .package(path: "../Assemblage"),
        // Pour les tests seulement : ils lancent le programme comme l'application le fait.
        .package(path: "../Preparation"),
    ],
    targets: [
        .executableTarget(name: "moteur-son", dependencies: [noyau, "Paroles", "Assemblage"], swiftSettings: strict),
        .testTarget(
            name: "MoteurSonTests",
            dependencies: ["moteur-son", noyau, "Paroles", "Assemblage", "Preparation", .product(name: "Doublures", package: "Noyau")],
            swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
