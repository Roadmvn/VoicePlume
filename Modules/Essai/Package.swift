// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let noyau = Target.Dependency.product(name: "Noyau", package: "Noyau")

let package = Package(
    name: "Essai",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "essai", targets: ["essai"])],
    dependencies: [.package(path: "../Noyau"), .package(path: "../Stockage"), .package(path: "../Preparation")],
    targets: [
        .executableTarget(
            name: "essai", dependencies: [noyau, .product(name: "Stockage", package: "Stockage"), "Preparation"], swiftSettings: strict),
        .testTarget(
            name: "EssaiTests",
            dependencies: [
                "essai", noyau, .product(name: "Doublures", package: "Noyau"), .product(name: "moteur-factice", package: "Noyau"),
            ],
            swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
