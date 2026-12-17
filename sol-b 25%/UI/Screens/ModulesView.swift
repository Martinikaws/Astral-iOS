// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 5 Modules tab: BackMusic & playback-synced Visualizer modules with Visual Performance
// pacing, Reduce Motion fallbacks, and opt-in foreground music haptics (iPhone).

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct ModulesView: View {
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var activeModule: VisualizerModuleKind = .starfieldWarp
    @State private var isFullScreenStage: Bool = false

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var isPhoneDevice: Bool {
        #if canImport(UIKit)
        return UIDevice.current.userInterfaceIdiom == .phone
        #else
        return false
        #endif
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: tokens.spacingLarge) {
                        Color.clear
                            .frame(height: 0)
                            .id("top")

                        visualizerStageCard

                        modulePickerSection

                        hapticsAndNoticeSection
                    }
                    .padding(.horizontal, tokens.spacingMedium)
                    .padding(.vertical, tokens.spacingMedium)
                    .padding(.bottom, tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 16)
                    .tabletCappedWidth(
                        TabletWindowMetrics.maxPageWidth,
                        enabled: tabletMetrics.usesTabletPageAdaptations
                    )
                }
                .onChange(of: router.modulesScrollToTopToken) { _ in
                    if reduceMotion {
                        proxy.scrollTo("top", anchor: .top)
                    } else {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo("top", anchor: .top)
                        }
                    }
                }
            }
        }
        .navigationTitle("Modules")
        .navigationBarTitleDisplayMode(.large)
        .astralDarkNavigationBar()
        .fullScreenCover(isPresented: $isFullScreenStage) {
            ModulesFullScreenStageView(module: $activeModule)
                .environmentObject(playback)
                .environmentObject(lookStore)
        }
        .onChange(of: playback.currentTrack?.id) { _ in
            triggerMusicHapticIfEnabled()
        }
    }

    private var visualizerStageCard: some View {
        let profile = lookStore.effectiveVisualProfile(reduceMotion: reduceMotion)
        let accentColor = playback.currentTrack.map { Color(hex: $0.accentHex) } ?? tokens.accent

        return VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            ZStack(alignment: .bottomLeading) {
                VisualizerModuleCanvasView(
                    module: activeModule,
                    accentColor: accentColor,
                    artworkURL: playback.currentTrack?.artworkURL,
                    isPlaying: playback.isPlaying,
                    playbackSeconds: playback.currentTimeSeconds,
                    frameInterval: profile.frameInterval,
                    reduceMotion: reduceMotion || profile.isReduced
                )
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous))

                HStack(spacing: tokens.spacingSmall) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playback.currentTrack?.title ?? "Nothing Playing")
                            .font(.headline)
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(playback.currentTrack?.artistName ?? "Start a track to animate the stage")
                            .font(.caption)
                            .foregroundColor(Color.white.opacity(0.78))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button {
                        isFullScreenStage = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Color.black.opacity(0.45)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Expand visualizer full screen")
                }
                .padding(12)
                .background(
                    LinearGradient(
                        colors: [Color.black.opacity(0.0), Color.black.opacity(0.72)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous))
            }
            .overlay(
                RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                    .stroke(tokens.hairline, lineWidth: 1)
            )
        }
    }

    private var modulePickerSection: some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            Text("Visualizers")
                .font(.headline)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            ForEach(VisualizerModuleKind.allCases) { module in
                let isSelected = activeModule == module
                Button {
                    activeModule = module
                } label: {
                    HStack(spacing: tokens.spacingMedium) {
                        Image(systemName: module.systemImage)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(isSelected ? tokens.onAccent : tokens.accent)
                            .frame(width: 40, height: 40)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? tokens.accent : tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
                            )
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(module.title)
                                .font(.body.weight(.semibold))
                                .foregroundColor(tokens.primaryText)
                            Text(module.subtitle)
                                .font(.caption)
                                .foregroundColor(tokens.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 0)

                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(tokens.accent)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(12)
                    .astralCardChrome(tokens: tokens)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(module.title)\(isSelected ? ", selected" : "")")
            }
        }
    }

    private var hapticsAndNoticeSection: some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            if isPhoneDevice {
                Toggle(
                    "Foreground Music Haptics",
                    isOn: Binding(
                        get: { lookStore.musicHapticsEnabled },
                        set: { lookStore.setMusicHaptics($0) }
                    )
                )
                .tint(tokens.accent)
                .foregroundColor(tokens.primaryText)
                .padding(14)
                .astralCardChrome(tokens: tokens)
            }

            HStack(alignment: .top, spacing: tokens.spacingSmall) {
                Image(systemName: "info.circle")
                    .font(.footnote)
                    .foregroundColor(tokens.secondaryText)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                Text("iOS WebKit playback does not expose raw audio samples for live FFT beat analysis. Modules animate smoothly from playback state, timing, and track colors, and automatically throttle with Visual Performance and Reduce Motion.")
                    .font(.footnote)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    private func triggerMusicHapticIfEnabled() {
        #if canImport(UIKit)
        guard isPhoneDevice, lookStore.musicHapticsEnabled, playback.isPlaying else { return }
        let generator = UIImpactFeedbackGenerator(style: .soft)
        generator.impactOccurred()
        #endif
    }
}

