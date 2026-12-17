// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/automix/ (BeatTracker.Grid, TrackAnalysis, Sections,
// DurationBounds, MixPlan, CustomTransition).
// Pure Swift (Foundation only, iOS 15+ / iOS 16+ / macOS 12+ compatible).

import Foundation

// MARK: - Beat Grid & Phase Statistics

/// Distance of measured beats from a constant-tempo grid (microseconds).
public struct PhaseStats: Codable, Equatable, Sendable {
    public let medianUs: Int64
    public let p95Us: Int64

    public init(medianUs: Int64, p95Us: Int64) {
        self.medianUs = medianUs
        self.p95Us = p95Us
    }
}

/// Constant-tempo beat grid over a section of a track (`beat(k) = first + k * period`).
public struct BeatGrid: Codable, Equatable, Sendable {
    public let first: Double
    public let period: Double
    public let count: Int
    public let steadiness: Double
    public let driftMs: Double
    public let contrast: Double

    public var bpm: Double { period > 0 ? 60.0 / period : 0 }
    public var last: Double { beat(max(0, count - 1)) }

    /// Steady enough to beat-match: >= 16 beats, >= 60% steady, <= 30 ms drift.
    public var isReliable: Bool {
        count >= 16 && steadiness >= 0.6 && driftMs <= 30.0
    }

    public init(
        first: Double,
        period: Double,
        count: Int,
        steadiness: Double = 0.85,
        driftMs: Double = 5.0,
        contrast: Double = 2.0
    ) {
        self.first = first
        self.period = period
        self.count = count
        self.steadiness = steadiness
        self.driftMs = driftMs
        self.contrast = contrast
    }

    public func beat(_ k: Int) -> Double {
        first + Double(k) * period
    }

    public func index(at time: Double) -> Double {
        period > 0 ? (time - first) / period : 0
    }
}

// MARK: - Section Detection (mirrors Android Sections.kt)

public struct SectionMap: Equatable, Sendable {
    public let starts: [Int]
    public let strengths: [Float]

    public init(starts: [Int], strengths: [Float]) {
        self.starts = starts
        self.strengths = strengths
    }
}

public enum SectionDetector {
    /// Detects strong local structural boundaries in bars from per-bar spectral novelty.
    public static func detect(novelty: [Float]) -> SectionMap {
        var strengths = Array(repeating: Float(0), count: novelty.count)
        guard novelty.count >= 12 else {
            return SectionMap(starts: [], strengths: strengths)
        }
        let finite = novelty.filter(\.isFinite).sorted()
        guard !finite.isEmpty else {
            return SectionMap(starts: [], strengths: strengths)
        }
        let median = finite[finite.count / 2]
        let deviations = finite.map { abs($0 - median) }.sorted()
        let mad = deviations[deviations.count / 2]
        let threshold = median + max(0.65, mad * 2.5)
        let p90Idx = min(finite.count - 1, Int(Double(finite.count) * 0.9))
        let scale = max(0.9, finite[p90Idx] - median)

        var peaks: [Int] = []
        for bar in 4..<(novelty.count - 4) {
            let value = novelty[bar]
            guard value.isFinite, value >= threshold else { continue }
            let lo = max(0, bar - 2)
            let hi = min(novelty.count - 1, bar + 2)
            var isPeak = true
            for other in lo...hi {
                if novelty[other] > value || (novelty[other] == value && other < bar) {
                    isPeak = false
                    break
                }
            }
            if isPeak {
                peaks.append(bar)
            }
        }
        peaks.sort { novelty[$0] > novelty[$1] }

        var kept: [Int] = []
        for bar in peaks {
            if kept.contains(where: { abs($0 - bar) < 4 }) { continue }
            kept.append(bar)
            let raw = (novelty[bar] - median) / scale * 0.75
            strengths[bar] = min(max(raw, 0), 1)
        }
        kept.sort()
        return SectionMap(starts: kept, strengths: strengths)
    }
}

// MARK: - Track Analysis (mirrors Android TrackAnalysis.kt)

