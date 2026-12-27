// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lumo",
    platforms: [.iOS(.v17)],
    products: [.library(name: "Lumo", targets: ["Lumo"])],
    targets: [.target(name: "Lumo")],
    swiftLanguageModes: [.v5]
)
