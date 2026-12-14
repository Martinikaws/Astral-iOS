// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (isolated iOS 15+ SwiftPM test harness; include Storage/*.swift, Pass/*.swift,
// Lyrics/*.swift, Lossless/*.swift, Automix/*.swift, Extensions/*.swift, and Diagnostics/*.swift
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
    ],
    targets: [
        .target(name: "AstralStorage", path: "Storage"),
        .target(name: "AstralPass", dependencies: ["AstralStorage"], path: "Pass"),
        .target(name: "AstralLyrics", path: "Lyrics"),
        .target(name: "AstralLossless", path: "Lossless"),
        .target(name: "AstralAutomix", path: "Automix"),
        .target(name: "AstralExtensions", path: "Extensions"),
        .target(name: "AstralDiagnostics", path: "Diagnostics"),
        .testTarget(
            name: "Agy2Tests",
            dependencies: ["AstralStorage", "AstralPass", "AstralLyrics", "AstralLossless", "AstralAutomix", "AstralExtensions", "AstralDiagnostics"],
            path: "Tests"
        ),
    ]
)
