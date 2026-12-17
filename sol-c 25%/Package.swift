// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (isolated iOS 15+ SwiftPM test harness; include Storage/*.swift, Pass/*.swift,
// Lyrics/*.swift, Lossless/*.swift, Automix/*.swift, Extensions/*.swift, Diagnostics/*.swift,
// SponsorBlock/*.swift, Recap/*.swift and Downloads/*.swift
// in the iOS 15+ Xcode app target, excluding Package.swift and Tests/)

import PackageDescription

let package = Package(
    name: "AstralAgy2Checks",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "AstralStorage", targets: ["AstralStorage"]),
        .library(name: "AstralPass", targets: ["AstralPass"]),
        .library(name: "AstralLyrics", targets: ["AstralLyrics"]),
        .library(name: "AstralLossless", targets: ["AstralLossless"]),
        .library(name: "AstralAutomix", targets: ["AstralAutomix"]),
        .library(name: "AstralExtensions", targets: ["AstralExtensions"]),
        .library(name: "AstralDiagnostics", targets: ["AstralDiagnostics"]),
        .library(name: "AstralSponsorBlock", targets: ["AstralSponsorBlock"]),
        .library(name: "AstralRecap", targets: ["AstralRecap"]),
        .library(name: "AstralDownloads", targets: ["AstralDownloads"]),
        .library(name: "AstralNearby", targets: ["AstralNearby"]),
        .library(name: "AstralDistribution", targets: ["AstralDistribution"]),
    ],
    targets: [
        .target(name: "AstralStorage", path: "Storage"),
        .target(name: "AstralPass", dependencies: ["AstralStorage"], path: "Pass"),
        .target(name: "AstralLyrics", path: "Lyrics"),
        .target(name: "AstralLossless", dependencies: ["AstralStorage"], path: "Lossless"),
        .target(name: "AstralAutomix", dependencies: ["AstralStorage"], path: "Automix"),
        .target(name: "AstralExtensions", path: "Extensions"),
        .target(name: "AstralDiagnostics", path: "Diagnostics"),
        .target(name: "AstralSponsorBlock", path: "SponsorBlock"),
        .target(name: "AstralRecap", dependencies: ["AstralStorage"], path: "Recap"),
        .target(name: "AstralDownloads", dependencies: ["AstralStorage"], path: "Downloads"),
        .target(name: "AstralNearby", path: "Nearby"),
        .target(name: "AstralDistribution", path: "Distribution"),
        .testTarget(
            name: "Agy2Tests",
            dependencies: ["AstralStorage", "AstralPass", "AstralLyrics", "AstralLossless", "AstralAutomix", "AstralExtensions", "AstralDiagnostics", "AstralSponsorBlock", "AstralRecap", "AstralDownloads", "AstralNearby", "AstralDistribution"],
            path: "Tests"
        ),
    ]
)
