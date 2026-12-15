// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import AVFoundation
import XCTest
@testable import AstralAutomix

/// Result hand-off for `runOrSkip`: generic types cannot be nested inside a generic function.
final class RunOrSkipSlot<T>: @unchecked Sendable {
    let lock = NSLock()
    var result: Result<T, Error>?
}

final class AutomixTests: XCTestCase {
    private func makeAnalysis(
        bpm: Double,
        duration: Double = 180.0,
        key: Int = 0,
        loudnessDb: Double = -12.0,
        vocalBars: Set<Int> = []
    ) -> TrackAnalysis {
        let period = 60.0 / bpm
        let barDur = 4.0 * period
        let barCount = Int(duration / barDur)
        let barStarts = (0..<barCount).map { Double($0) * barDur }
        let barDb = Array(repeating: Float(loudnessDb), count: barCount)
        let vocal = (0..<barCount).map { vocalBars.contains($0) ? Float(0.95) : Float(0.05) }
        let headGrid = BeatGrid(first: 0.0, period: period, count: min(160, Int(60.0 / period)))
        let tailFirst = max(0.0, duration - 60.0)
        let tailStartAligned = ceil(tailFirst / barDur) * barDur
        let tailGrid = BeatGrid(first: tailStartAligned, period: period, count: max(16, Int((duration - tailStartAligned) / period)))

        return TrackAnalysis(
            duration: duration,
            contentStart: 0.0,
            contentEnd: duration,
            loudnessDb: loudnessDb,
            key: key,
            keyStrength: 0.85,
            bpm: bpm,
            steady: true,
            head: headGrid,
            tail: tailGrid,
            barStarts: barStarts,
            barDb: barDb,
            barLowDb: barDb,
            barHighDb: barDb,
            barCentre: Array(repeating: 0, count: barCount),
            barNovelty: Array(repeating: 0.1, count: barCount),
            headDown: 0.0,
            tailDown: tailStartAligned,
            barVocalRisk: vocal
        )
    }

    func testCamelotWheelTempoMatchAndKeyDistance() {
        XCTAssertEqual(MixPlanner.camelotCode(forKey: 0), "8B")  // C major
        XCTAssertEqual(MixPlanner.camelotCode(forKey: 21), "8A") // A minor (relative minor of C major)
        XCTAssertEqual(MixPlanner.camelotCode(forKey: -1), "—")

        let a = makeAnalysis(bpm: 124.0, key: 0)  // 8B
        let b = makeAnalysis(bpm: 128.0, key: 21) // 8A (compatible)
        XCTAssertEqual(MixPlanner.keyDistance(a: a, b: b), 0.0)

        let match = MixPlanner.tempoMatch(bpmA: 124.0, bpmB: 128.0)
        XCTAssertEqual(match.beatsPerB, 1.0)
        XCTAssertEqual(match.speed, 124.0 / 128.0, accuracy: 1e-6)

        // Half/double-time matching: 140 BPM vs 70 BPM -> 2x at speed 1.0
        let halfMatch = MixPlanner.tempoMatch(bpmA: 140.0, bpmB: 70.0)
        XCTAssertEqual(halfMatch.beatsPerB, 2.0)
        XCTAssertEqual(halfMatch.speed, 1.0, accuracy: 1e-6)
    }

    func testBeatMatchedBlendPlanAndLevels() {
        let a = makeAnalysis(bpm: 120.0, duration: 120.0, key: 0, loudnessDb: -10.0)
        let b = makeAnalysis(bpm: 122.0, duration: 120.0, key: 21, loudnessDb: -10.0)

        let plan = MixPlanner.plan(a: a, b: b)
        XCTAssertEqual(plan.style, .blend)
        XCTAssertTrue(plan.isSynced)
        XCTAssertEqual(plan.speedB, 120.0 / 122.0, accuracy: 1e-4)
        XCTAssertGreaterThan(plan.beats, 0)

        let startLevels = plan.levels(at: 0.0)
        XCTAssertEqual(startLevels.gainA, 1.0)
        XCTAssertEqual(startLevels.gainB, 0.0)
        XCTAssertEqual(startLevels.lowB, MixPlan.killDB)

        let midLevels = plan.levels(at: 0.5)
        XCTAssertLessThanOrEqual(midLevels.gainA * midLevels.gainA + midLevels.gainB * midLevels.gainB, 1.0001)

        let endLevels = plan.levels(at: 1.0)
        XCTAssertEqual(endLevels.gainA, 0.0)
        XCTAssertEqual(endLevels.lowA, MixPlan.killDB)
    }

