// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/automix/MixPlanner.kt.
// Pure Swift (Foundation only, iOS 15+ / iOS 16+ / macOS 12+ compatible).

import Foundation

/// Planner tuning knobs matching Android `MixPlanner.Settings`.
public struct MixPlannerSettings: Equatable, Sendable {
    public let maxStretch: Double
    public let maxSec: Double
    public let fadeSec: Double
    public let lengthBias: Int
    public let style: MixStyle
    public let minBars: Int
    public let maxBars: Int
    public let keyWeight: Double
    public let smoothSec: Double
    public let djMode: Bool
    public let filterSec: Double
    public let durationBounds: DurationBounds

    public init(
        maxStretch: Double = 0.08,
        maxSec: Double = 32.0,
        fadeSec: Double = 6.0,
        lengthBias: Int = 0,
        style: MixStyle = .blend,
        minBars: Int = 2,
        maxBars: Int = 16,
        keyWeight: Double = 1.0,
        smoothSec: Double = 8.0,
        djMode: Bool = false,
        filterSec: Double = 10.0,
        durationBounds: DurationBounds = DurationBounds()
    ) {
        self.maxStretch = maxStretch
        self.maxSec = maxSec
        self.fadeSec = fadeSec
        self.lengthBias = lengthBias
        self.style = style
        self.minBars = minBars
        self.maxBars = maxBars
        self.keyWeight = keyWeight
        self.smoothSec = smoothSec
        self.djMode = djMode
        self.filterSec = filterSec
        self.durationBounds = durationBounds
    }
}

/// Best tempo multiplier aligning track B's beat grid onto track A's (checking 0.5x, 1x, 2x).
public struct TempoMatch: Equatable, Sendable {
    public let speed: Double
    public let beatsPerB: Double

    public init(speed: Double, beatsPerB: Double) {
        self.speed = speed
        self.beatsPerB = beatsPerB
    }
}

/// Vocal clash measurement over the audible middle (`15%...85%`) of a planned transition.
public struct CoVocalStats: Equatable, Sendable {
    public let longestRunSec: Double
    public let totalSec: Double

    public static let none = CoVocalStats(longestRunSec: 0, totalSec: 0)

    public init(longestRunSec: Double, totalSec: Double) {
        self.longestRunSec = longestRunSec
        self.totalSec = totalSec
    }
}

/// Pure-Swift AutoMix transition planner operating on `TrackAnalysis` beat grids,
/// phrase boundaries, Camelot wheel compatibility, loudness matching, and vocal-clash avoidance.
public enum MixPlanner {
    private static let voiceThreshold: Float = 0.6
    private static let wideStretch: Double = 0.08
    private static let standardBars = [32, 24, 16, 12, 8, 6, 4, 2]

    // MARK: - Harmonic & Tempo Helpers

    /// Maps musical key (`0..11` major, `12..23` minor) to Camelot `(number 1...12, isMajor)`.
    public static func camelot(forKey key: Int) -> (number: Int, isMajor: Bool) {
        let isMajor = key < 12
        let tonic = isMajor ? key : floorMod(key - 12 + 3, 12)
        return (floorMod(tonic * 7 + 7, 12) + 1, isMajor)
    }

    public static func camelotCode(forKey key: Int) -> String {
        guard (0...23).contains(key) else { return "—" }
        let c = camelot(forKey: key)
        return "\(c.number)\(c.isMajor ? "B" : "A")"
    }

    /// Harmonic clash penalty (`0` compatible/unknown, `1` near, `2` clash).
    public static func keyDistance(a: TrackAnalysis, b: TrackAnalysis) -> Double {
        guard a.key >= 0, a.keyStrength >= 0.5, b.key >= 0, b.keyStrength >= 0.5 else { return 0.0 }
        let ca = camelot(forKey: a.key)
        let cb = camelot(forKey: b.key)
        let steps = min(floorMod(ca.number - cb.number, 12), floorMod(cb.number - ca.number, 12))
            + (ca.isMajor != cb.isMajor ? 1 : 0)
        if steps <= 1 { return 0.0 }
        if steps == 2 { return 1.0 }
        return 2.0
    }

