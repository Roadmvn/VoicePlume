// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FluidAudio",
    platforms: [.macOS(.v15)],
    products: [.library(name: "FluidAudio", targets: ["FluidAudio"])],
    targets: [
        // Les avertissements de ce code tiers cacheraient les nôtres.
        .target(name: "FluidAudio", dependencies: ["FastClusterWrapper"], swiftSettings: [.unsafeFlags(["-suppress-warnings"])]),
        .target(name: "FastClusterWrapper", exclude: ["README.md"]),
    ],
    cxxLanguageStandard: .cxx17
)
