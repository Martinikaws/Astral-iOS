// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

private enum AmbientBloomRenderer {
    static let cycleDurationSeconds: Double = 28.0

    static func draw(
        in context: inout GraphicsContext,
        size: CGSize,
        date: Date,
        accentHex: UInt32,
        intensity: Double,
        isStatic: Bool
    ) {
        let clampedIntensity = min(max(intensity, 0.0), 1.25)
        guard clampedIntensity > 0.001, size.width > 1, size.height > 1 else { return }

        let phase: Double
        if isStatic {
            phase = 0.0
        } else {
            let raw = date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: cycleDurationSeconds)
            let positive = raw >= 0 ? raw : raw + cycleDurationSeconds
            phase = (positive / cycleDurationSeconds) * 2.0 * .pi
        }

        let primaryAccent = Color(hex: accentHex)
        let liftedAccent = Color.liftedAccent(fromHex: accentHex)
        let companionAccent = companionColor(fromHex: accentHex)

        let maxDim = max(size.width, size.height)

        // Primary upper-left bloom
        let center1 = CGPoint(
            x: size.width * CGFloat(0.26 + 0.09 * sin(phase)),
            y: size.height * CGFloat(0.22 + 0.06 * cos(phase * 0.85))
        )
        drawRadialBloom(
            in: &context,
            center: center1,
            radius: maxDim * 0.68,
            color: primaryAccent,
            peakOpacity: 0.42 * clampedIntensity
        )

        // Lifted upper-right halo
        let center2 = CGPoint(
            x: size.width * CGFloat(0.78 + 0.08 * cos(phase + 1.4)),
            y: size.height * CGFloat(0.32 + 0.07 * sin(phase * 0.9 + 0.8))
        )
        drawRadialBloom(
            in: &context,
            center: center2,
            radius: maxDim * 0.58,
            color: liftedAccent,
            peakOpacity: 0.24 * clampedIntensity
        )

        // Deep lower-center ambient wash
        let center3 = CGPoint(
            x: size.width * CGFloat(0.48 + 0.10 * sin(phase * 0.7 + 2.6)),
            y: size.height * CGFloat(0.68 + 0.06 * cos(phase + 2.1))
        )
        drawRadialBloom(
            in: &context,
            center: center3,
            radius: maxDim * 0.64,
            color: companionAccent,
            peakOpacity: 0.30 * clampedIntensity
        )
    }

    private static func drawRadialBloom(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        color: Color,
        peakOpacity: Double
    ) {
        let clampedPeak = min(max(peakOpacity, 0.0), 0.85)
        let rect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2.0,
            height: radius * 2.0
        )
        let gradient = Gradient(stops: [
            .init(color: color.opacity(clampedPeak), location: 0.0),
            .init(color: color.opacity(clampedPeak * 0.42), location: 0.48),
            .init(color: color.opacity(0.0), location: 1.0)
        ])
        context.fill(
            Path(ellipseIn: rect),
            with: .radialGradient(
                gradient,
                center: center,
                startRadius: 0,
                endRadius: radius
            )
        )
    }

    private static func companionColor(fromHex hex: UInt32) -> Color {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0

        // Blend softly with a cool indigo floor so dark or monochrome tracks keep rich depth.
        let blendedRed = min(1.0, red * 0.55 + 0.18)
        let blendedGreen = min(1.0, green * 0.45 + 0.14)
        let blendedBlue = min(1.0, blue * 0.60 + 0.32)
        return Color(.sRGB, red: blendedRed, green: blendedGreen, blue: blendedBlue, opacity: 1.0)
    }
}

@MainActor
struct SquaredAmbientBackdropView: View {
    let artworkURL: URL?
    let accentHex: UInt32
    let intensity: Double
    let enableDrift: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        artworkURL: URL?,
        accentHex: UInt32,
        intensity: Double = 1.0,
        enableDrift: Bool = true
    ) {
        self.artworkURL = artworkURL
        self.accentHex = accentHex
        self.intensity = intensity
        self.enableDrift = enableDrift
    }

    private var clampedIntensity: Double {
        min(max(intensity, 0.0), 1.25)
    }

    private var isPaused: Bool {
        reduceMotion || !enableDrift
    }

    var body: some View {
        let currentAccentHex = accentHex
        let currentIntensity = clampedIntensity
        let staticBlooms = isPaused

        ZStack {
            Color(hex: 0x0D0E11)

            if !reduceTransparency {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: staticBlooms)) { timeline in
                    Canvas { context, size in
                        AmbientBloomRenderer.draw(
                            in: &context,
                            size: size,
                            date: timeline.date,
                            accentHex: currentAccentHex,
                            intensity: currentIntensity,
                            isStatic: staticBlooms
                        )
                    }
                }

                if let artworkURL {
                    Color.clear
                        .overlay {
                            AsyncImage(
                                url: artworkURL,
                                transaction: Transaction(
                                    animation: reduceMotion ? nil : .easeInOut(duration: 0.45)
                                )
                            ) { phase in
                                if case .success(let image) = phase {
                                    ZStack {
                                        image
                                            .resizable()
                                            .scaledToFill()
                                            .scaleEffect(1.25)
                                            .blur(radius: 48)
                                            .opacity(0.32 * currentIntensity)

                                        image
                                            .resizable()
                                            .scaledToFill()
                                            .scaleEffect(1.25)
                                            .blur(radius: 24)
                                            .opacity(0.16 * currentIntensity)
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                        }
                        .clipped()
                }
            } else {
                LinearGradient(
                    colors: [
                        Color(hex: 0x161822),
                        Color(hex: 0x0D0E11)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            legibilityScrim
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: accentHex)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var legibilityScrim: some View {
        LinearGradient(
            stops: [
                .init(color: Color(hex: 0x0D0E11, alpha: 0.42), location: 0.0),
                .init(color: Color(hex: 0x0D0E11, alpha: 0.22), location: 0.34),
                .init(color: Color(hex: 0x0D0E11, alpha: 0.64), location: 0.72),
                .init(color: Color(hex: 0x0D0E11, alpha: 0.94), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
