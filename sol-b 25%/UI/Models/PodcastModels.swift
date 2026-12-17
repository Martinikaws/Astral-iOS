// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation

extension TrackItem {
    var isPodcastEpisode: Bool {
        id.hasPrefix("astral:episode:") || id.hasPrefix("spotify:episode:")
    }
}

enum PodcastPlaybackSpeed: Double, CaseIterable, Identifiable, Hashable, Sendable {
    case x0_75 = 0.75
    case x1_0 = 1.0
    case x1_25 = 1.25
    case x1_5 = 1.5
    case x1_75 = 1.75
    case x2_0 = 2.0

    var id: Double { rawValue }

    var shortLabel: String {
        switch self {
        case .x0_75:
            return "0.75x"
        case .x1_0:
            return "1x"
        case .x1_25:
            return "1.25x"
        case .x1_5:
            return "1.5x"
        case .x1_75:
            return "1.75x"
        case .x2_0:
            return "2x"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .x0_75:
            return "0.75 times speed"
        case .x1_0:
            return "1 times normal speed"
        case .x1_25:
            return "1.25 times speed"
        case .x1_5:
            return "1.5 times speed"
        case .x1_75:
            return "1.75 times speed"
        case .x2_0:
            return "2 times speed"
        }
    }

    func next() -> PodcastPlaybackSpeed {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else {
            return .x1_0
        }
        return all[(index + 1) % all.count]
    }
}

enum SleepTimerOption: String, CaseIterable, Identifiable, Hashable, Sendable {
    case off
    case fifteenMinutes
    case thirtyMinutes
    case fortyFiveMinutes
    case sixtyMinutes
    case endOfEpisode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off:
            return "Off"
        case .fifteenMinutes:
            return "15 minutes"
        case .thirtyMinutes:
            return "30 minutes"
        case .fortyFiveMinutes:
            return "45 minutes"
        case .sixtyMinutes:
            return "60 minutes"
        case .endOfEpisode:
            return "End of episode"
        }
    }

    var shortBadge: String? {
        switch self {
        case .off:
            return nil
        case .fifteenMinutes:
            return "15m"
        case .thirtyMinutes:
            return "30m"
        case .fortyFiveMinutes:
            return "45m"
        case .sixtyMinutes:
            return "60m"
        case .endOfEpisode:
            return "End"
        }
    }

    var isActive: Bool {
        self != .off
    }
}

struct PodcastEpisodeDetails: Identifiable, Hashable, Sendable {
    let id: String
    let showID: String
    let showName: String
    let publishDateLabel: String
    let summary: String
    let track: TrackItem
}

enum MockPodcastCatalog {
    static let episodes: [PodcastEpisodeDetails] = [
        PodcastEpisodeDetails(
            id: "astral:episode:1",
            showID: "astral:show:orbital-frequencies",
            showName: "Orbital Frequencies",
            publishDateLabel: "May 14 • 35 min",
            summary: "Sound designers and radio astronomers explore how deep-space telemetry is translated into spatial audio compositions for late-night headphone listening.",
            track: TrackItem(
                id: "astral:episode:1",
                title: "Echoes Beyond the Kuiper Belt",
                artistName: "Orbital Frequencies",
                albumTitle: "Orbital Frequencies",
                durationSeconds: 2140,
                isExplicit: false,
                accentHex: 0x3B5998
            )
        ),
        PodcastEpisodeDetails(
            id: "astral:episode:2",
            showID: "astral:show:orbital-frequencies",
            showName: "Orbital Frequencies",
            publishDateLabel: "May 7 • 30 min",
            summary: "A deep dive into analog tape loops, micro-tonal ambient pads, and why gentle harmonic drift helps listeners settle into focus after dusk.",
            track: TrackItem(
                id: "astral:episode:2",
                title: "Tape Loops at Zero Gravity",
                artistName: "Orbital Frequencies",
                albumTitle: "Orbital Frequencies",
                durationSeconds: 1820,
                isExplicit: false,
                accentHex: 0x2A6F97
            )
        ),
        PodcastEpisodeDetails(
            id: "astral:episode:3",
            showID: "astral:show:signal-craft",
            showName: "Signal & Craft",
            publishDateLabel: "May 11 • 42 min",
            summary: "Hardware synth builders and mastering engineers talk about tactile controls, acoustic room treatment, and balancing warmth with modern clarity.",
            track: TrackItem(
                id: "astral:episode:3",
                title: "Tactile Instruments & Quiet Rooms",
                artistName: "Signal & Craft",
                albumTitle: "Signal & Craft",
                durationSeconds: 2540,
                isExplicit: false,
                accentHex: 0x5B3A70
            )
        ),
        PodcastEpisodeDetails(
            id: "astral:episode:4",
            showID: "astral:show:signal-craft",
            showName: "Signal & Craft",
            publishDateLabel: "May 4 • 24 min",
            summary: "From midnight community radio booths to contemporary independent streams, we trace the craft of sequencing spoken word alongside music.",
            track: TrackItem(
                id: "astral:episode:4",
                title: "Late-Night Transmissions",
                artistName: "Signal & Craft",
                albumTitle: "Signal & Craft",
                durationSeconds: 1480,
                isExplicit: false,
                accentHex: 0xB5651D
            )
        )
    ]