    /// Finds the closest tempo alignment between `bpmA` and `bpmB` across 0.5x, 1x, and 2x.
    public static func tempoMatch(bpmA: Double, bpmB: Double) -> TempoMatch {
        let candidates = [0.5, 1.0, 2.0].map { mult in
            TempoMatch(speed: bpmA / max(1e-6, bpmB * mult), beatsPerB: mult)
        }
        return candidates.min { abs(log($0.speed)) < abs(log($1.speed)) } ?? TempoMatch(speed: 1.0, beatsPerB: 1.0)
    }

    public static func matchGainB(a: TrackAnalysis, b: TrackAnalysis) -> Double {
        let d = a.loudnessDb - b.loudnessDb
        return d < -1.5 ? pow(10.0, max(d, -6.0) / 20.0) : 1.0
    }

    public static func matchGainA(a: TrackAnalysis, b: TrackAnalysis) -> Double {
        let d = a.loudnessDb - b.loudnessDb
        return d > 1.5 ? pow(10.0, -min(d, 6.0) / 20.0) : 1.0
    }

    // MARK: - Vocal Clash Measurement

    public static func vocalOverlap(
        a: TrackAnalysis, a0: Double, a1: Double,
        b: TrackAnalysis, b0: Double, b1: Double
    ) -> Double {
        guard a1 > a0, b1 > b0, a.bars > 0, b.bars > 0 else { return 0.0 }
        let speed = (b1 - b0) / (a1 - a0)
        var t = a0
        var overlap = 0.0
        var weight = 0.0
        while t < a1 - 1e-6 {
            let ia = a.barAt(t + 1e-6)
            let ib = b.barAt(b0 + (t - a0) * speed + 1e-6)
            guard ia >= 0, ib >= 0 else { return 0.0 }
            let to = min(a1, min(a.barEnd(ia), a0 + (b.barEnd(ib) - b0) / speed))
            if to <= t + 1e-7 { break }
            let x = ((t + to) * 0.5 - a0) / (a1 - a0)
            let audible = 4.0 * x * (1.0 - x)
            let w = (to - t) * audible
            let va = ia < a.barVocalRisk.count ? min(max(Double(a.barVocalRisk[ia]), 0.0), 1.0) : 0.0
            let vb = ib < b.barVocalRisk.count ? min(max(Double(b.barVocalRisk[ib]), 0.0), 1.0) : 0.0
            overlap += va * vb * w
            weight += w
            t = to
        }
        return weight > 0 ? overlap / weight : 0.0
    }

    public static func coVocal(
        a: TrackAnalysis, a0: Double, a1: Double,
        b: TrackAnalysis, b0: Double, b1: Double
    ) -> CoVocalStats {
        guard a1 > a0, b1 > b0, a.bars > 0, b.bars > 0 else { return .none }
        let speed = (b1 - b0) / (a1 - a0)
        let lo = a0 + (a1 - a0) * 0.15
        let hi = a0 + (a1 - a0) * 0.85
        var t = lo
        var run = 0.0
        var longest = 0.0
        var total = 0.0
        while t < hi - 1e-6 {
            let ia = a.barAt(t + 1e-6)
            let ib = b.barAt(b0 + (t - a0) * speed + 1e-6)
            guard ia >= 0, ib >= 0 else { break }
            let to = min(hi, min(a.barEnd(ia), a0 + (b.barEnd(ib) - b0) / speed))
            if to <= t + 1e-7 { break }
            let ra = ia < a.barVocalRisk.count ? a.barVocalRisk[ia] : 0
            let rb = ib < b.barVocalRisk.count ? b.barVocalRisk[ib] : 0
            if ra >= voiceThreshold && rb >= voiceThreshold {
                run += to - t
                total += to - t
                longest = max(longest, run)
            } else {
                run = 0.0
            }
            t = to
        }
        return CoVocalStats(longestRunSec: longest, totalSec: total)
    }