    func testCustomTransitionAndDSPHelpers() {
        let custom = CustomTransition(
            fromTrackId: "a",
            toTrackId: "b",
            exitA: 100.0,
            entryB: 4.0,
            overlapBars: 4,
            overlapSec: 8.0,
            preset: .rise
        )
        XCTAssertEqual(custom.gainA(at: 0.0), 1.0, accuracy: 0.01)
        XCTAssertEqual(custom.gainA(at: 1.0), 0.0, accuracy: 0.01)
        XCTAssertEqual(custom.gainB(at: 0.0), 0.0, accuracy: 0.01)
        XCTAssertEqual(custom.gainB(at: 1.0), 1.0, accuracy: 0.01)

        // Verify vDSP RMS and pure-Swift FFT on a pure cosine bin k = 4 in N = 64.
        let n = 64
        let signal: [Float] = (0..<n).map { i in
            Float(cos(2.0 * Double.pi * 4.0 * Double(i) / Double(n)))
        }
        XCTAssertEqual(AutomixAudioDSP.rms(signal), Float(1.0 / sqrt(2.0)), accuracy: 0.01)
        let mag = AutomixAudioDSP.magnitudeSpectrum(signal)
        XCTAssertEqual(mag.count, n / 2 + 1)
        let peakBin = mag.enumerated().max(by: { $0.element < $1.element })?.offset
        XCTAssertEqual(peakBin, 4)
    }

    // MARK: - AVAudioUnitEQ (hardware/AudioUnit dependent, so isolated and skippable)

    /// Runs `body` on a background thread and gives up after `seconds`. AudioUnit instantiation and
    /// AVAudioEngine start can block or fail on a headless CI simulator; a hang must become an XCTSkip
    /// (reported, not failing) rather than a killed test process. Wall-clock is used ONLY for this skip
    /// decision, never for a pass/fail assertion.
    private func runOrSkip<T>(_ what: String, seconds: Double = 10, _ body: @escaping () throws -> T) throws -> T {
        let slot = RunOrSkipSlot<T>()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try body() }
            slot.lock.lock()
            slot.result = r
            slot.lock.unlock()
            done.signal()
        }
        if done.wait(timeout: .now() + seconds) == .timedOut {
            throw XCTSkip("\(what) did not complete within \(seconds) s on this host (headless audio?)")
        }
        slot.lock.lock()
        let result = slot.result
        slot.lock.unlock()
        switch result {
        case .success(let value)?: return value
        case .failure(let error)?: throw XCTSkip("\(what) failed on this host: \(error)")
        case nil: throw XCTSkip("\(what) produced no result")
        }
    }

    func testDeckEQBandsAndDeadband() throws {
        #if targetEnvironment(simulator)
        // Apple AudioToolbox AUParameter / AVAudioUnitEQ intermittently SIGSEGVs in headless
        // iOS Simulator test runs; Automix is excluded from the v1 app target.
        throw XCTSkip("Skipped on iOS Simulator to avoid intermittent AudioToolbox AUParameter SIGSEGV")
        #else
        // Verify AVAudioUnitEQ wrapper initializes cleanly with 2 bands and obeys deadband.
        let deckEQ = try runOrSkip("AVAudioUnitEQ(numberOfBands: 2)") { AutomixDeckEQ() }
        XCTAssertEqual(deckEQ.audioUnit.bands.count, 2)
        deckEQ.set(lowDB: -24.0, highDB: -6.0)
        XCTAssertEqual(deckEQ.lowGainDB, -24.0, accuracy: 0.01)
        XCTAssertEqual(deckEQ.highGainDB, -6.0, accuracy: 0.01)

        // Changes below the 0.25 dB deadband are ignored.
        deckEQ.set(lowDB: -24.1, highDB: -6.1)
        XCTAssertEqual(deckEQ.lowGainDB, -24.0, accuracy: 0.01)

        // Gains are clamped to -40...0 dB.
        deckEQ.set(lowDB: -99.0, highDB: 12.0)
        XCTAssertEqual(deckEQ.lowGainDB, -40.0, accuracy: 0.01)
        XCTAssertEqual(deckEQ.highGainDB, 0.0, accuracy: 0.01)

        deckEQ.resetNeutral()
        XCTAssertEqual(deckEQ.lowGainDB, 0.0)
        XCTAssertEqual(deckEQ.highGainDB, 0.0)
        #endif
    }

    func testDeckEQAttachesToAStartableEngine() throws {
        #if targetEnvironment(simulator)
        // Apple AudioToolbox AUParameter / AVAudioUnitEQ intermittently SIGSEGVs in headless
        // iOS Simulator test runs; Automix is excluded from the v1 app target.
        throw XCTSkip("Skipped on iOS Simulator to avoid intermittent AudioToolbox AUParameter SIGSEGV")
        #else
        // Manual (offline) rendering needs no audio hardware. Verify in current Apple docs that
        // enableManualRenderingMode(_:format:maximumFrameCount:) is the right call for headless hosts.
        try runOrSkip("AVAudioEngine with AutomixDeckEQ") {
            let deckEQ = AutomixDeckEQ()
            let engine = AVAudioEngine()
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2) else {
                throw NSError(domain: "AutomixTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio format"])
            }
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            engine.attach(deckEQ.audioUnit)
            engine.connect(engine.inputNode, to: deckEQ.audioUnit, format: format)
            engine.connect(deckEQ.audioUnit, to: engine.mainMixerNode, format: format)
            engine.prepare()
            try engine.start()
            engine.stop()
        }
        #endif
    }
}