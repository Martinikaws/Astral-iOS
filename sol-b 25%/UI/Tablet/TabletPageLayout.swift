// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

// MARK: - Tablet Page Environment Values

private struct TabletPageBottomClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct TabletSearchFocusTokenKey: EnvironmentKey {
    static let defaultValue: Int = 0
}

private struct TabletVerticalScrollHandlerKey: EnvironmentKey {
    static let defaultValue: (@MainActor (CGFloat, Bool) -> Void)? = nil
}

extension EnvironmentValues {
    var tabletPageBottomClearance: CGFloat {
        get { self[TabletPageBottomClearanceKey.self] }
        set { self[TabletPageBottomClearanceKey.self] = newValue }
    }

    var tabletSearchFocusToken: Int {
        get { self[TabletSearchFocusTokenKey.self] }
        set { self[TabletSearchFocusTokenKey.self] = newValue }
    }

    var tabletVerticalScrollHandler: (@MainActor (CGFloat, Bool) -> Void)? {
        get { self[TabletVerticalScrollHandlerKey.self] }
        set { self[TabletVerticalScrollHandlerKey.self] = newValue }
    }
}

// MARK: - Width Measurement & Page Layout Helpers

private struct TabletMeasuredWidthPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

@MainActor
private struct TabletWidthMeasurementModifier: ViewModifier {
    let onChange: @MainActor (CGFloat) -> Void
    @State private var lastReportedWidth: CGFloat = 0

    nonisolated init(onChange: @escaping @MainActor (CGFloat) -> Void) {
        self.onChange = onChange
    }

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { geometry in
                    Color.clear
                        .preference(
                            key: TabletMeasuredWidthPreferenceKey.self,
                            value: geometry.size.width
                        )
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            )
            .onPreferenceChange(TabletMeasuredWidthPreferenceKey.self) { width in
                guard width.isFinite, width > 0, abs(width - lastReportedWidth) > 0.5 else {
                    return
                }
                lastReportedWidth = width
                onChange(width)
            }
    }
}

extension View {
    @ViewBuilder
    func tabletCappedWidth(
        _ maxWidth: CGFloat = TabletWindowMetrics.maxPageWidth,
        enabled: Bool
    ) -> some View {
        if enabled {
            self
                .frame(maxWidth: maxWidth)
                .frame(maxWidth: .infinity)
        } else {
            self
        }
    }

    @MainActor
    func tabletMeasureWidth(_ onChange: @escaping @MainActor (CGFloat) -> Void) -> some View {
        modifier(TabletWidthMeasurementModifier(onChange: onChange))
    }

    @ViewBuilder
    func tabletConditionalSearchable(
        enabled: Bool,
        text: Binding<String>,
        prompt: String
    ) -> some View {
        if enabled {
            self.searchable(text: text, prompt: prompt)
        } else {
            self
        }
    }
}

// MARK: - Vertical Scroll Probe

private struct TabletScrollMinYPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() {
            value = next
        }
    }
}

/// Reports vertical scroll deltas to `\.tabletVerticalScrollHandler` when non-nil
/// (used by the Squared iPad dock fold/unfold gesture). Has zero overhead when nil.
@MainActor
struct TabletVerticalScrollProbe: View {
    let coordinateSpace: String

    @Environment(\.tabletVerticalScrollHandler) private var scrollHandler
    @State private var previousMinY: CGFloat?
    @State private var topBaselineMinY: CGFloat?

    init(coordinateSpace: String) {
        self.coordinateSpace = coordinateSpace
    }

    var body: some View {
        if let scrollHandler {
            GeometryReader { geometry in
                Color.clear
                    .preference(
                        key: TabletScrollMinYPreferenceKey.self,
                        value: geometry.frame(in: .named(coordinateSpace)).minY
                    )
            }
            .frame(height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onPreferenceChange(TabletScrollMinYPreferenceKey.self) { currentMinY in
                guard let currentMinY, currentMinY.isFinite else { return }
                defer { previousMinY = currentMinY }
                guard let previousMinY else {
                    topBaselineMinY = currentMinY
                    return
                }
                let baseline = topBaselineMinY ?? 0
                let isAtTop = currentMinY >= baseline - 2
                let rawDelta = previousMinY - currentMinY
                let reportedDelta: CGFloat
                let reportedIsAtTop: Bool
                if rawDelta > 0 {
                    if currentMinY >= baseline - 2 {
                        return
                    } else if previousMinY > baseline {
                        reportedDelta = baseline - currentMinY
                        reportedIsAtTop = false
                    } else {
                        reportedDelta = rawDelta
                        reportedIsAtTop = false
                    }
                } else if rawDelta < 0 {
                    reportedDelta = rawDelta
                    reportedIsAtTop = isAtTop
                } else {
                    return
                }
                guard abs(reportedDelta) > 0.25 else { return }
                scrollHandler(reportedDelta, reportedIsAtTop)
            }
            .onDisappear {
                previousMinY = nil
                topBaselineMinY = nil
            }
        } else {
            Color.clear
                .frame(height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Tablet Search Field Bar

@MainActor
struct TabletSearchFieldBar: View {
    @Binding var query: String
    var isFocused: FocusState<Bool>.Binding
    let prompt: String

    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        query: Binding<String>,
        isFocused: FocusState<Bool>.Binding,
        prompt: String
    ) {
        self._query = query
        self.isFocused = isFocused
        self.prompt = prompt
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var usesCapsuleShape: Bool {
        lookStore.activeLook != .basic
    }

    var body: some View {
        HStack(spacing: tokens.spacingSmall) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(tokens.secondaryText)
                .accessibilityHidden(true)

            TextField(
                prompt,
                text: $query,
                prompt: Text(prompt).foregroundColor(tokens.secondaryText)
            )
            .focused(isFocused)
            .submitLabel(.search)
            .disableAutocorrection(true)
            .textInputAutocapitalization(.never)
            .font(.body)
            .foregroundColor(tokens.primaryText)
            .tint(tokens.accent)
            .accessibilityLabel("Search")

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(tokens.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .accessibilityHint("Clears the search text")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 2)
        .frame(minHeight: 44)
        .background {
            if usesCapsuleShape {
                Capsule()
                    .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            } else {
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            }
        }
        .overlay {
            if usesCapsuleShape {
                Capsule()
                    .stroke(tokens.hairline, lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .stroke(tokens.hairline, lineWidth: 1)
            }
        }
    }
}