    // MARK: - Transition Planning

    /// Plans an end-of-track transition from `a` to `b` (always returns a playable `MixPlan`).
    public static func plan(
        a: TrackAnalysis,
        b: TrackAnalysis,
        settings: MixPlannerSettings = MixPlannerSettings()
    ) -> MixPlan {
        if let planned = planAfter(a: a, b: b, earliestExit: a.contentStart, settings: settings) {
            return planned
        }
        return MixPlan(
            style: .fade,
            exitA: a.contentStart,
            entryB: b.contentStart,
            length: 0.05,
            speedB: 1.0,
            beats: 0,
            swapAt: 0.5,
            beatShare: 0.1,
            matchB: matchGainB(a: a, b: b),
            restoreSec: 0.0,
            note: "no remaining audio",
            matchA: matchGainA(a: a, b: b)
        )
    }

    /// Nullable bounded planner respecting `settings.durationBounds`.
    public static func planBounded(
        a: TrackAnalysis,
        b: TrackAnalysis,
        settings: MixPlannerSettings = MixPlannerSettings()
    ) -> MixPlan? {
        planAfter(a: a, b: b, earliestExit: a.contentStart, settings: settings)
    }

    /// Plans a transition whose exit on A is at or after `earliestExit`.
    public static func planAfter(
        a: TrackAnalysis,
        b: TrackAnalysis,
        earliestExit: Double,
        settings: MixPlannerSettings = MixPlannerSettings()
    ) -> MixPlan? {
        guard earliestExit.isFinite,
              a.contentEnd > max(a.contentStart, earliestExit) + 0.05,
              b.contentEnd > b.contentStart else {
            return nil
        }

        if settings.style == .fade {
            return makeFade(
                a: a, b: b,
                note: "smooth fade asked",
                requestedSec: settings.smoothSec,
                earliestExit: earliestExit,
                bounds: settings.durationBounds
            )
        }

        let ga = a.tail
        let gb = b.head
        let match: TempoMatch? = {
            guard let ga, let gb, !a.tailDown.isNaN, !b.headDown.isNaN else { return nil }
            return tempoMatch(bpmA: ga.bpm, bpmB: gb.bpm)
        }()

        let tempoInRange = match.map { abs($0.speed - 1.0) <= settings.maxStretch } ?? false

        if settings.style == .blend, let ga, let gb, let match, tempoInRange {
            if let blended = planBlend(a: a, b: b, ga: ga, gb: gb, match: match, settings: settings, earliestExit: earliestExit) {
                return blended
            }
        }

        if settings.style == .blend, !tempoInRange, let ga, !a.tailDown.isNaN {
            if let filtered = planFilteredFade(a: a, b: b, ga: ga, gb: gb, settings: settings, earliestExit: earliestExit) {
                return filtered
            }
        }

        if let ga, !a.tailDown.isNaN {
            if let cutPlan = planCut(a: a, b: b, ga: ga, gb: gb, match: match, settings: settings, earliestExit: earliestExit) {
                return cutPlan
            }
        }

        return makeFade(
            a: a, b: b,
            note: match == nil ? "no checked beat pair" : "no safe blend ahead",
            requestedSec: settings.fadeSec,
            earliestExit: earliestExit,
            bounds: settings.durationBounds
        )
    }

