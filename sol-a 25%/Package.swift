// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "AstralCoreChecks",
    platforms: [.iOS(.v15)],
    targets: [
        .target(name: "AstralCore", path: "Core"),
        .testTarget(name: "CoreTests", dependencies: ["AstralCore"], path: "Tests", resources: [.copy("Fixtures")])
    ]
)