    static let podcastShelves: [HomeShelf] = [
        HomeShelf(
            id: "astral:shelf:latest-episodes",
            title: "Latest Episodes",
            items: episodes.map { details in
                MediaCardItem(
                    id: details.id,
                    kind: .track,
                    title: details.track.title,
                    subtitle: "\(details.showName) • \(details.publishDateLabel)",
                    systemImage: "mic.fill",
                    accentHex: details.track.accentHex,
                    artworkURL: details.track.artworkURL
                )
            }
        ),
        HomeShelf(
            id: "astral:shelf:shows-in-orbit",
            title: "Shows in Orbit",
            items: [
                MediaCardItem(
                    id: "astral:show:orbital-frequencies",
                    kind: .playlist,
                    title: "Orbital Frequencies",
                    subtitle: "Podcast • Sound & Cosmos",
                    systemImage: "mic.fill",
                    accentHex: 0x3B5998
                ),
                MediaCardItem(
                    id: "astral:show:signal-craft",
                    kind: .playlist,
                    title: "Signal & Craft",
                    subtitle: "Podcast • Audio Design",
                    systemImage: "antenna.radiowaves.left.and.right",
                    accentHex: 0x5B3A70
                )
            ]
        )
    ]

    static func episode(forTrackID id: String) -> PodcastEpisodeDetails? {
        #if DEBUG
        return episodes.first { $0.id == id || $0.track.id == id }
        #else
        return nil
        #endif
    }

    static func episodes(forShowID id: String) -> [TrackItem] {
        #if DEBUG
        let matched = episodes.filter { $0.showID == id }.map { $0.track }
        return matched.isEmpty ? episodes.map { $0.track } : matched
        #else
        return []
        #endif
    }

    static func formatElapsedTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "0:00"
        }
        let clamped = min(seconds, Double(Int.max / 2))
        let totalSeconds = Int(clamped.rounded(.down))
        if totalSeconds >= 3600 {
            let hours = totalSeconds / 3600
            let minutes = (totalSeconds % 3600) / 60
            let remainingSeconds = totalSeconds % 60
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        }
        return MockCatalog.formatTime(seconds)
    }

    static func formatRemainingTime(current: Double, duration: Double) -> String {
        let safeCurrent = current.isFinite ? max(0, current) : 0
        let safeDuration = duration.isFinite ? max(0, duration) : 0
        let remaining = max(0, safeDuration - safeCurrent)
        guard remaining > 0 else {
            return "-0:00"
        }
        let clamped = min(remaining, Double(Int.max / 2))
        let totalSeconds = Int(clamped.rounded(.down))
        if totalSeconds >= 3600 {
            let hours = totalSeconds / 3600
            let minutes = (totalSeconds % 3600) / 60
            let seconds = totalSeconds % 60
            return String(format: "-%d:%02d:%02d", hours, minutes, seconds)
        }
        return "-\(MockCatalog.formatTime(remaining))"
    }
}