    /// Immediate skip transition starting on the next downbeat at or after `now + lead`.
    public static func planSkip(
        a: TrackAnalysis?,
        b: TrackAnalysis?,
        now: Double,
        lead: Double,
        settings: MixPlannerSettings = MixPlannerSettings()
    ) -> MixPlan {
        let from = now + max(0, lead)
        let gb = b?.head.flatMap { b?.headDown.isNaN == false ? $0 : nil }
        let entryB: Double
        if let b, let gb {
            entryB = firstDownbeat(grid: gb, downbeat: b.headDown, atOrAfter: b.contentStart - 0.08)
        } else {
            entryB = b?.contentStart ?? 0.0
        }
        let gainB = (a != nil && b != nil) ? matchGainB(a: a!, b: b!) : 1.0
        let gainA = (a != nil && b != nil) ? matchGainA(a: a!, b: b!) : 1.0

        if let a, let ga = activeGrid(in: a, at: from), settings.style != .fade {
            let exit = firstDownbeat(grid: ga.grid, downbeat: ga.downbeat, atOrAfter: from)
            let barA = 4.0 * ga.grid.period
            let m = gb.map { tempoMatch(bpmA: ga.grid.bpm, bpmB: $0.bpm) }
            if settings.style == .blend, let m, let gb, abs(m.speed - 1.0) <= settings.maxStretch {
                let bars = (2.0 * barA <= 5.5) ? 2 : 1
                let len = Double(bars) * barA
                return MixPlan(
                    style: .blend,
                    exitA: exit,
                    entryB: entryB,
                    length: len,
                    speedB: m.speed,
                    beats: bars * 4,
                    swapAt: 0.5,
                    beatShare: 1.0 / Double(bars * 4),
                    matchB: gainB,
                    restoreSec: restoreSeconds(speed: m.speed, period: gb.period),
                    note: "skip: \(bars) bar(s) from downbeat",
                    matchA: gainA
                )
            }
            return MixPlan(
                style: .cut,
                exitA: exit,
                entryB: entryB,
                length: 2.0 * ga.grid.period,
                speedB: 1.0,
                beats: 2,
                swapAt: 0.0,
                beatShare: 0.5,
                matchB: gainB,
                restoreSec: 0.0,
                note: "skip: cut on downbeat",
                matchA: gainA
            )
        }

        return MixPlan(
            style: .fade,
            exitA: from,
            entryB: entryB,
            length: 2.5,
            speedB: 1.0,
            beats: 0,
            swapAt: 0.5,
            beatShare: 0.1,
            matchB: gainB,
            restoreSec: 0.0,
            note: settings.style == .fade ? "skip: fade" : "skip: fade (no beat grid)",
            matchA: gainA
        )
    }

    // MARK: - Private Planning Stages

