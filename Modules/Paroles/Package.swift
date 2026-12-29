// swift-tools-version: 6.2
import PackageDescription

// Mode Swift 5 : les types de FluidAudio ne sont pas tous prévus pour les contrôles de Swift 6.
let reglages: [SwiftSetting] = [.swiftLanguageMode(.v5), .treatAllWarnings(as: .error)]

let package = Package(
    name: "Paroles",
    platforms: [.macOS(.v15)],
    products: [.library(name: "Paroles", targets: ["Paroles"])],
    dependencies: [.package(path: "../Noyau"), .package(path: "../FluidAudio")],
    targets: [
        .target(name: "Paroles", dependencies: ["Noyau", "FluidAudio"], swiftSettings: reglages),
        .testTarget(name: "ParolesTests", dependencies: ["Paroles", "Noyau", "FluidAudio"], swiftSettings: reglages),
    ]
)
