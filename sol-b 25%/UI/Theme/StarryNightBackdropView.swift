// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

private struct StarSpec {
    let xFraction: Double
    let yFraction: Double
    let radius: CGFloat
    let minAlpha: Double
    let maxAlpha: Double
    let cycles: Int
    let phase: Double
}

private struct ShootingStarSpec {
    let startCycle: Double
    let durationCycle: Double
    let startXFraction: Double
    let startYFraction: Double
    let deltaXFraction: Double
    let deltaYFraction: Double
    let tailLength: CGFloat
}

private struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func nextUnitDouble() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let upperBits = state >> 11
        return Double(upperBits) / Double(UInt64(1) << 53)
    }

    mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + nextUnitDouble() * (range.upperBound - range.lowerBound)
    }

    mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = range.upperBound - range.lowerBound + 1
        let offset = min(span - 1, Int(nextUnitDouble() * Double(span)))
        return range.lowerBound + offset
    }
}

private enum StarfieldRenderer {
    static let cycleDurationSeconds: Double = 24.0

    static let stars: [StarSpec] = {
        var rng = SeededGenerator(seed: 42)
        var generated: [StarSpec] = []
        generated.reserveCapacity(55)
        for _ in 0..<55 {
            let xFraction = rng.nextDouble(in: 0.0...1.0)
            let yFraction = rng.nextDouble(in: 0.0...0.92)
            let radius = CGFloat(rng.nextDouble(in: 1.0...2.0))
            let minAlpha = rng.nextDouble(in: 0.20...0.45)
            let maxAlpha = min(minAlpha + rng.nextDouble(in: 0.30...0.60), 0.95)
            let cycles = rng.nextInt(in: 2...5)
            let phase = rng.nextUnitDouble()
            generated.append(
                StarSpec(
                    xFraction: xFraction,
                    yFraction: yFraction,
                    radius: radius,
                    minAlpha: minAlpha,
                    maxAlpha: maxAlpha,
                    cycles: cycles,
                    phase: phase
                )
            )
        }
        return generated
    }()

    static let shootingStars: [ShootingStarSpec] = [
        ShootingStarSpec(
            startCycle: 0.12,
            durationCycle: 0.055,
            startXFraction: 0.16,
            startYFraction: 0.14,
            deltaXFraction: 0.34,
            deltaYFraction: 0.16,
            tailLength: 72
        ),
        ShootingStarSpec(
            startCycle: 0.48,
            durationCycle: 0.050,
            startXFraction: 0.62,
            startYFraction: 0.10,
            deltaXFraction: 0.28,
            deltaYFraction: 0.18,
            tailLength: 64
        ),
        ShootingStarSpec(
            startCycle: 0.80,
            durationCycle: 0.060,
            startXFraction: 0.32,
            startYFraction: 0.24,
            deltaXFraction: 0.38,
            deltaYFraction: 0.15,
            tailLength: 78
        )
    ]

    static func draw(
        in context: inout GraphicsContext,
        size: CGSize,
        date: Date,
        skyTop: Color,
        skyBottom: Color,
        reduceMotion: Bool,
        drawSkyGradient: Bool = true,
        allowsShootingStars: Bool = true
    ) {
        if drawSkyGradient {
            drawSky(in: &context, size: size, skyTop: skyTop, skyBottom: skyBottom)
        }
        let cycleProgress = normalizedCycleProgress(for: date)
        drawStars(in: &context, size: size, cycleProgress: cycleProgress, reduceMotion: reduceMotion)
        if !reduceMotion && allowsShootingStars {
            drawShootingStars(in: &context, size: size, cycleProgress: cycleProgress)
        }
    }