    private static func planBlend(
        a: TrackAnalysis,
        b: TrackAnalysis,
        ga: BeatGrid,
        gb: BeatGrid,
        match: TempoMatch,
        settings: MixPlannerSettings,
        earliestExit: Double
    ) -> MixPlan? {
        let barA = 4.0 * ga.period
        guard barA > 0.2 else { return nil }

        let exits = candidateDownbeats(
            grid: ga,
            downbeat: a.tailDown,
            from: max(max(a.contentStart, earliestExit), a.contentEnd - (settings.djMode ? max(60.0, a.duration * 0.45) : 45.0)),
            to: a.contentEnd - barA
        )
        let entries = candidateDownbeats(
            grid: gb,
            downbeat: b.headDown,
            from: max(0.0, b.contentStart - 0.08),
            to: min(b.contentEnd - barA, b.contentStart + 35.0)
        )
        guard !exits.isEmpty, !entries.isEmpty else { return nil }

        let keyPenalty = keyDistance(a: a, b: b) * settings.keyWeight
        let barCandidates: [Int] = settings.durationBounds.isUnbounded
            ? standardBars
            : Array((1...min(32, max(1, settings.maxBars))).reversed())

        var bestScore = -Double.infinity
        var bestPlan: MixPlan?

        for bars in barCandidates {
            if bars > max(2, settings.maxBars) { continue }
            if abs(match.speed - 1.0) > wideStretch && bars > 16 { continue }
            if match.beatsPerB != 1.0 && bars > 8 { continue }
            let len = Double(bars) * barA
            if !settings.durationBounds.isUnbounded && !settings.durationBounds.contains(len) { continue }
            if len > settings.maxSec + 0.01 && bars > 2 { continue }

            for exit in exits {
                if exit < earliestExit { continue }
                if exit + len > a.contentEnd + 0.05 { continue }
                for entry in entries {
                    let bEnd = entry + len * match.speed
                    if bEnd > b.contentEnd - 2.0 { continue }

                    let vOverlap = vocalOverlap(a: a, a0: exit, a1: exit + len, b: b, b0: entry, b1: bEnd)
                    let co = coVocal(a: a, a0: exit, a1: exit + len, b: b, b0: entry, b1: bEnd)
                    let barExit = a.barAt(exit + 0.05)
                    let barEntry = b.barAt(entry + 0.05)

                    var score = 1.5
                    if barExit >= 0 && a.phrasePos(barExit) == 0 { score += 0.55 }
                    if barEntry >= 0 && b.phrasePos(barEntry) == 0 { score += 0.45 }
                    if bars >= settings.minBars { score += 0.35 }
                    score += Double(settings.lengthBias) * (Double(bars) / 16.0) * 0.3
                    // Prefer exits closer to track A's natural end unless djMode is active.
                    let remainingAfterExit = max(0.0, a.contentEnd - (exit + len))
                    score -= remainingAfterExit * (settings.djMode ? 0.008 : 0.03)
                    // Penalize skipping deep into B's intro.
                    score -= max(0.0, entry - b.contentStart) * 0.025
                    // Penalize vocal clashes & harmonic clashes.
                    score -= vOverlap * 2.5
                    score -= co.longestRunSec * 0.4
                    score -= keyPenalty * 0.35
                    score -= abs(match.speed - 1.0) * 4.0

                    if score > bestScore {
                        bestScore = score
                        bestPlan = MixPlan(
                            style: .blend,
                            exitA: exit,
                            entryB: entry,
                            length: len,
                            speedB: match.speed,
                            beats: bars * 4,
                            swapAt: 0.5,
                            beatShare: 1.0 / Double(bars * 4),
                            matchB: matchGainB(a: a, b: b),
                            restoreSec: restoreSeconds(speed: match.speed, period: gb.period),
                            note: "blend: \(bars) bars (\(Int(ga.bpm.rounded()))->\(Int(gb.bpm.rounded())) BPM)",
                            matchA: matchGainA(a: a, b: b)
                        )
                    }
                }
            }
        }

        return bestPlan
    }

    private static func planFilteredFade(
        a: TrackAnalysis,
        b: TrackAnalysis,
        ga: BeatGrid,
        gb: BeatGrid?,
        settings: MixPlannerSettings,
        earliestExit: Double
    ) -> MixPlan? {
        let len = min(settings.filterSec, min(a.contentEnd - earliestExit, b.contentEnd - b.contentStart) * 0.5)
        guard len >= 2.0 else { return nil }
        if !settings.durationBounds.isUnbounded && !settings.durationBounds.contains(len) { return nil }
        let exit = max(earliestExit, a.contentEnd - len)
        let entry = gb.flatMap { !b.headDown.isNaN ? firstDownbeat(grid: $0, downbeat: b.headDown, atOrAfter: b.contentStart) : nil } ?? b.contentStart
        guard entry + len <= b.contentEnd else { return nil }
        return MixPlan(
            style: .fade,
            exitA: exit,
            entryB: entry,
            length: len,
            speedB: 1.0,
            beats: 0,
            swapAt: 0.5,
            beatShare: min(0.25, ga.period / max(0.5, len)),
            matchB: matchGainB(a: a, b: b),
            restoreSec: 0.0,
            note: "filtered fade: tempos apart",
            matchA: matchGainA(a: a, b: b),
            filtered: true
        )
    }

