// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (isolated iOS 15+ / macOS 12+ SwiftPM unit-test harness for pure UI logic in
// `UI/Logic/*.swift`; `sol-c 25%/Build/project.yml` compiles `UI/**` into the app target and
// excludes `**/Package.swift` and `**/Tests/**`).

import PackageDescription

let package = Package(
    name: "AstralUILogicChecks",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "AstralUILogic", targets: ["AstralUILogic"])
    ],
    targets: [
        .target(name: "AstralUILogic", path: "UI/Logic"),
        .testTarget(
            name: "Agy1Tests",
            dependencies: ["AstralUILogic"],
            path: "Tests"
        )
    ]
)
