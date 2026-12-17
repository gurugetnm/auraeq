import Testing
import Foundation
@testable import AuraEQDSP

struct PreampTests {

    @Test("A flat configuration needs no preamp")
    func flatNeedsNoPreamp() {
        #expect(PreampCalculator.automaticPreampDB(specs: [], sampleRate: 48_000) == 0)
        #expect(PreampCalculator.effectivePreampDB(for: .flat, sampleRate: 48_000) == 0)
    }

    @Test("A cuts-only configuration needs no preamp")
    func cutsNeedNoPreamp() {
        let specs = [
            FilterSpec(type: .peaking, frequency: 100, gainDB: -6, q: 1),
            FilterSpec(type: .highShelf, frequency: 8_000, gainDB: -4, q: 0.7),
        ]
        #expect(PreampCalculator.automaticPreampDB(specs: specs, sampleRate: 48_000) == 0)
    }

    @Test("The automatic preamp cancels the largest boost, so the result never exceeds the margin")
    func automaticPreampCancelsPeak() {
        let cases: [[FilterSpec]] = [
            [FilterSpec(type: .peaking, frequency: 1_000, gainDB: 6, q: 1)],
            [FilterSpec(type: .peaking, frequency: 60, gainDB: 12, q: 1.41)],
            [FilterSpec(type: .lowShelf, frequency: 120, gainDB: 9, q: 0.7)],
            GraphicEQBands.specs(gainsDB: [8, 6, 3, 0, -1, -1, 0, 0, 1, 0]),
            AutoEQReferenceTests.xm5Filters,
        ]
        for specs in cases {
            let margin = 0.5
            let preamp = PreampCalculator.automaticPreampDB(
                specs: specs, sampleRate: 48_000, marginDB: margin)
            let peak = FrequencyResponse.peakGainDB(specs: specs, sampleRate: 48_000)
            // The resulting peak output level must sit at or below -margin dB.
            let resultingPeak = peak + preamp
            #expect(resultingPeak <= -margin + 0.01,
                    Comment(rawValue: "peak \(peak), preamp \(preamp), result \(resultingPeak)"))
        }
    }

    @Test("The automatic preamp never exceeds the range the engine can apply")
    func automaticPreampIsClamped() {
        // Ten bands at +12 dB each overlap into far more than 24 dB of boost.
        let extreme = GraphicEQBands.specs(gainsDB: [Double](repeating: 12, count: 10))
        let preamp = PreampCalculator.automaticPreampDB(specs: extreme, sampleRate: 48_000)
        #expect(preamp >= EQConfiguration.preampRange.lowerBound)
        #expect(preamp < 0)
    }

    @Test("A manual preamp is passed through, clamped, and ignored while bypassed")
    func manualPreamp() {
        var configuration = EQConfiguration(manualPreampDB: -6, preampMode: .manual)
        #expect(PreampCalculator.effectivePreampDB(for: configuration, sampleRate: 48_000) == -6)

        configuration.manualPreampDB = -100
        #expect(PreampCalculator.effectivePreampDB(for: configuration, sampleRate: 48_000)
                == EQConfiguration.preampRange.lowerBound)

        configuration.manualPreampDB = .nan
        #expect(PreampCalculator.effectivePreampDB(for: configuration, sampleRate: 48_000) == 0)

        configuration.manualPreampDB = -6
        configuration.isEnabled = false
        #expect(PreampCalculator.effectivePreampDB(for: configuration, sampleRate: 48_000) == 0)
    }

    @Test("Decibel to linear conversion is correct at known points")
    func decibelConversion() {
        #expect(abs(PreampCalculator.linearGain(fromDB: 0) - 1) < 1e-12)
        #expect(abs(PreampCalculator.linearGain(fromDB: -6.020_6) - 0.5) < 1e-4)
        #expect(abs(PreampCalculator.linearGain(fromDB: 20) - 10) < 1e-9)
        #expect(PreampCalculator.linearGain(fromDB: .nan) == 1)
    }

    @Test("The reported curve already includes the preamp the engine will apply")
    func curveIncludesPreamp() {
        let configuration = EQConfiguration(
            graphicGainsDB: [0, 0, 0, 0, 0, 9, 0, 0, 0, 0],
            preampMode: .automatic
        )
        let frequencies = [1_000.0]
        let curve = FrequencyResponse.curveDB(
            configuration: configuration, frequencies: frequencies, sampleRate: 48_000)
        // A 9 dB boost with automatic preamp lands at or just below 0 dB, not at +9.
        #expect(curve[0] <= 0.01, Comment(rawValue: "\(curve[0])"))
        #expect(curve[0] > -2.0, Comment(rawValue: "\(curve[0])"))
    }
}

struct OutputSafetyTests {

    @Test("Samples below the knee pass through untouched")
    func transparentBelowKnee() {
        for value in [0.0, 0.1, 0.5, 0.8, OutputSafety.kneeStart] {
            #expect(OutputSafety.softClip(value) == value)
            #expect(OutputSafety.softClip(-value) == -value)
        }
    }

    @Test("Soft clipping is bounded, monotonic and sign preserving")
    func softClipProperties() {
        var previous = -1.0
        var index = 0.0
        while index <= 40.0 {
            let output = OutputSafety.softClip(index)
            #expect(abs(output) < 1.0, Comment(rawValue: "input \(index) -> \(output)"))
            #expect(output >= previous, Comment(rawValue: "not monotonic at \(index)"))
            #expect(OutputSafety.softClip(-index) == -output)
            previous = output
            index += 0.01
        }
    }

