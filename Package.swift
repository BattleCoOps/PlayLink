// swift-tools-version: 6.0

import PackageDescription

let quiet: [CSetting] = [.unsafeFlags(["-w"])]

let package = Package(
    name: "PlayLink",
    platforms: [
        .iOS("26.0"),
    ],
    products: [
        .library(name: "PlayLink", targets: ["PlayLink"]),
    ],
    targets: [
        // App
        .target(
            name: "PlayLink",
            dependencies: ["ChiakiLib"]
        ),

        // Remote Play engine (chiaki-ng, AGPL-3.0)
        .target(
            name: "ChiakiLib",
            dependencies: ["CNanopb", "CJerasure", "CMbedTLS"],
            cSettings: [
                .define("CHIAKI_LIB_ENABLE_MBEDTLS"),
                .define("PB_C99_STATIC_ASSERT"),
                .headerSearchPath("src"),
                .headerSearchPath("generated"),
            ] + quiet
        ),

        // Protocol buffers (nanopb, zlib license)
        .target(
            name: "CNanopb",
            cSettings: [.define("PB_C99_STATIC_ASSERT")] + quiet
        ),

        // Forward error correction (jerasure + gf-complete, BSD)
        .target(
            name: "CJerasure",
            cSettings: quiet
        ),

        // Crypto (Mbed TLS 2.28, Apache-2.0)
        .target(
            name: "CMbedTLS",
            cSettings: [.headerSearchPath("library")] + quiet
        ),
    ],
    swiftLanguageModes: [.v5]
)
