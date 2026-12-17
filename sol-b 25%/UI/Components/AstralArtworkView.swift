// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct AstralArtworkView: View {
    let url: URL?
    let accentHex: UInt32
    let fallbackSystemImage: String
    let isCircular: Bool
    let cornerRadius: CGFloat?
    let iconFontSize: CGFloat
    let showsHairline: Bool

    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        url: URL? = nil,
        accentHex: UInt32,
        fallbackSystemImage: String,
        isCircular: Bool = false,
        cornerRadius: CGFloat? = nil,
        iconFontSize: CGFloat = 22,
        showsHairline: Bool = true
    ) {
        self.url = url
        self.accentHex = accentHex
        self.fallbackSystemImage = fallbackSystemImage
        self.isCircular = isCircular
        self.cornerRadius = cornerRadius
        self.iconFontSize = iconFontSize
        self.showsHairline = showsHairline
    }

    private var resolvedRadius: CGFloat {
        cornerRadius ?? lookStore.tokens.controlCornerRadius
    }

    var body: some View {
        clippedContainer
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var clippedContainer: some View {
        let base = Color.clear
            .overlay {
                artworkContent
            }
            .clipped()

        if isCircular {
            base
                .clipShape(Circle())
                .overlay {
                    if showsHairline {
                        Circle()
                            .stroke(lookStore.tokens.hairline, lineWidth: 1)
                    }
                }
        } else {
            base
                .clipShape(RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous))
                .overlay {
                    if showsHairline {
                        RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
                            .stroke(lookStore.tokens.hairline, lineWidth: 1)
                    }
                }
        }
    }

    private var artworkContent: some View {
        ZStack {
            fallbackGradient

            if let url {
                AsyncImage(
                    url: url,
                    transaction: Transaction(animation: reduceMotion ? nil : .easeInOut(duration: 0.2))
                ) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .empty:
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(lookStore.tokens.primaryText.opacity(0.75))
                            .scaleEffect(iconFontSize < 18 ? 0.7 : 0.85)
                    case .failure:
                        fallbackSymbol
                    @unknown default:
                        fallbackSymbol
                    }
                }
            } else {
                fallbackSymbol
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fallbackGradient: some View {
        LinearGradient(
            colors: reduceTransparency
                ? [
                    Color(hex: accentHex),
                    lookStore.tokens.resolvedElevatedSurface(reduceTransparency: true)
                ]
                : [
                    Color(hex: accentHex),
                    Color(hex: accentHex, alpha: 0.72),
                    lookStore.tokens.elevatedSurface
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var fallbackSymbol: some View {
        Image(systemName: fallbackSystemImage)
            .font(.system(size: iconFontSize, weight: .semibold))
            .foregroundColor(lookStore.tokens.primaryText.opacity(0.92))
    }
}