/// Per-track musical & acoustic analysis used by `MixPlanner` and transition previews.
public struct TrackAnalysis: Codable, Equatable, Sendable {
    public static let formatVersion = 410
    public static let waveformHz: Double = 10.0
    private static let sungBarShare: Double = 0.3
    private static let sungRisk: Float = 0.95
    private static let unsungRisk: Float = 0.02

    public let duration: Double
    public let contentStart: Double
    public let contentEnd: Double
    public let loudnessDb: Double
    /// 0..11 major (C = 0), 12..23 minor (A minor = 21), -1 unknown.
    public let key: Int
    public let keyStrength: Double
    public let bpm: Double
    public let steady: Bool
    public let head: BeatGrid?
    public let tail: BeatGrid?
    public let beats: [Double]
    public let barStarts: [Double]
    public let barDb: [Float]
    public let barLowDb: [Float]
    public let barHighDb: [Float]
    public let barCentre: [Float]
    public let barNovelty: [Float]
    public let phraseOffset: Int
    public let stereo: Bool
    public let headDown: Double
    public let tailDown: Double
    public let note: String
    public let barVocalRisk: [Float]
    public let audioKey: String
    public let barBassDb: [Float]
    public let headPhase: PhaseStats?
    public let tailPhase: PhaseStats?
    public let headMetre: Float
    public let tailMetre: Float
    public let modelBeats: [Double]
    public let barDownConfidence: [Float]
    public let voiceKnown: Bool
    public let rawWaveform10Hz: [Float]

    public var bars: Int { barStarts.count }
    public var camelotKey: String { MixPlanner.camelotCode(forKey: key) }

    public var sections: SectionMap {
        SectionDetector.detect(novelty: barNovelty)
    }

    public init(
        duration: Double,
        contentStart: Double = 0.0,
        contentEnd: Double? = nil,
        loudnessDb: Double = -14.0,
        key: Int = -1,
        keyStrength: Double = 0.0,
        bpm: Double = 120.0,
        steady: Bool = true,
        head: BeatGrid? = nil,
        tail: BeatGrid? = nil,
        beats: [Double] = [],
        barStarts: [Double] = [],
        barDb: [Float] = [],
        barLowDb: [Float] = [],
        barHighDb: [Float] = [],
        barCentre: [Float] = [],
        barNovelty: [Float] = [],
        phraseOffset: Int = 0,
        stereo: Bool = true,
        headDown: Double = .nan,
        tailDown: Double = .nan,
        note: String = "",
        barVocalRisk: [Float]? = nil,
        audioKey: String = "",
        barBassDb: [Float]? = nil,
        headPhase: PhaseStats? = nil,
        tailPhase: PhaseStats? = nil,
        headMetre: Float = 0,
        tailMetre: Float = 0,
        modelBeats: [Double] = [],
        barDownConfidence: [Float] = [],
        voiceKnown: Bool = false,
        rawWaveform10Hz: [Float] = []
    ) {
        self.duration = duration
        self.contentStart = contentStart
        self.contentEnd = contentEnd ?? duration
        self.loudnessDb = loudnessDb
        self.key = key
        self.keyStrength = keyStrength
        self.bpm = bpm
        self.steady = steady
        self.head = head
        self.tail = tail
        self.beats = beats
        self.barStarts = barStarts
        self.barDb = barDb
        self.barLowDb = barLowDb
        self.barHighDb = barHighDb
        self.barCentre = barCentre
        self.barNovelty = barNovelty
        self.phraseOffset = phraseOffset
        self.stereo = stereo
        self.headDown = headDown
        self.tailDown = tailDown
        self.note = note
        self.barVocalRisk = barVocalRisk ?? Array(repeating: 0, count: barStarts.count)
        self.audioKey = audioKey
        self.barBassDb = barBassDb ?? barLowDb
        self.headPhase = headPhase
        self.tailPhase = tailPhase
        self.headMetre = headMetre
        self.tailMetre = tailMetre
        self.modelBeats = modelBeats
        self.barDownConfidence = barDownConfidence
        self.voiceKnown = voiceKnown
        self.rawWaveform10Hz = rawWaveform10Hz
    }

