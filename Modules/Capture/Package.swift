// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let doublures = Target.Dependency.product(name: "Doublures", package: "Noyau")

let package = Package(
    name: "Capture",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Capture", targets: ["Capture"]),
        // Contrôle devant l'écran : ouvre le micro et le son du Mac. Jamais livré.
        .executable(name: "essai-capture", targets: ["essai-capture"]),
        // Pour les tests d'Application. Jamais livré.
        .library(name: "Simulation", targets: ["Simulation"]),
    ],
    dependencies: [.package(path: "../Noyau")],
    targets: [
        // « function-effects » refuse à la compilation toute allocation et tout verrou dans le rappel audio.
        .target(
            name: "CAnneau",
            cSettings: [.enableWarning("all"), .enableWarning("function-effects"), .treatAllWarnings(as: .error)],
            linkerSettings: [.linkedFramework("CoreAudio")]),
        .target(name: "Capture", dependencies: ["CAnneau", "Noyau"], swiftSettings: strict),
        .executableTarget(name: "essai-capture", dependencies: ["Capture", "Noyau"], swiftSettings: strict),
        // Un Mac imaginaire : les tests n'ouvrent ni micro ni son du Mac.
        .target(name: "Simulation", dependencies: ["CAnneau", "Capture", "Noyau"], path: "Tests/Simulation", swiftSettings: strict),
        // Enregistre un son de synthèse jusqu'à être tué.
        .executableTarget(
            name: "enregistrement-simule", dependencies: ["Capture", "Noyau", "Simulation"], path: "Tests/enregistrement-simule",
            swiftSettings: strict),
        .testTarget(
            name: "CaptureTests", dependencies: ["Capture", "Noyau", "Simulation", "enregistrement-simule", doublures], swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
