// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "FaceCraftAI",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "FaceCraftAI",
            targets: ["FaceCraftAI"]
        ),
    ],
    targets: [
        .target(
            name: "FaceCraftAI",
            path: "Sources/FaceCraftAI"
        ),
    ],
    swiftLanguageModes: [.v5]
)