@MainActor
private struct ModulesFullScreenStageView: View {
    @Binding var module: VisualizerModuleKind
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let profile = lookStore.effectiveVisualProfile(reduceMotion: reduceMotion)
        let accentColor = playback.currentTrack.map { Color(hex: $0.accentHex) } ?? lookStore.tokens.accent

        ZStack {
            VisualizerModuleCanvasView(
                module: module,
                accentColor: accentColor,
                artworkURL: playback.currentTrack?.artworkURL,
                isPlaying: playback.isPlaying,
                playbackSeconds: playback.currentTimeSeconds,
                frameInterval: profile.frameInterval,
                reduceMotion: reduceMotion || profile.isReduced
            )
            .ignoresSafeArea()

            VStack {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close full-screen visualizer")
                }
                .padding()

                Spacer()

                VStack(spacing: 12) {
                    if let track = playback.currentTrack {
                        Text(track.title)
                            .font(.title3.weight(.semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(track.artistName)
                            .font(.subheadline)
                            .foregroundColor(Color.white.opacity(0.75))
                            .lineLimit(1)
                    }

                    HStack(spacing: 28) {
                        Button { playback.previousTrack() } label: {
                            Image(systemName: "backward.fill")
                                .font(.title2)
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Previous track")

                        Button { playback.togglePlayPause() } label: {
                            Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 48))
                                .foregroundColor(.white)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")

                        Button { playback.nextTrack() } label: {
                            Image(systemName: "forward.fill")
                                .font(.title2)
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Next track")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                )
                .padding()
            }
        }
    }
}

@MainActor
struct VisualizerModuleCanvasView: View {
    let module: VisualizerModuleKind
    let accentColor: Color
    let artworkURL: URL?
    let isPlaying: Bool
    let playbackSeconds: Double
    let frameInterval: TimeInterval
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            Color.black

            TimelineView(.animation(minimumInterval: max(1.0 / 60.0, frameInterval), paused: reduceMotion || !isPlaying)) { timeline in
                let elapsed = isPlaying && !reduceMotion
                    ? timeline.date.timeIntervalSinceReferenceDate
                    : playbackSeconds
                let pulse = VisualizerPulseLogic.pulseAmplitude(
                    playbackSeconds: elapsed,
                    isPlaying: isPlaying,
                    reduceMotion: reduceMotion
                )

                Canvas { context, size in
                    switch module {
                    case .starfieldWarp:
                        drawStarfieldWarp(in: &context, size: size, elapsed: elapsed, pulse: pulse)
                    case .pulseRings:
                        drawPulseRings(in: &context, size: size, elapsed: elapsed, pulse: pulse)
                    case .auroraWave:
                        drawAuroraWave(in: &context, size: size, elapsed: elapsed, pulse: pulse)
                    case .spectrumBars:
                        drawSpectrumBars(in: &context, size: size, elapsed: elapsed)
                    case .ambientGlow:
                        drawAmbientGlow(in: &context, size: size, elapsed: elapsed, pulse: pulse)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func drawStarfieldWarp(in context: inout GraphicsContext, size: CGSize, elapsed: Double, pulse: Double) {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let maxR = hypot(size.width, size.height) * 0.55
        for idx in 0..<48 {
            let angle = Double(idx) * 2.399963229728653
            let speed = 0.12 + Double(idx % 5) * 0.04
            let raw = (elapsed * speed + Double(idx) * 0.07).truncatingRemainder(dividingBy: 1.0)
            let progress = raw < 0 ? raw + 1.0 : raw
            let r = CGFloat(progress) * maxR
            let x = center.x + CGFloat(cos(angle)) * r
            let y = center.y + CGFloat(sin(angle)) * r
            let radius = CGFloat(0.8 + progress * (1.8 + pulse))
            let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            let color = (idx % 4 == 0) ? accentColor : Color.white
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.2 + 0.75 * progress)))
        }
    }

    private func drawPulseRings(in context: inout GraphicsContext, size: CGSize, elapsed: Double, pulse: Double) {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let maxR = min(size.width, size.height) * 0.46
        for ring in 0..<5 {
            let phase = (elapsed * 0.35 + Double(ring) * 0.2).truncatingRemainder(dividingBy: 1.0)
            let norm = phase < 0 ? phase + 1.0 : phase
            let r = max(8, CGFloat(norm) * maxR * CGFloat(0.85 + 0.2 * pulse))
            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            context.stroke(
                Path(ellipseIn: rect),
                with: .color(accentColor.opacity((1.0 - norm) * 0.75)),
                style: StrokeStyle(lineWidth: 2.0 + CGFloat(pulse * 2.0))
            )
        }
    }

    private func drawAuroraWave(in context: inout GraphicsContext, size: CGSize, elapsed: Double, pulse: Double) {
        for layer in 0..<3 {
            var path = Path()
            let baseY = size.height * (0.35 + CGFloat(layer) * 0.16)
            path.move(to: CGPoint(x: 0, y: size.height))
            let steps = 24
            for step in 0...steps {
                let t = Double(step) / Double(steps)
                let x = CGFloat(t) * size.width
                let wave = sin(t * 6.0 + elapsed * (0.9 + Double(layer) * 0.35) + Double(layer))
                let y = baseY + CGFloat(wave) * (18 + CGFloat(pulse * 16))
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .color(accentColor.opacity(0.18 + Double(layer) * 0.10)))
        }
    }

    private func drawSpectrumBars(in context: inout GraphicsContext, size: CGSize, elapsed: Double) {
        let count = 20
        let levels = VisualizerPulseLogic.barLevels(
            count: count,
            playbackSeconds: elapsed,
            isPlaying: isPlaying,
            reduceMotion: reduceMotion
        )
        let padding: CGFloat = 16
        let usableWidth = max(1, size.width - padding * 2)
        let spacing: CGFloat = 4
        let barWidth = max(2, (usableWidth - spacing * CGFloat(count - 1)) / CGFloat(count))
        let maxHeight = size.height * 0.72

        for (idx, level) in levels.enumerated() {
            let h = max(6, CGFloat(level) * maxHeight)
            let x = padding + CGFloat(idx) * (barWidth + spacing)
            let y = (size.height - h) * 0.5
            let rect = CGRect(x: x, y: y, width: barWidth, height: h)
            context.fill(
                Path(roundedRect: rect, cornerRadius: barWidth * 0.5),
                with: .color(accentColor.opacity(0.45 + 0.55 * level))
            )
        }
    }

    private func drawAmbientGlow(in context: inout GraphicsContext, size: CGSize, elapsed: Double, pulse: Double) {
        let cx = size.width * CGFloat(0.5 + 0.14 * sin(elapsed * 0.4))
        let cy = size.height * CGFloat(0.5 + 0.10 * cos(elapsed * 0.3))
        let radius = max(size.width, size.height) * CGFloat(0.52 + 0.12 * pulse)
        let center = CGPoint(x: cx, y: cy)
        let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
        let gradient = Gradient(stops: [
            .init(color: accentColor.opacity(0.55), location: 0.0),
            .init(color: accentColor.opacity(0.18), location: 0.55),
            .init(color: .clear, location: 1.0)
        ])
        context.fill(
            Path(ellipseIn: rect),
            with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius)
        )
    }
}