    /// Bar index containing `time` (seconds), or `-1` before the first bar.
    public func barAt(_ time: Double) -> Int {
        var lo = 0
        var hi = bars - 1
        var ans = -1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            if barStarts[mid] <= time {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    public func barEnd(_ index: Int) -> Double {
        if index + 1 < bars {
            return barStarts[index + 1]
        }
        return contentEnd
    }

    /// Position within the local 8-bar phrase (`0` at a phrase boundary, `4` at its midpoint).
    public func phrasePos(_ barIndex: Int) -> Int {
        let starts = sections.starts
        var anchor = phraseOffset
        for s in starts where s <= barIndex {
            anchor = s
        }
        let mod = (barIndex - anchor) % 8
        return mod < 0 ? mod + 8 : mod
    }

    /// Returns a copy with per-bar vocal risk computed from timed lyrics spans `(startSec, endSec)`.
    public func withSung(spans: [(startSec: Double, endSec: Double)]) -> TrackAnalysis {
        let clamped = spans
            .filter { $0.startSec.isFinite && $0.endSec.isFinite }
            .map { (start: max(contentStart, $0.startSec), end: min(contentEnd, $0.endSec)) }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }

        var merged: [(start: Double, end: Double)] = []
        for span in clamped {
            if let last = merged.last, span.start <= last.end {
                merged[merged.count - 1] = (last.start, max(last.end, span.end))
            } else {
                merged.append(span)
            }
        }

        var firstSpan = 0
        var risks = Array(repeating: Float(0), count: bars)
        for i in 0..<bars {
            let from = barStarts[i]
            let to = barEnd(i)
            while firstSpan < merged.count && merged[firstSpan].end <= from {
                firstSpan += 1
            }
            var sung = 0.0
            var j = firstSpan
            while j < merged.count && merged[j].start < to {
                let s = merged[j]
                sung += max(0.0, min(to, s.end) - max(from, s.start))
                j += 1
            }
            risks[i] = (to > from && sung / (to - from) >= Self.sungBarShare) ? Self.sungRisk : Self.unsungRisk
        }

        return TrackAnalysis(
            duration: duration,
            contentStart: contentStart,
            contentEnd: contentEnd,
            loudnessDb: loudnessDb,
            key: key,
            keyStrength: keyStrength,
            bpm: bpm,
            steady: steady,
            head: head,
            tail: tail,
            beats: beats,
            barStarts: barStarts,
            barDb: barDb,
            barLowDb: barLowDb,
            barHighDb: barHighDb,
            barCentre: barCentre,
            barNovelty: barNovelty,
            phraseOffset: phraseOffset,
            stereo: stereo,
            headDown: headDown,
            tailDown: tailDown,
            note: note,
            barVocalRisk: risks,
            audioKey: audioKey,
            barBassDb: barBassDb,
            headPhase: headPhase,
            tailPhase: tailPhase,
            headMetre: headMetre,
            tailMetre: tailMetre,
            modelBeats: modelBeats,
            barDownConfidence: barDownConfidence,
            voiceKnown: true,
            rawWaveform10Hz: rawWaveform10Hz
        )
    }

    /// 10 Hz normalized amplitude envelope in `0...1` across `0...duration`.
    public func waveform10Hz() -> [Float] {
        if !rawWaveform10Hz.isEmpty {
            return rawWaveform10Hz.map { min(max($0, 0), 1) }
        }
        let count = max(1, Int(ceil(max(0.1, duration) * Self.waveformHz)))
        let baseLoud = (loudnessDb.isFinite && loudnessDb > -80.0) ? loudnessDb : -18.0
        var minDb = baseLoud - 24.0
        var maxDb = baseLoud + 6.0
        if barDb.count >= 4 {
            let sorted = barDb.filter { $0.isFinite && $0 > -100 }.sorted()
            if sorted.count >= 2 {
                let p05 = Double(sorted[Int(Double(sorted.count - 1) * 0.05)])
                let p98 = Double(sorted[Int(Double(sorted.count - 1) * 0.98)])
                if p98 > p05 + 3.0 {
                    minDb = min(minDb, p05 - 3.0)
                    maxDb = max(maxDb, p98 + 1.5)
                }
            }
        }
        let dbSpan = max(6.0, maxDb - minDb)
        var out = Array(repeating: Float(0), count: count)
        for i in 0..<count {
            let t = (Double(i) + 0.5) / Self.waveformHz
            if t < contentStart || t > contentEnd {
                let dist = t < contentStart ? contentStart - t : t - contentEnd
                out[i] = min(max(Float(0.04 * exp(-dist * 3.0)), 0), 1)
                continue
            }
            let levelDb: Double
            if bars == 0 || barDb.isEmpty {
                levelDb = baseLoud
            } else {
                let b = barAt(t)
                if b < 0 {
                    levelDb = Double(barDb[0])
                } else if b >= bars - 1 || b + 1 >= barDb.count {
                    levelDb = Double(barDb[min(b, barDb.count - 1)])
                } else {
                    let t0 = barStarts[b]
                    let t1 = barStarts[b + 1]
                    let frac = t1 > t0 ? min(max((t - t0) / (t1 - t0), 0), 1) : 0
                    levelDb = Double(barDb[b]) + Double(barDb[b + 1] - barDb[b]) * frac
                }
            }
            let norm = 0.08 + 0.77 * min(max((levelDb - minDb) / dbSpan, 0), 1)
            out[i] = min(max(Float(norm), 0), 1)
        }
        return out
    }

    /// Resamples the 10 Hz waveform over `[fromSec, toSec]` into `bins` values in `0...1`.
    public func sampleWaveform(fromSec: Double, toSec: Double, bins: Int) -> [Float] {
        let n = max(0, bins)
        var out = Array(repeating: Float(0), count: n)
        guard n > 0, duration > 0, fromSec.isFinite, toSec.isFinite, toSec > fromSec else {
            return out
        }
        let wf = waveform10Hz()
        guard !wf.isEmpty else { return out }
        let span = toSec - fromSec
        for b in 0..<n {
            let t0 = fromSec + span * Double(b) / Double(n)
            let t1 = fromSec + span * Double(b + 1) / Double(n)
            if t1 <= 0 || t0 >= duration { continue }
            let c0 = min(max(t0, 0), duration)
            let c1 = min(max(t1, 0), duration)
            guard c1 > c0 else { continue }
            let coverage = Float(min(max((c1 - c0) / (t1 - t0), 0), 1))
            let s0 = c0 * Self.waveformHz
            let s1 = c1 * Self.waveformHz
            let value: Float
            if s1 - s0 <= 1.0 {
                let mid = min(max((s0 + s1) * 0.5 - 0.5, 0), Double(wf.count - 1))
                let idx = Int(mid)
                let next = min(wf.count - 1, idx + 1)
                let frac = Float(mid - Double(idx))
                value = wf[idx] + (wf[next] - wf[idx]) * frac
            } else {
                let i0 = min(max(Int(s0), 0), wf.count - 1)
                let i1 = min(max(Int(ceil(s1)), i0 + 1), wf.count)
                var peak: Float = 0
                var sumSq = 0.0
                for i in i0..<i1 {
                    let v = wf[i]
                    if v > peak { peak = v }
                    sumSq += Double(v * v)
                }
                let rms = Float(sqrt(sumSq / Double(i1 - i0)))
                value = 0.65 * peak + 0.35 * rms
            }
            out[b] = min(max(value * coverage, 0), 1)
        }
        return out
    }
}

// MARK: - Duration Bounds (mirrors Android DurationBounds.kt)

/// Hard elapsed-time limits for a transition window.
public struct DurationBounds: Equatable, Sendable {
    public let minSeconds: Double
    public let maxSeconds: Double

