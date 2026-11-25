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
        .package(url: "https://github.com/soffes/HotKey", from: "0.2.0"),
        .package(url: "https://github.com/goodolclint/swift-soc-metrics", from: "0.4.0")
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
        .target(name: "JayceMouseCore"),
        .target(
            name: "DockSwipeBridge",
            linkerSettings: [.linkedFramework("CoreGraphics"), .linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "StatsBar",
            dependencies: [
                "CSQLite",
                "CSMC",
                "JayceMouseCore",
                "DockSwipeBridge",
                .product(name: "HotKey", package: "HotKey"),
                .product(name: "SoCMetrics", package: "swift-soc-metrics")
            ],
            path: "Sources/StatsBar",
            exclude: ["Mouse/LICENSE-JayceMouse"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
