// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PlayLink",
    platforms: [
        .iOS(.v18),
    ],
    products: [
        .library(name: "PlayLink", targets: ["PlayLink"]),
    ],
    targets: [
        .target(name: "PlayLink"),
    ],
    swiftLanguageModes: [.v5]
)
