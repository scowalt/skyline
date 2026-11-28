// swift-tools-version: 6.2

import PackageDescription

let approachableConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Core",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "SkylineCore", targets: ["SkylineCore"]),
    ],
    targets: [
        .target(name: "SkylineCore", swiftSettings: approachableConcurrency),
        .testTarget(
            name: "SkylineCoreTests",
            dependencies: ["SkylineCore"],
            swiftSettings: approachableConcurrency
        ),
    ]
)