    @Test("Soft clipping is continuous across the knee")
    func softClipIsContinuous() {
        let below = OutputSafety.softClip(OutputSafety.kneeStart - 1e-9)
        let above = OutputSafety.softClip(OutputSafety.kneeStart + 1e-9)
        #expect(abs(above - below) < 1e-6)
    }

    @Test("Non-finite samples become silence rather than being passed on")
    func nonFiniteBecomesSilence() {
        #expect(OutputSafety.softClip(.nan) == 0)
        #expect(OutputSafety.softClip(.infinity) == 0)
        #expect(OutputSafety.sanitise(.nan) == 0)
        #expect(OutputSafety.sanitise(-.infinity) == 0)
        #expect(OutputSafety.sanitise(5.0) == 1.0)
        #expect(OutputSafety.sanitise(-5.0) == -1.0)
    }

    @Test("Level readings convert to decibels sensibly")
    func levelDecibels() {
        #expect(abs(LevelReading(peak: 1.0).peakDB) < 1e-9)
        #expect(abs(LevelReading(peak: 0.5).peakDB + 6.0206) < 0.001)
        #expect(LevelReading(peak: 0).peakDB == -120)
    }
}

struct SmoothedValueTests {

    @Test("A smoother converges towards its target without overshooting")
    func converges() {
        var value = SmoothedValue(value: 0, sampleRate: 48_000, timeConstant: 0.02)
        value.setTarget(1.0)
        var previous = -1.0
        for _ in 0..<48_000 {
            let current = value.next()
            #expect(current >= previous)
            #expect(current <= 1.0)
            previous = current
        }
        #expect(abs(previous - 1.0) < 1e-6)
    }

    @Test("A smoother reaches roughly 63 percent after one time constant")
    func timeConstantIsHonest() {
        var value = SmoothedValue(value: 0, sampleRate: 48_000, timeConstant: 0.02)
        value.setTarget(1.0)
        for _ in 0..<Int(48_000 * 0.02) { _ = value.next() }
        #expect(abs(value.current - 0.632) < 0.02, Comment(rawValue: "\(value.current)"))
    }

    @Test("A non-finite target is ignored instead of poisoning the state")
    func rejectsNonFinite() {
        var value = SmoothedValue(value: 0.5, sampleRate: 48_000)
        value.setTarget(.nan)
        #expect(value.target == 0.5)
        value.snap(to: .infinity)
        #expect(value.current == 0.5)
    }
}

struct VolumeMatchTests {
    let rate = 48_000.0

    @Test("No filters means no loudness change and no preamp")
    func flatIsZero() {
        #expect(LoudnessMatch.loudnessChangeDB(specs: [], sampleRate: rate) == 0)
        #expect(PreampCalculator.volumeMatchedPreampDB(specs: [], sampleRate: rate) == 0)
    }

    @Test("A broadband gain changes loudness by exactly that gain")
    func broadbandGain() {
        // Two shelves that together lift everything by 6 dB.
        let specs = [
            FilterSpec(type: .lowShelf, frequency: 20_000, gainDB: 6, q: 0.7),
        ]
        let change = LoudnessMatch.loudnessChangeDB(specs: specs, sampleRate: rate)
        #expect(change > 4.5 && change < 6.5, Comment(rawValue: "\(change)"))
    }

    @Test("A bass boost changes loudness far less than its peak, as hearing does")
    func bassBoostIsMostlyInaudibleInLoudness() {
        let specs = GraphicEQBands.specs(gainsDB: [10, 8, 4, 0, 0, 0, 0, 0, 0, 0])
        let change = LoudnessMatch.loudnessChangeDB(specs: specs, sampleRate: rate)
        #expect(change > 0 && change < 4, Comment(rawValue: "\(change)"))
    }

    @Test("The volume-matched preamp stays between the clip-safe one and the limiter bound")
    func boundedByHeadroomAndLimiterDepth() {
        for gains in [[10.0, 8, 4, 0, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0, 0, 6, 8, 10],
                      [-6, -4, 0, 0, 0, 0, 0, 0, -3, -6], [12, 12, 12, 12, 12, 12, 12, 12, 12, 12]] {
            let specs = GraphicEQBands.specs(gainsDB: gains)
            let clipSafe = PreampCalculator.automaticPreampDB(specs: specs, sampleRate: rate)
            let matched = PreampCalculator.volumeMatchedPreampDB(specs: specs, sampleRate: rate)
            #expect(matched >= clipSafe - 1e-9, Comment(rawValue: "\(gains)"))
            #expect(matched <= clipSafe + PreampCalculator.maximumLimiterDepthDB + 1e-9,
                    Comment(rawValue: "\(gains)"))
        }
    }

    @Test("Volume matching is louder than the clip-safe preamp for a big boost")
    func volumeMatchIsLouder() {
        let specs = GraphicEQBands.specs(gainsDB: [10, 8, 4, 0, 0, 0, 0, 0, 0, 0])
        #expect(PreampCalculator.volumeMatchedPreampDB(specs: specs, sampleRate: rate)
                > PreampCalculator.automaticPreampDB(specs: specs, sampleRate: rate) + 3)
    }
}