    private static func planCut(
        a: TrackAnalysis,
        b: TrackAnalysis,
        ga: BeatGrid,
        gb: BeatGrid?,
        match: TempoMatch?,
        settings: MixPlannerSettings,
        earliestExit: Double
    ) -> MixPlan? {
        let len = 2.0 * ga.period
        guard len > 0.2 else { return nil }
        if !settings.durationBounds.isUnbounded && !settings.durationBounds.contains(len) { return nil }
        let exit = firstDownbeat(grid: ga, downbeat: a.tailDown, atOrAfter: max(earliestExit, a.contentEnd - 4.0 * ga.period))
        guard exit + len <= a.contentEnd + 0.1 else { return nil }
        let entry = gb.flatMap { !b.headDown.isNaN ? firstDownbeat(grid: $0, downbeat: b.headDown, atOrAfter: b.contentStart) : nil } ?? b.contentStart
        let speed = match.flatMap { abs($0.speed - 1.0) <= settings.maxStretch ? $0.speed : nil } ?? 1.0
        return MixPlan(
            style: .cut,
            exitA: exit,
            entryB: entry,
            length: len,
            speedB: speed,
            beats: 2,
            swapAt: 0.0,
            beatShare: 0.5,
            matchB: matchGainB(a: a, b: b),
            restoreSec: (speed != 1.0 && gb != nil) ? restoreSeconds(speed: speed, period: gb!.period) : 0.0,
            note: "cut on downbeat",
            matchA: matchGainA(a: a, b: b)
        )
    }

    private static func makeFade(
        a: TrackAnalysis,
        b: TrackAnalysis,
        note: String,
        requestedSec: Double,
        earliestExit: Double,
        bounds: DurationBounds
    ) -> MixPlan? {
        let availA = a.contentEnd - max(a.contentStart, earliestExit)
        let availB = b.contentEnd - b.contentStart
        let clamped = min(max(requestedSec, bounds.minSeconds), bounds.maxSeconds)
        let len = min(clamped, min(availA, availB))
        guard len > 0.05 else { return nil }
        if !bounds.isUnbounded && !bounds.contains(len) { return nil }
        let exit = max(max(a.contentStart, earliestExit), a.contentEnd - len)
        return MixPlan(
            style: .fade,
            exitA: exit,
            entryB: b.contentStart,
            length: len,
            speedB: 1.0,
            beats: 0,
            swapAt: 0.5,
            beatShare: 0.1,
            matchB: matchGainB(a: a, b: b),
            restoreSec: 0.0,
            note: note,
            matchA: matchGainA(a: a, b: b)
        )
    }

    private static func activeGrid(in a: TrackAnalysis, at t: Double) -> (grid: BeatGrid, downbeat: Double)? {
        if let tail = a.tail, !a.tailDown.isNaN, t >= max(tail.first, a.contentEnd - 65.0), t < tail.last {
            return (tail, a.tailDown)
        }
        if let head = a.head, !a.headDown.isNaN, t < head.last, (a.steady || t <= a.contentStart + 65.0) {
            return (head, a.headDown)
        }
        return nil
    }

    private static func firstDownbeat(grid: BeatGrid, downbeat: Double, atOrAfter t: Double) -> Double {
        let bar = 4.0 * grid.period
        guard bar > 0 else { return max(t, downbeat) }
        if downbeat >= t {
            let stepsBack = floor((downbeat - t) / bar)
            return downbeat - stepsBack * bar
        }
        let stepsForward = ceil((t - downbeat) / bar)
        return downbeat + stepsForward * bar
    }

    private static func candidateDownbeats(
        grid: BeatGrid,
        downbeat: Double,
        from: Double,
        to: Double
    ) -> [Double] {
        let bar = 4.0 * grid.period
        guard bar > 0.2, to >= from else { return [] }
        var cur = firstDownbeat(grid: grid, downbeat: downbeat, atOrAfter: from)
        var result: [Double] = []
        while cur <= to + 1e-6 && result.count < 32 {
            result.append(cur)
            cur += bar
        }
        return result
    }

    private static func restoreSeconds(speed: Double, period: Double) -> Double {
        guard abs(speed - 1.0) >= 1e-4 else { return 0.0 }
        let beats = max(16.0, abs(speed - 1.0) / 0.001)
        return ((beats * period) * 10.0).rounded() / 10.0
    }

    private static func floorMod(_ value: Int, _ divisor: Int) -> Int {
        let r = value % divisor
        return r < 0 ? r + divisor : r
    }
}
