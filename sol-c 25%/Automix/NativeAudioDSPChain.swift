// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Real AVFoundation DSP node graph for native AVAudioEngine playback (10-band EQ, speed/pitch, reverb).
//
// IMPORTANT iOS LIMITATION:
// This chain applies ONLY to native local or decrypted offline audio routed through `AVAudioEngine`.
// Spotify and YouTube Music tracks currently play inside `WKWebView` (separate WebContent process),
// where iOS provides no public API to tap or apply EQ, pitch, reverb, or dual-deck AutoMix crossfade.
//
// Verified Apple AVFoundation APIs used:
//   - AVAudioEngine, AVAudioNode, AVAudioFormat
//   - AVAudioUnitEQ(numberOfBands:), globalGain, bands[i] (.filterType, .frequency, .bandwidth, .gain, .bypass)
//   - AVAudioUnitTimePitch (.rate, .pitch, .bypass)
//   - AVAudioUnitReverb (.loadFactoryPreset(.mediumHall), .wetDryMix, .bypass)

import AVFoundation
import Foundation
#if canImport(AstralStorage)
import AstralStorage
#endif

/// Pure-Swift snapshot of the DSP parameters currently requested by `EqualizerPref` and `AudioEffectsPref`.
public struct NativeAudioDSPState: Equatable, Sendable {
    public let eqEnabled: Bool
    public let eqGainsDB: [Float]
    public let eqPreampDB: Float
    public let speed: Float
    public let pitchRatio: Float
    /// Pitch shift in cents (`1200 * log2(pitchRatio)`, clamped to `-2400...2400` for `AVAudioUnitTimePitch`).
    public let pitchCents: Float
    /// Reverb wet/dry mix (`0...100` for `AVAudioUnitReverb`).
    public let reverbWetDryMix: Float
    /// Note: `karaoke` vocal cancellation is persisted in `AudioEffectsPref` but is not applied by
    /// `AVAudioUnit` stock nodes (would require a custom M/S cancellation render tap).
    public let karaokeLevel: Float

    public init(
        eqEnabled: Bool = false,
        eqGainsDB: [Float] = EqCurve.flatGains,
        eqPreampDB: Float = 0,
        speed: Float = 1.0,
        pitchRatio: Float = 1.0,
        reverbWetDryMix: Float = 0,
        karaokeLevel: Float = 0
    ) {
        self.eqEnabled = eqEnabled
        self.eqGainsDB = (0..<EqBands.count).map { idx in
            let v = idx < eqGainsDB.count ? eqGainsDB[idx] : 0
            return min(max(v.isFinite ? v : 0, EqBands.minDB), EqBands.maxDB)
        }
        let clampedPreamp = eqPreampDB.isFinite ? eqPreampDB : 0
        self.eqPreampDB = min(max(clampedPreamp, EqBands.preampMinDB), EqBands.preampMaxDB)
        let clampedSpeed = speed.isFinite ? min(max(speed, 0.5), 2.0) : 1.0
        self.speed = clampedSpeed
        let clampedPitch = pitchRatio.isFinite ? min(max(pitchRatio, 0.5), 2.0) : 1.0
        self.pitchRatio = clampedPitch
        let rawCents = Float(1_200.0 * log2(Double(clampedPitch)))
        self.pitchCents = min(max(rawCents, -2_400.0), 2_400.0)
        let clampedReverb = reverbWetDryMix.isFinite ? min(max(reverbWetDryMix, 0.0), 100.0) : 0.0
        self.reverbWetDryMix = clampedReverb
        let clampedKaraoke = karaokeLevel.isFinite ? min(max(karaokeLevel, 0.0), 1.0) : 0.0
        self.karaokeLevel = clampedKaraoke
    }

    public var isTimePitchBypassed: Bool {
        abs(speed - 1.0) < 0.005 && abs(pitchCents) < 1.0
    }

    public var isReverbBypassed: Bool {
        reverbWetDryMix < 0.5
    }
}

/// Manages a live `AVAudioUnitEQ` (10 bands) -> `AVAudioUnitTimePitch` -> `AVAudioUnitReverb`
/// chain for native `AVAudioEngine` playback, and conforms to `AudioEffectsSink`.
///
/// Audio units are instantiated lazily on `attach(to:source:format:)` so state calculations and
/// preference wiring can be tested safely in headless CI simulators without invoking `AudioToolbox`.
@MainActor
public final class NativeAudioDSPChain: AudioEffectsSink {
    public private(set) var state: NativeAudioDSPState = NativeAudioDSPState()
    public private(set) var isAttached = false

    public private(set) var eqNode: AVAudioUnitEQ?
    public private(set) var timePitchNode: AVAudioUnitTimePitch?
    public private(set) var reverbNode: AVAudioUnitReverb?

    public init() {}

