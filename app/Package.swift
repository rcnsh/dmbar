// swift-tools-version: 6.2
// dmbar — Instagram DMs in the macOS menu bar.
// Copyright (C) 2026 Jacob Wiltshire
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version. See LICENSE.

import PackageDescription

let package = Package(
    name: "Dmbar",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Exact, so the sign_update that app/release.sh hands the update key
        // to is the one Package.resolved names.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "Dmbar",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Dmbar",
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "DmbarTests",
            dependencies: ["Dmbar"],
            path: "Tests/DmbarTests",
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ]
)