    private static func normalizedCycleProgress(for date: Date) -> Double {
        let rawRemainder = date.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: cycleDurationSeconds)
        let positiveRemainder = rawRemainder >= 0 ? rawRemainder : rawRemainder + cycleDurationSeconds
        return positiveRemainder / cycleDurationSeconds
    }

    private static func drawSky(
        in context: inout GraphicsContext,
        size: CGSize,
        skyTop: Color,
        skyBottom: Color
    ) {
        let bounds = CGRect(origin: .zero, size: size)
        context.fill(
            Path(bounds),
            with: .linearGradient(
                Gradient(colors: [skyTop, skyBottom]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )
    }

    private static func drawStars(
        in context: inout GraphicsContext,
        size: CGSize,
        cycleProgress: Double,
        reduceMotion: Bool
    ) {
        for star in stars {
            let alpha: Double
            if reduceMotion {
                alpha = (star.minAlpha + star.maxAlpha) * 0.5
            } else {
                let wave = 0.5 + 0.5 * sin(2.0 * .pi * (cycleProgress * Double(star.cycles) + star.phase))
                alpha = star.minAlpha + (star.maxAlpha - star.minAlpha) * wave
            }

            let centerX = CGFloat(star.xFraction) * size.width
            let centerY = CGFloat(star.yFraction) * size.height
            let diameter = star.radius * 2.0
            let starRect = CGRect(
                x: centerX - star.radius,
                y: centerY - star.radius,
                width: diameter,
                height: diameter
            )
            context.fill(
                Path(ellipseIn: starRect),
                with: .color(Color.white.opacity(alpha))
            )
        }
    }

    private static func drawShootingStars(
        in context: inout GraphicsContext,
        size: CGSize,
        cycleProgress: Double
    ) {
        let tailSegments: [(startFraction: CGFloat, endFraction: CGFloat, lineWidth: CGFloat, alphaFactor: Double)] = [
            (0.00, 0.34, 2.2, 0.78),
            (0.32, 0.68, 1.5, 0.45),
            (0.66, 1.00, 0.9, 0.20)
        ]

        for shootingStar in shootingStars {
            let elapsed = cycleProgress - shootingStar.startCycle
            guard elapsed >= 0, elapsed <= shootingStar.durationCycle, shootingStar.durationCycle > 0 else {
                continue
            }

            let progress = elapsed / shootingStar.durationCycle
            let envelope = sin(.pi * progress)
            guard envelope > 0.01 else { continue }

            let dx = CGFloat(shootingStar.deltaXFraction) * size.width
            let dy = CGFloat(shootingStar.deltaYFraction) * size.height
            let travelDistance = hypot(dx, dy)
            guard travelDistance > 0.001 else { continue }

            let unitX = dx / travelDistance
            let unitY = dy / travelDistance

            let headX = CGFloat(shootingStar.startXFraction) * size.width + dx * CGFloat(progress)
            let headY = CGFloat(shootingStar.startYFraction) * size.height + dy * CGFloat(progress)
            let tailLength = shootingStar.tailLength * CGFloat(0.65 + 0.35 * envelope)

            for segment in tailSegments {
                let startPoint = CGPoint(
                    x: headX - unitX * tailLength * segment.startFraction,
                    y: headY - unitY * tailLength * segment.startFraction
                )
                let endPoint = CGPoint(
                    x: headX - unitX * tailLength * segment.endFraction,
                    y: headY - unitY * tailLength * segment.endFraction
                )
                var segmentPath = Path()
                segmentPath.move(to: startPoint)
                segmentPath.addLine(to: endPoint)
                context.stroke(
                    segmentPath,
                    with: .color(Color.white.opacity(envelope * segment.alphaFactor)),
                    style: StrokeStyle(lineWidth: segment.lineWidth, lineCap: .round)
                )
            }

            let headRadius: CGFloat = 1.8
            let headRect = CGRect(
                x: headX - headRadius,
                y: headY - headRadius,
                width: headRadius * 2.0,
                height: headRadius * 2.0
            )
            context.fill(
                Path(ellipseIn: headRect),
                with: .color(Color.white.opacity(min(0.95, envelope)))
            )
        }
    }
}

@MainActor
struct StarryNightBackdropView: View {
    let tokens: AstralLookTokens
    var overlayOnly: Bool = false
    var allowsShootingStars: Bool = true
    var frameInterval: TimeInterval = 1.0 / 30.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let skyTop = tokens.skyTop
        let skyBottom = tokens.skyBottom
        let isReduceMotion = reduceMotion
        let drawSky = !overlayOnly
        let showShooting = allowsShootingStars && !isReduceMotion

        Group {
            if reduceTransparency && !overlayOnly {
                tokens.background
            } else {
                ZStack {
                    TimelineView(.animation(minimumInterval: max(1.0 / 60.0, frameInterval), paused: isReduceMotion)) { timeline in
                        Canvas { context, size in
                            StarfieldRenderer.draw(
                                in: &context,
                                size: size,
                                date: timeline.date,
                                skyTop: skyTop,
                                skyBottom: skyBottom,
                                reduceMotion: isReduceMotion,
                                drawSkyGradient: drawSky,
                                allowsShootingStars: showShooting
                            )
                        }
                    }

                    if !overlayOnly {
                        tokens.pageVeil
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor
struct AstralLookBackdrop: View {
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var playback: PlaybackStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let profile = lookStore.effectiveVisualProfile(reduceMotion: reduceMotion)
        let showShooting = lookStore.shootingStarsEnabled && profile.allowsShootingStars
        let showAmbient = lookStore.tokens.usesAmbientArtworkBackdrop && lookStore.coverGlowEnabled

        ZStack {
            if showAmbient {
                SquaredAmbientBackdropView(
                    artworkURL: playback.currentTrack?.artworkURL,
                    accentHex: playback.currentTrack?.accentHex ?? 0x7C5CE6,
                    intensity: lookStore.glassIntensity,
                    enableDrift: profile.allowsAmbientDrift
                )
            } else if lookStore.tokens.usesStarfieldBackdrop {
                StarryNightBackdropView(
                    tokens: lookStore.tokens,
                    overlayOnly: false,
                    allowsShootingStars: showShooting,
                    frameInterval: profile.frameInterval
                )
            } else {
                lookStore.tokens.background
            }

            if lookStore.starsOverlayEnabled && !lookStore.tokens.usesStarfieldBackdrop {
                StarryNightBackdropView(
                    tokens: lookStore.tokens,
                    overlayOnly: true,
                    allowsShootingStars: showShooting,
                    frameInterval: profile.frameInterval
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

@MainActor
private struct AstralCardChromeModifier: ViewModifier {
    let tokens: AstralLookTokens
    let fill: Color?
    let cornerRadius: CGFloat?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let radius = cornerRadius ?? tokens.cardCornerRadius
        let resolvedFill = fill ?? tokens.resolvedSurface(reduceTransparency: reduceTransparency)
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(resolvedFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(tokens.showsCardHairline ? tokens.hairline : .clear, lineWidth: 1)
            )
    }
}

extension View {
    func astralCardChrome(
        tokens: AstralLookTokens,
        fill: Color? = nil,
        cornerRadius: CGFloat? = nil
    ) -> some View {
        modifier(
            AstralCardChromeModifier(
                tokens: tokens,
                fill: fill,
                cornerRadius: cornerRadius
            )
        )
    }
}

extension Text {
    func astralTitleStyle(tokens: AstralLookTokens) -> Text {
        self
            .fontWeight(tokens.titleWeight)
            .tracking(tokens.titleTracking)
    }
}
