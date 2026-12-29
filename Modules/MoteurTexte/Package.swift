// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let noyau = Target.Dependency.product(name: "Noyau", package: "Noyau")

let package = Package(
    name: "MoteurTexte",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "moteur-texte", targets: ["moteur-texte"]), .library(name: "Llama", targets: ["Llama"])],
    dependencies: [.package(path: "../Noyau"), .package(path: "../Redaction")],
    targets: [
        .binaryTarget(name: "llama", path: "Briques/llama.xcframework"),
        .target(name: "Llama", dependencies: [noyau, "llama"], swiftSettings: strict),
        .executableTarget(
            name: "moteur-texte", dependencies: [noyau, "Redaction", "Llama", "llama"], swiftSettings: strict,
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(
            name: "MoteurTexteTests", dependencies: ["moteur-texte", noyau, .product(name: "Doublures", package: "Noyau")],
            swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