    /// Capabilities exposed when this chain is attached to a live `AVAudioEngine`.
    public var capabilities: AudioPipelineCapabilities {
        AudioPipelineCapabilities.forBackend(isAttached ? .nativeAudioEngine : .nativeAVPlayer)
    }

    /// Attaches the 10-band EQ, TimePitch, and Reverb nodes between `source` and `engine.mainMixerNode`.
    /// Applies the current `state` immediately. Call only for native local/offline `AVAudioEngine` playback.
    public func attach(
        to engine: AVAudioEngine,
        source: AVAudioNode,
        format: AVAudioFormat?
    ) {
        let eq = eqNode ?? Self.makeTenBandEQ()
        let timePitch = timePitchNode ?? AVAudioUnitTimePitch()
        let reverb = reverbNode ?? {
            let r = AVAudioUnitReverb()
            r.loadFactoryPreset(.mediumHall)
            return r
        }()

        eqNode = eq
        timePitchNode = timePitch
        reverbNode = reverb

        engine.attach(eq)
        engine.attach(timePitch)
        engine.attach(reverb)

        engine.connect(source, to: eq, format: format)
        engine.connect(eq, to: timePitch, format: format)
        engine.connect(timePitch, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)

        isAttached = true
        applyStateToAudioUnits()
    }

    /// Applies an `EqTuning` snapshot from `EqualizerPref` (`nil` disables/bypasses the equalizer).
    public func applyEqualizerTuning(_ tuning: EqTuning?) {
        if let tuning {
            state = NativeAudioDSPState(
                eqEnabled: true,
                eqGainsDB: tuning.gainsDB,
                eqPreampDB: tuning.preampDB,
                speed: state.speed,
                pitchRatio: state.pitchRatio,
                reverbWetDryMix: state.reverbWetDryMix,
                karaokeLevel: state.karaokeLevel
            )
        } else {
            state = NativeAudioDSPState(
                eqEnabled: false,
                eqGainsDB: EqCurve.flatGains,
                eqPreampDB: 0,
                speed: state.speed,
                pitchRatio: state.pitchRatio,
                reverbWetDryMix: state.reverbWetDryMix,
                karaokeLevel: state.karaokeLevel
            )
        }
        applyStateToAudioUnits()
    }

    // MARK: - AudioEffectsSink

    public func audioEffectsDidChangeSpeed(_ speed: Float) {
        state = NativeAudioDSPState(
            eqEnabled: state.eqEnabled,
            eqGainsDB: state.eqGainsDB,
            eqPreampDB: state.eqPreampDB,
            speed: speed,
            pitchRatio: state.pitchRatio,
            reverbWetDryMix: state.reverbWetDryMix,
            karaokeLevel: state.karaokeLevel
        )
        applyStateToAudioUnits()
    }

    public func audioEffectsDidChange(speed: Float, pitch: Float, reverb: Float, karaoke: Float) {
        let clampedReverb = reverb.isFinite ? min(max(reverb, 0.0), 1.0) : 0.0
        state = NativeAudioDSPState(
            eqEnabled: state.eqEnabled,
            eqGainsDB: state.eqGainsDB,
            eqPreampDB: state.eqPreampDB,
            speed: speed,
            pitchRatio: pitch,
            reverbWetDryMix: clampedReverb * 100.0,
            karaokeLevel: karaoke
        )
        applyStateToAudioUnits()
    }

    /// Resets EQ and audio effects to neutral pass-through.
    public func resetNeutral() {
        state = NativeAudioDSPState()
        applyStateToAudioUnits()
    }

    // MARK: - Private helpers

    private static func makeTenBandEQ() -> AVAudioUnitEQ {
        let eq = AVAudioUnitEQ(numberOfBands: EqBands.count)
        for index in 0..<EqBands.count {
            let band = eq.bands[index]
            if index == 0 {
                band.filterType = .lowShelf
            } else if index == EqBands.count - 1 {
                band.filterType = .highShelf
            } else {
                band.filterType = .parametric
                band.bandwidth = 1.0
            }
            band.frequency = EqBands.frequencies[index]
            band.gain = 0
            band.bypass = false
        }
        eq.globalGain = 0
        eq.bypass = true
        return eq
    }

    private func applyStateToAudioUnits() {
        if let eq = eqNode {
            eq.bypass = !state.eqEnabled
            eq.globalGain = state.eqEnabled ? state.eqPreampDB : 0
            for index in 0..<min(eq.bands.count, state.eqGainsDB.count) {
                eq.bands[index].gain = state.eqEnabled ? state.eqGainsDB[index] : 0
            }
        }
        if let tp = timePitchNode {
            tp.rate = state.speed
            tp.pitch = state.pitchCents
            tp.bypass = state.isTimePitchBypassed
        }
        if let rev = reverbNode {
            rev.wetDryMix = state.reverbWetDryMix
            rev.bypass = state.isReverbBypassed
        }
    }
}
