// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "StatsBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "StatsBar", targets: ["StatsBar"])
    ],
    dependencies: [
        .package(url: "https://github.com/soffes/HotKey", from: "0.2.0")
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite",
            path: "Sources/CSQLite"
        ),
        .target(
            name: "CSMC",
            path: "Sources/CSMC",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "StatsBar",
            dependencies: [
                "CSQLite",
                "CSMC",
                .product(name: "HotKey", package: "HotKey")
            ],
            path: "Sources/StatsBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