    public var isUnbounded: Bool {
        minSeconds == 0.0 && maxSeconds == .infinity
    }

    public var minUs: Int64 {
        Int64(ceil(minSeconds * 1_000_000.0))
    }

    public var maxUs: Int64 {
        maxSeconds == .infinity ? Int64.max : Int64(floor(maxSeconds * 1_000_000.0))
    }

    public init(minSeconds: Double = 0.0, maxSeconds: Double = .infinity) {
        let safeMin = (minSeconds.isFinite && minSeconds >= 0) ? minSeconds : 0.0
        let safeMax = (!maxSeconds.isNaN && maxSeconds > 0) ? max(safeMin, maxSeconds) : .infinity
        self.minSeconds = safeMin
        self.maxSeconds = safeMax
    }

    public func contains(_ seconds: Double) -> Bool {
        seconds.isFinite && seconds > 0 && seconds >= minSeconds && seconds <= maxSeconds
    }

    public func forPlaybackRate(_ rate: Double) -> DurationBounds {
        guard rate.isFinite, rate > 0 else { return self }
        if isUnbounded || rate == 1.0 { return self }
        return DurationBounds(
            minSeconds: min(minSeconds * rate, Double.greatestFiniteMagnitude),
            maxSeconds: maxSeconds * rate
        )
    }
}

// MARK: - Mix Plan & Custom Transition (mirrors MixPlan.kt & CustomTransition.kt)

public enum MixStyle: String, Codable, Equatable, Sendable {
    case blend = "BLEND"
    case cut = "CUT"
    case fade = "FADE"
}

/// Instantaneous linear deck gains and EQ band levels (dB, `0` = untouched) during a mix.
public struct MixLevels: Equatable, Sendable {
    public let gainA: Double
    public let gainB: Double
    public let lowA: Double
    public let lowB: Double
    public let highA: Double
    public let highB: Double

