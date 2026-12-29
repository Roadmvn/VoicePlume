// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "Redaction", platforms: [.macOS(.v15)],
  products: [.library(name: "Redaction", targets: ["Redaction"])],
  dependencies: [.package(path: "../Noyau")],
  targets: [.target(name: "Redaction", dependencies: ["Noyau"]),
    .testTarget(name: "RedactionTests", dependencies: ["Redaction", .product(name: "Doublures", package: "Noyau")])])
