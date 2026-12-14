// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Verified Apple APIs used here:
//   - AVFoundation: AVAudioUnitEQ(numberOfBands:), AVAudioUnitEQFilterParameters (.lowShelf, .highShelf,
//     .frequency, .gain, .bypass)
//   - Accelerate: vDSP.rootMeanSquare(_:), vDSP.meanSquare(_:)
// Pure-Swift math is used for Radix-2 FFT so analysis code stays deterministic across iOS/macOS.
// TODO: verify AVAudioUnitTimePitch (rate/pitch/overlap) in current Apple docs before implementing live
//       time-stretched dual-deck playback (SegueStretch).

import Accelerate
import AVFoundation
import Foundation

// MARK: - Verified AVAudioUnitEQ Deck Filter (mirrors Android DeckEq.kt)

/// Two-shelf DJ deck EQ node (`lowShelf` at 180 Hz, `highShelf` at 2500 Hz) backed by Apple's
/// verified `AVAudioUnitEQ` API. Neutral (0 dB) outside a mix.
public final class AutomixDeckEQ {
    public static let lowShelfFrequencyHz: Float = 180.0
    public static let highShelfFrequencyHz: Float = 2_500.0
    public static let minGainDB: Float = -40.0
    public static let maxGainDB: Float = 0.0
    public static let deadbandDB: Float = 0.25

    public let audioUnit: AVAudioUnitEQ
    public private(set) var lowGainDB: Float = 0.0
    public private(set) var highGainDB: Float = 0.0

    public init() {
        let eq = AVAudioUnitEQ(numberOfBands: 2)
        let lowBand = eq.bands[0]
        lowBand.filterType = .lowShelf
        lowBand.frequency = Self.lowShelfFrequencyHz
        lowBand.gain = 0.0
        lowBand.bypass = false

        let highBand = eq.bands[1]
        highBand.filterType = .highShelf
        highBand.frequency = Self.highShelfFrequencyHz
        highBand.gain = 0.0
        highBand.bypass = false

        self.audioUnit = eq
    }

    /// Sets low- and high-shelf band gains in dB (`-40...0`), skipping tiny updates below `deadbandDB`.
    public func set(lowDB: Double, highDB: Double) {
        let clampedLow = min(max(Float(lowDB), Self.minGainDB), Self.maxGainDB)
        let clampedHigh = min(max(Float(highDB), Self.minGainDB), Self.maxGainDB)
        if abs(clampedLow - lowGainDB) < Self.deadbandDB && abs(clampedHigh - highGainDB) < Self.deadbandDB {
            return
        }
        if abs(clampedLow - lowGainDB) >= Self.deadbandDB {
            audioUnit.bands[0].gain = clampedLow
            lowGainDB = clampedLow
        }
        if abs(clampedHigh - highGainDB) >= Self.deadbandDB {
            audioUnit.bands[1].gain = clampedHigh
            highGainDB = clampedHigh
        }
    }

    /// Resets both EQ bands to neutral `0 dB`.
    public func resetNeutral() {
        audioUnit.bands[0].gain = 0.0
        audioUnit.bands[1].gain = 0.0
        lowGainDB = 0.0
        highGainDB = 0.0
    }
}

// MARK: - Verified Accelerate vDSP & Pure-Swift FFT Helpers

/// Signal-level helpers for AutoMix audio analysis using Apple's verified `Accelerate` `vDSP` APIs
/// and a deterministic pure-Swift Radix-2 FFT.
public enum AutomixAudioDSP {
    /// Computes RMS amplitude (`0...1+`) using `Accelerate` `vDSP.rootMeanSquare`.
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0.0 }
        return vDSP.rootMeanSquare(samples)
    }

    /// Computes loudness in dBFS (`20 * log10(rms)`), floored at `-120 dBFS`.
    public static func loudnessDBFS(_ samples: [Float]) -> Double {
        let r = Double(rms(samples))
        guard r > 1e-6 else { return -120.0 }
        return 20.0 * log10(r)
    }

    /// Computes a normalized 10 Hz amplitude envelope (`0...1`) from mono PCM samples.
    public static func extractWaveform10Hz(samples: [Float], sampleRate: Double) -> [Float] {
        guard !samples.isEmpty, sampleRate > 0 else { return [] }
        let hop = max(1, Int((sampleRate / TrackAnalysis.waveformHz).rounded()))
        let count = max(1, (samples.count + hop - 1) / hop)
        var raw = Array(repeating: Float(0), count: count)
        var maxRMS: Float = 0

        for i in 0..<count {
            let start = i * hop
            let end = min(samples.count, start + hop)
            let slice = Array(samples[start..<end])
            let val = vDSP.rootMeanSquare(slice)
            raw[i] = val
            if val > maxRMS { maxRMS = val }
        }
        guard maxRMS > 1e-6 else { return raw }
        return raw.map { min(max($0 / maxRMS, 0), 1) }
    }

    /// Pure-Swift in-place Radix-2 Cooley-Tukey FFT (`real.count` and `imag.count` must be the same power of 2).
    public static func fftInPlace(real: inout [Float], imag: inout [Float]) {
        let n = real.count
        guard n > 1, n == imag.count, (n & (n - 1)) == 0 else { return }

        // Bit-reversal permutation
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while (j & bit) != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j {
                real.swapAt(i, j)
                imag.swapAt(i, j)
            }
        }

        // Butterfly stages
        var length = 2
        while length <= n {
            let half = length >> 1
            let angleStep = -2.0 * Double.pi / Double(length)
            for start in stride(from: 0, to: n, by: length) {
                for k in 0..<half {
                    let angle = angleStep * Double(k)
                    let wr = Float(cos(angle))
                    let wi = Float(sin(angle))
                    let i1 = start + k
                    let i2 = i1 + half
                    let tr = wr * real[i2] - wi * imag[i2]
                    let ti = wr * imag[i2] + wi * real[i2]
                    real[i2] = real[i1] - tr
                    imag[i2] = imag[i1] - ti
                    real[i1] += tr
                    imag[i1] += ti
                }
            }
            length <<= 1
        }
    }

    /// Computes single-sided magnitude spectrum (`n/2 + 1` bins) of a real power-of-two window.
    public static func magnitudeSpectrum(_ window: [Float]) -> [Float] {
        let n = window.count
        guard n > 1, (n & (n - 1)) == 0 else { return [] }
        var real = window
        var imag = Array(repeating: Float(0), count: n)
        fftInPlace(real: &real, imag: &imag)
        let bins = n / 2 + 1
        return (0..<bins).map { hypot(real[$0], imag[$0]) }
    }
}
