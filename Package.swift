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
        .executableTarget(
            name: "StatsBar",
            path: "Sources/StatsBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
