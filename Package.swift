// swift-tools-version: 6.0
// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import PackageDescription

let package = Package(
    name: "ChronoCar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ChronoCarCore",
            targets: ["ChronoCarCore"]
        ),
        .executable(
            name: "ChronoCarApp",
            targets: ["ChronoCarApp"]
        )
    ],
    targets: [
        .target(
            name: "ChronoCarCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "ChronoCarApp",
            dependencies: ["ChronoCarCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "ChronoCarCoreTests",
            dependencies: ["ChronoCarCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