    public init(gainA: Double, gainB: Double, lowA: Double, lowB: Double, highA: Double, highB: Double) {
        self.gainA = gainA
        self.gainB = gainB
        self.lowA = lowA
        self.lowB = lowB
        self.highA = highA
        self.highB = highB
    }
}

/// Complete timing, tempo-match, loudness-match, and EQ/fader plan from track A to track B.
public struct MixPlan: Codable, Equatable, Sendable {
    /// Band "killed" level in dB.
    public static let killDB: Double = -30.0

    public let style: MixStyle
    public let exitA: Double
    public let entryB: Double
    public let length: Double
    public let speedB: Double
    public let beats: Int
    public let swapAt: Double
    public let beatShare: Double
    public let matchB: Double
    public let restoreSec: Double
    public let note: String
    public let matchA: Double
    public let filtered: Bool

    public var isSynced: Bool { style != .fade }
    public var endA: Double { exitA + length }
    public var resumeB: Double { entryB + length * speedB }

    public init(
        style: MixStyle,
        exitA: Double,
        entryB: Double,
        length: Double,
        speedB: Double,
        beats: Int,
        swapAt: Double,
        beatShare: Double,
        matchB: Double,
        restoreSec: Double,
        note: String,
        matchA: Double = 1.0,
        filtered: Bool = false
    ) {
        self.style = style
        self.exitA = exitA
        self.entryB = entryB
        self.length = length
        self.speedB = speedB
        self.beats = beats
        self.swapAt = swapAt
        self.beatShare = beatShare
        self.matchB = matchB
        self.restoreSec = restoreSec
        self.note = note
        self.matchA = matchA
        self.filtered = filtered
    }

