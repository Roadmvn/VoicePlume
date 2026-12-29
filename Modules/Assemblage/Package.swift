// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "Assemblage",
    platforms: [.macOS(.v15)],
    products: [.library(name: "Assemblage", targets: ["Assemblage"])],
    dependencies: [.package(path: "../Noyau")],
    targets: [
        .target(name: "Assemblage", dependencies: ["Noyau"], swiftSettings: strict),
        .testTarget(name: "AssemblageTests", dependencies: ["Assemblage", "Noyau"], exclude: ["mots"], swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
