// swift-tools-version: 6.2

import PackageDescription

let approachableConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Skyline",
    platforms: [
        .iOS(.v26),
    ],
    products: [
        .library(name: "Skyline", targets: ["Skyline"]),
        .library(name: "SkylineWidget", targets: ["SkylineWidget"]),
    ],
    dependencies: [
        .package(path: "Core"),
    ],
    targets: [
        .target(
            name: "Skyline",
            dependencies: ["SkylineKit", .product(name: "SkylineCore", package: "Core")],
            swiftSettings: approachableConcurrency + [.defaultIsolation(MainActor.self)]
        ),
        .target(
            name: "SkylineWidget",
            dependencies: ["SkylineKit", .product(name: "SkylineCore", package: "Core")],
            swiftSettings: approachableConcurrency + [.defaultIsolation(MainActor.self)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-u", "-Xlinker", "_main"])]
        ),
        .target(
            name: "SkylineKit",
            dependencies: [.product(name: "SkylineCore", package: "Core")],
            swiftSettings: approachableConcurrency
        ),
    ]
)