    /// Evaluates both decks' linear gains and low/high EQ levels at normalized progress `x` (`0...1`).
    public func levels(at x: Double) -> MixLevels {
        if x <= 0 { return MixLevels(gainA: 1.0, gainB: 0.0, lowA: 0.0, lowB: Self.killDB, highA: 0.0, highB: 0.0) }
        if x >= 1 { return MixLevels(gainA: 0.0, gainB: matchB, lowA: Self.killDB, lowB: 0.0, highA: 0.0, highB: 0.0) }
        let raw = rawLevels(at: x)
        let down = 1.0 - (1.0 - matchA) * Self.smooth(min(max(x / 0.5, 0.0), 1.0))
        let a = raw.gainA * down
        let b = raw.gainB
        let power = a * a + b * b
        let scale = power > 1.0 ? 1.0 / sqrt(power) : 1.0
        if scale == 1.0 && down == 1.0 { return raw }
        return MixLevels(gainA: a * scale, gainB: b * scale, lowA: raw.lowA, lowB: raw.lowB, highA: raw.highA, highB: raw.highB)
    }

    private func rawLevels(at x: Double) -> MixLevels {
        switch style {
        case .blend:
            let s = max(0.001, min(0.999, swapAt))
            let ramp = max(beatShare, 0.0001)
            let gB = x < s
                ? 0.8 * pow(sin(.pi / 2.0 * (x / s)), 0.8)
                : 0.8 + 0.2 * min(max((x - s) / (1.0 - s), 0.0), 1.0)
            let gA = x < s
                ? 1.0
                : cos(.pi / 2.0 * min(max((x - s) / (1.0 - s), 0.0), 1.0))
            let swap = min(max((x - s) / ramp, 0.0), 1.0)
            let lowA = Self.killDB * Self.smooth(swap)
            let lowB = Self.killDB * (1.0 - Self.smooth(swap))
            let highA = x > 0.7 ? -15.0 * ((x - 0.7) / 0.3) : 0.0
            let highB = x < s ? -6.0 * (1.0 - x / s) : 0.0
            return MixLevels(gainA: gA, gainB: gB * matchB, lowA: lowA, lowB: lowB, highA: highA, highB: highB)

        case .cut:
            let gA = cos(.pi / 2.0 * x)
            return MixLevels(
                gainA: gA,
                gainB: matchB * min(x / 0.04, 1.0),
                lowA: Self.killDB,
                lowB: 0.0,
                highA: -10.0 * x,
                highB: 0.0
            )

        case .fade:
            if filtered {
                let s = max(0.001, min(0.999, swapAt))
                let ramp = max(beatShare, 0.0001)
                let gB = x < s
                    ? 0.6 * sin(.pi / 2.0 * (x / s))
                    : 0.6 + 0.4 * min(max((x - s) / (1.0 - s), 0.0), 1.0)
                let gA = x < s
                    ? 1.0
                    : cos(.pi / 2.0 * min(max((x - s) / (1.0 - s), 0.0), 1.0))
                let swap = Self.smooth(min(max((x - s) / ramp, 0.0), 1.0))
                return MixLevels(
                    gainA: gA,
                    gainB: gB * matchB,
                    lowA: Self.killDB * swap,
                    lowB: Self.killDB * (1.0 - swap),
                    highA: x > s ? -18.0 * ((x - s) / (1.0 - s)) : 0.0,
                    highB: x < s ? -9.0 * (1.0 - x / s) : 0.0
                )
            } else {
                let gA = cos(.pi / 2.0 * x)
                let gB = sin(.pi / 2.0 * x)
                return MixLevels(
                    gainA: gA,
                    gainB: gB * matchB,
                    lowA: Self.killDB * Self.smooth(min(max((x - 0.4) / 0.3, 0.0), 1.0)),
                    lowB: Self.killDB * (1.0 - Self.smooth(min(max(x / 0.6, 0.0), 1.0))),
                    highA: -12.0 * x,
                    highB: 0.0
                )
            }
        }
    }

    public func progress(atTimeA tA: Double) -> Double {
        length > 0 ? (tA - exitA) / length : 1.0
    }

    public func targetB(atTimeA tA: Double) -> Double {
        entryB + (tA - exitA) * speedB
    }

