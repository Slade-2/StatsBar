// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "StatsBar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "StatsBar", targets: ["StatsBar"])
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
            dependencies: ["CSQLite", "CSMC"],
            path: "Sources/StatsBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
