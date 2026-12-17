// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 Lyric Tools sheet (per-track timing offset, word-sync toggle, keep-screen-on toggle,
// and iOS 15-safe UIActivityViewController lyrics sharing).

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct LyricToolsSheetView: View {
    let track: TrackItem
    let timeline: LyricsDisplayTimeline?

    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var lyricTools: LyricToolsStore
    @Environment(\.dismiss) private var dismiss

    @State private var isSharePresented = false

    private var offsetMs: Int64 {
        lyricTools.offsetMs(for: track.id)
    }

    private var sharePayload: String {
        guard let timeline, !timeline.lines.isEmpty else { return "" }
        return LyricToolsLogic.shareText(
            title: track.title,
            artist: track.artistName,
            lines: timeline.lines.map(\.fullText)
        )
    }

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("Timing Offset"),
                    footer: Text("Shifts lyric highlighting earlier or later for this track.")
                ) {
                    HStack {
                        Text("Offset")
                        Spacer()
                        Text(LyricToolsLogic.formatOffset(offsetMs))
                            .font(.body.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Lyric timing offset \(LyricToolsLogic.formatOffset(offsetMs))")

                    HStack(spacing: 12) {
                        Button {
                            lyricTools.adjustOffset(for: track.id, deltaMs: -LyricToolsLogic.stepOffsetMs)
                        } label: {
                            Label("-0.25 s", systemImage: "minus.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(offsetMs <= LyricToolsLogic.minOffsetMs)

                        Button {
                            lyricTools.resetOffset(for: track.id)
                        } label: {
                            Text("Reset")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(offsetMs == 0)

                        Button {
                            lyricTools.adjustOffset(for: track.id, deltaMs: LyricToolsLogic.stepOffsetMs)
                        } label: {
                            Label("+0.25 s", systemImage: "plus.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(offsetMs >= LyricToolsLogic.maxOffsetMs)
                    }
                }

                Section(header: Text("Display")) {
                    Toggle(
                        "Word-by-Word Highlight",
                        isOn: Binding(
                            get: { storage.settings.lyricsWordSync },
                            set: { storage.settings.lyricsWordSync = $0 }
                        )
                    )

                    Toggle(
                        "Keep Screen On",
                        isOn: Binding(
                            get: { storage.settings.lyricsKeepScreenOn },
                            set: { storage.settings.lyricsKeepScreenOn = $0 }
                        )
                    )
                }

                if !sharePayload.isEmpty {
                    Section(header: Text("Share")) {
                        Button {
                            isSharePresented = true
                        } label: {
                            Label("Share Lyrics", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share lyrics for \(track.title)")
                    }
                }
            }
            .navigationTitle("Lyric Tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $isSharePresented) {
            TextShareSheetView(text: sharePayload)
        }
    }
}

#if canImport(UIKit)
struct TextShareSheetView: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#else
struct TextShareSheetView: View {
    let text: String
    var body: some View {
        Text(text).padding()
    }
}
#endif