    public func speedAfter(timeB tB: Double) -> Double {
        let past = tB - resumeB
        if past <= 0 { return speedB }
        if past >= restoreSec || restoreSec <= 0 { return 1.0 }
        return speedB + (1.0 - speedB) * Self.smooth(past / restoreSec)
    }

    public func gainAfter(timeB tB: Double) -> Double {
        matchB + (1.0 - matchB) * Self.smooth(min(max((tB - resumeB) / 8.0, 0.0), 1.0))
    }

    private static func smooth(_ t: Double) -> Double {
        t * t * (3.0 - 2.0 * t)
    }
}

public enum TransitionPreset: String, Codable, Equatable, Sendable {
    case auto = "AUTO"
    case fade = "FADE"
    case rise = "RISE"
    case custom = "CUSTOM"
}

public struct EnvelopePoint: Codable, Equatable, Sendable {
    public let t: Float
    public let gain: Float

    public init(t: Float, gain: Float) {
        self.t = t
        self.gain = gain
    }
}

/// User-authored transition override between two tracks (mirrors Android `CustomTransition`).
public struct CustomTransition: Codable, Equatable, Sendable {
    public static let barChoices = [1, 2, 4, 8, 12, 16]

    public let fromTrackId: String
    public let toTrackId: String
    public let exitA: Double
    public let entryB: Double
    public let overlapBars: Int
    public let overlapSec: Double
    public let preset: TransitionPreset
    public let outgoingCurve: [EnvelopePoint]
    public let incomingCurve: [EnvelopePoint]
    public let eqSwap: Bool
    public let updatedAtMs: Int64

    public init(
        fromTrackId: String,
        toTrackId: String,
        exitA: Double,
        entryB: Double,
        overlapBars: Int = 8,
        overlapSec: Double,
        preset: TransitionPreset = .auto,
        outgoingCurve: [EnvelopePoint] = [],
        incomingCurve: [EnvelopePoint] = [],
        eqSwap: Bool = true,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1_000)
    ) {
        self.fromTrackId = fromTrackId
        self.toTrackId = toTrackId
        self.exitA = exitA
        self.entryB = entryB
        self.overlapBars = overlapBars
        self.overlapSec = overlapSec
        self.preset = preset
        self.outgoingCurve = outgoingCurve
        self.incomingCurve = incomingCurve
        self.eqSwap = eqSwap
        self.updatedAtMs = updatedAtMs
    }

    public func gainA(at x: Float) -> Float {
        let u = x.isFinite ? min(max(x, 0), 1) : 0
        let valid = Self.normalizeCurve(outgoingCurve)
        if !valid.isEmpty { return Self.evaluateCurve(valid, at: u) }
        switch preset {
        case .fade, .auto, .custom:
            return min(max(Float(cos(Double(u) * .pi / 2.0)), 0), 1)
        case .rise:
            return Self.evaluateCurve(Self.riseOutgoing, at: u)
        }
    }

    public func gainB(at x: Float) -> Float {
        let u = x.isFinite ? min(max(x, 0), 1) : 0
        let valid = Self.normalizeCurve(incomingCurve)
        if !valid.isEmpty { return Self.evaluateCurve(valid, at: u) }
        switch preset {
        case .fade, .auto, .custom:
            return min(max(Float(sin(Double(u) * .pi / 2.0)), 0), 1)
        case .rise:
            return Self.evaluateCurve(Self.riseIncoming, at: u)
        }
    }

