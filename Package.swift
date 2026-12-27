// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChatAPI",
    platforms: [.iOS(.v17)],
    products: [.library(name: "ChatAPI", targets: ["ChatAPI"])],
    targets: [.target(name: "ChatAPI")],
    swiftLanguageModes: [.v5]
)