    public func toMixPlan(analysisA: TrackAnalysis? = nil, analysisB: TrackAnalysis? = nil) -> MixPlan {
        let durA = (analysisA?.duration ?? .infinity)
        let durB = (analysisB?.duration ?? .infinity)
        let safeExitA = exitA.isFinite ? min(max(exitA, 0), max(0, durA - 0.5)) : 0
        let safeEntryB = entryB.isFinite ? min(max(entryB, 0), max(0, durB - 0.5)) : 0

        var speedB = 1.0
        if let a = analysisA, let b = analysisB {
            let bpmA = a.tail?.bpm ?? a.bpm
            let bpmB = b.head?.bpm ?? b.bpm
            if bpmA.isFinite, bpmB.isFinite, bpmA > 40, bpmB > 40 {
                let match = MixPlanner.tempoMatch(bpmA: bpmA, bpmB: bpmB)
                if match.speed >= 0.85 && match.speed <= 1.15 {
                    speedB = match.speed
                }
            }
        }
        let remA = durA.isFinite ? max(0.5, durA - safeExitA) : 60.0
        let remB = durB.isFinite ? max(0.5, (durB - safeEntryB) / speedB) : 60.0
        let maxOverlap = max(0.5, min(60.0, min(remA, remB)))
        let rawOverlap = (overlapSec.isFinite && overlapSec > 0) ? overlapSec : Double(max(1, overlapBars)) * 2.0
        let safeOverlap = min(max(rawOverlap, 0.5), maxOverlap)
        let safeBars = min(max(overlapBars, 1), 64)
        let beats = safeBars * 4

        let (matchA, matchB): (Double, Double)
        if let a = analysisA, let b = analysisB {
            matchA = MixPlanner.matchGainA(a: a, b: b)
            matchB = MixPlanner.matchGainB(a: a, b: b)
        } else {
            matchA = 1.0
            matchB = 1.0
        }

        let style: MixStyle = (preset != .fade || abs(speedB - 1.0) > 1e-4) ? .blend : .fade
        return MixPlan(
            style: style,
            exitA: safeExitA,
            entryB: safeEntryB,
            length: safeOverlap,
            speedB: speedB,
            beats: beats,
            swapAt: eqSwap ? 0.5 : 0.0,
            beatShare: 1.0 / Double(max(1, beats)),
            matchB: matchB,
            restoreSec: abs(speedB - 1.0) < 1e-4 ? 0.0 : 8.0,
            note: "custom (\(preset.rawValue.lowercased()))",
            matchA: matchA
        )
    }

    private static let riseOutgoing = [
        EnvelopePoint(t: 0, gain: 1),
        EnvelopePoint(t: 0.25, gain: 1),
        EnvelopePoint(t: 0.5, gain: 0.95),
        EnvelopePoint(t: 0.75, gain: 0.45),
        EnvelopePoint(t: 1, gain: 0),
    ]

    private static let riseIncoming = [
        EnvelopePoint(t: 0, gain: 0),
        EnvelopePoint(t: 0.25, gain: 0.45),
        EnvelopePoint(t: 0.5, gain: 0.82),
        EnvelopePoint(t: 0.75, gain: 0.95),
        EnvelopePoint(t: 1, gain: 1),
    ]

    private static func normalizeCurve(_ points: [EnvelopePoint]) -> [EnvelopePoint] {
        let sorted = points
            .filter { $0.t.isFinite && $0.gain.isFinite }
            .map { EnvelopePoint(t: min(max($0.t, 0), 1), gain: min(max($0.gain, 0), 1)) }
            .sorted { $0.t < $1.t }
        guard sorted.count > 1 else { return sorted }
        var dedup: [EnvelopePoint] = []
        for pt in sorted {
            if let last = dedup.last, abs(last.t - pt.t) <= 1e-6 {
                dedup[dedup.count - 1] = pt
            } else {
                dedup.append(pt)
            }
        }
        return dedup
    }

    private static func evaluateCurve(_ points: [EnvelopePoint], at x: Float) -> Float {
        guard !points.isEmpty else { return 0 }
        let u = min(max(x, 0), 1)
        if u <= points.first!.t { return points.first!.gain }
        if u >= points.last!.t { return points.last!.gain }
        for i in 0..<(points.count - 1) {
            let p0 = points[i]
            let p1 = points[i + 1]
            let dt = p1.t - p0.t
            guard dt > 1e-6 else { continue }
            if u >= p0.t && u <= p1.t {
                let frac = min(max((u - p0.t) / dt, 0), 1)
                return min(max(p0.gain + (p1.gain - p0.gain) * frac, 0), 1)
            }
        }
        return points.last!.gain
    }
}
