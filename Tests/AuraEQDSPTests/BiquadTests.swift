import Testing
import Foundation
@testable import AuraEQDSP

/// Tests that the designed coefficients have the properties the formulas promise.
struct BiquadDesignerTests {

    @Test("A disabled or zero-gain band designs to a pass-through")
    func transparentCases() {
        let disabled = FilterSpec(type: .peaking, frequency: 1_000, gainDB: 6, q: 1, isEnabled: false)
        #expect(BiquadDesigner.coefficients(for: disabled, sampleRate: 48_000) == .identity)

        let zeroGain = FilterSpec(type: .peaking, frequency: 1_000, gainDB: 0, q: 1)
        #expect(BiquadDesigner.coefficients(for: zeroGain, sampleRate: 48_000) == .identity)

        let zeroGainShelf = FilterSpec(type: .lowShelf, frequency: 100, gainDB: 0, q: 0.7)
        #expect(BiquadDesigner.coefficients(for: zeroGainShelf, sampleRate: 48_000) == .identity)
    }

    @Test("A peaking filter puts exactly its gain at its centre frequency")
    func peakingGainAtCentre() {
        for gain in [-12.0, -6.0, -1.0, 1.0, 3.0, 6.0, 12.0] {
            for frequency in [40.0, 250.0, 1_000.0, 4_000.0, 12_000.0] {
                for q in [0.5, 1.0, 2.0, 6.0] {
                    let spec = FilterSpec(type: .peaking, frequency: frequency, gainDB: gain, q: q)
                    let coefficients = BiquadDesigner.coefficients(for: spec, sampleRate: 48_000)
                    let measured = coefficients.magnitudeDB(atFrequency: frequency, sampleRate: 48_000)
                    #expect(abs(measured - gain) < 0.001,
                            Comment(rawValue: "\(frequency) Hz Q\(q) wanted \(gain) got \(measured)"))
                }
            }
        }
    }

    @Test("A peaking filter is flat far from its centre")
    func peakingIsLocal() {
        let spec = FilterSpec(type: .peaking, frequency: 1_000, gainDB: 12, q: 4)
        let coefficients = BiquadDesigner.coefficients(for: spec, sampleRate: 48_000)
        #expect(abs(coefficients.magnitudeDB(atFrequency: 30, sampleRate: 48_000)) < 0.2)
        #expect(abs(coefficients.magnitudeDB(atFrequency: 18_000, sampleRate: 48_000)) < 0.2)
    }

    @Test("Shelves reach their full gain on the shelf side and unity on the other")
    func shelfAsymptotes() {
        let sampleRate = 48_000.0

        let lowShelf = FilterSpec(type: .lowShelf, frequency: 200, gainDB: 6, q: 0.7)
        let lowCoefficients = BiquadDesigner.coefficients(for: lowShelf, sampleRate: sampleRate)
        // Well below the corner the shelf is at full gain; well above, unity.
        #expect(abs(lowCoefficients.magnitudeDB(atFrequency: 20, sampleRate: sampleRate) - 6) < 0.3)
        #expect(abs(lowCoefficients.magnitudeDB(atFrequency: 8_000, sampleRate: sampleRate)) < 0.1)
        // A Q of 0.7 shelf passes through half its gain at the corner.
        let atCorner = lowCoefficients.magnitudeDB(atFrequency: 200, sampleRate: sampleRate)
        #expect(abs(atCorner - 3) < 0.4, Comment(rawValue: "corner gain \(atCorner)"))

        let highShelf = FilterSpec(type: .highShelf, frequency: 4_000, gainDB: -8, q: 0.7)
        let highCoefficients = BiquadDesigner.coefficients(for: highShelf, sampleRate: sampleRate)
        #expect(abs(highCoefficients.magnitudeDB(atFrequency: 20_000, sampleRate: sampleRate) + 8) < 0.5)
        #expect(abs(highCoefficients.magnitudeDB(atFrequency: 100, sampleRate: sampleRate)) < 0.1)
    }

    @Test("Low and high pass sit 3 dB down at the corner for Q = 0.707")
    func passFilterCorner() {
        let sampleRate = 48_000.0
        let lowPass = FilterSpec(type: .lowPass, frequency: 1_000, q: 0.707_106_78)
        let lowCoefficients = BiquadDesigner.coefficients(for: lowPass, sampleRate: sampleRate)
        let lowAtCorner = lowCoefficients.magnitudeDB(atFrequency: 1_000, sampleRate: sampleRate)
        #expect(abs(lowAtCorner + 3.01) < 0.05, Comment(rawValue: "\(lowAtCorner)"))

        let highPass = FilterSpec(type: .highPass, frequency: 1_000, q: 0.707_106_78)
        let highCoefficients = BiquadDesigner.coefficients(for: highPass, sampleRate: sampleRate)
        let highAtCorner = highCoefficients.magnitudeDB(atFrequency: 1_000, sampleRate: sampleRate)
        #expect(abs(highAtCorner + 3.01) < 0.05, Comment(rawValue: "\(highAtCorner)"))
    }

    @Test("A notch is deep at its centre and transparent either side")
    func notchDepth() {
        let spec = FilterSpec(type: .notch, frequency: 1_000, q: 8)
        let coefficients = BiquadDesigner.coefficients(for: spec, sampleRate: 48_000)
        #expect(coefficients.magnitudeDB(atFrequency: 1_000, sampleRate: 48_000) < -60)
        #expect(abs(coefficients.magnitudeDB(atFrequency: 200, sampleRate: 48_000)) < 0.5)
    }

    @Test("Every shape stays stable across supported sample rates and parameter extremes")
    func stabilitySweep() {
        let rates = [44_100.0, 48_000.0, 88_200.0, 96_000.0, 176_400.0, 192_000.0]
        for rate in rates {
            for type in FilterType.allCases {
                for frequency in [20.0, 31.0, 100.0, 1_000.0, 16_000.0, 20_000.0, 40_000.0] {
                    for gain in [-24.0, -12.0, 0.5, 12.0, 24.0] {
                        for q in [0.1, 0.707, 5.0, 24.0] {
                            let spec = FilterSpec(type: type, frequency: frequency, gainDB: gain, q: q)
                            let coefficients = BiquadDesigner.coefficients(for: spec, sampleRate: rate)
                            #expect(coefficients.isStable,
                                    Comment(rawValue: "\(type) f=\(frequency) g=\(gain) q=\(q) fs=\(rate)"))
                        }
                    }
                }
            }
        }
    }

    @Test("Non-finite and out-of-range parameters cannot produce bad coefficients")
    func hostileParameters() {
        let cases = [
            FilterSpec(type: .peaking, frequency: .nan, gainDB: 6, q: 1),
            FilterSpec(type: .peaking, frequency: 1_000, gainDB: .infinity, q: 1),
            FilterSpec(type: .peaking, frequency: 1_000, gainDB: 6, q: 0),
            FilterSpec(type: .peaking, frequency: 1_000, gainDB: 6, q: -4),
            FilterSpec(type: .peaking, frequency: -500, gainDB: 6, q: 1),
            FilterSpec(type: .lowShelf, frequency: 1e9, gainDB: 200, q: .nan),
            FilterSpec(type: .highShelf, frequency: 0, gainDB: -200, q: 1e9),
        ]
        for spec in cases {
            for rate in [44_100.0, 48_000.0, 192_000.0] {
                let coefficients = BiquadDesigner.coefficients(for: spec, sampleRate: rate)
                #expect(coefficients.isStable, Comment(rawValue: "\(spec)"))
            }
        }
        // A nonsense sample rate must not crash or produce a filter.
        #expect(BiquadDesigner.coefficients(
            for: FilterSpec(type: .peaking, frequency: 1_000, gainDB: 6, q: 1),
            sampleRate: 0) == .identity)
        #expect(BiquadDesigner.coefficients(
            for: FilterSpec(type: .peaking, frequency: 1_000, gainDB: 6, q: 1),
            sampleRate: .nan) == .identity)
    }

    @Test("A corner above Nyquist is clamped rather than aliased into nonsense")
    func nyquistClamping() {
        // 20 kHz at 44.1 kHz is above 0.49 * Fs, so it must be pulled down.
        let spec = FilterSpec(type: .peaking, frequency: 20_000, gainDB: 6, q: 1)
        let clamped = spec.clamped(sampleRate: 44_100)
        #expect(clamped.frequency < 44_100 * 0.5)
        #expect(clamped.frequency > 20_000 * 0.9)
        let coefficients = BiquadDesigner.coefficients(for: spec, sampleRate: 44_100)
        #expect(coefficients.isStable)
    }
}

/// Tests that the processor actually produces the response the coefficients describe.
///
/// Analytic magnitude and a working filter are two different claims. These tests
/// push real signals through and measure what comes out, which is the only way to
/// catch a state-update or form error that leaves the coefficient maths intact.
struct BiquadProcessorTests {

    /// Drive a filter with a sine and measure its steady-state gain in decibels.
    static func measuredGainDB(
        specs: [FilterSpec],
        frequency: Double,
        sampleRate: Double
    ) -> Double {
        var cascade = BiquadCascade(specs: specs, sampleRate: sampleRate)
        // At least 20 cycles of settling, and never fewer than 8192 samples, so even
        // a high-Q filter at 31 Hz has finished ringing.
        let settleSamples = max(8_192, Int(sampleRate / frequency * 20))
        let measureSamples = max(4_096, Int(sampleRate / frequency * 40))
        let step = 2.0 * Double.pi * frequency / sampleRate

        for index in 0..<settleSamples {
            _ = cascade.process(sin(step * Double(index)))
        }
        var inputEnergy = 0.0
        var outputEnergy = 0.0
        for index in 0..<measureSamples {
            let phase = step * Double(settleSamples + index)
            let input = sin(phase)
            let output = cascade.process(input)
            inputEnergy += input * input
            outputEnergy += output * output
        }
        guard inputEnergy > 0, outputEnergy > 0 else { return -200 }
        return 10.0 * log10(outputEnergy / inputEnergy)
    }

    @Test("Measured sine-wave gain matches the analytic magnitude response")
    func measuredMatchesAnalytic() {
        let sampleRate = 48_000.0
        let specs: [[FilterSpec]] = [
            [FilterSpec(type: .peaking, frequency: 1_000, gainDB: 6, q: 1)],
            [FilterSpec(type: .peaking, frequency: 100, gainDB: -9, q: 2)],
            [FilterSpec(type: .lowShelf, frequency: 120, gainDB: 5, q: 0.7)],
            [FilterSpec(type: .highShelf, frequency: 8_000, gainDB: -6, q: 0.7)],
            AutoEQReferenceTests.xm5Filters,
        ]
        let probes = [50.0, 125.0, 400.0, 1_000.0, 2_500.0, 6_000.0, 12_000.0]

        for specSet in specs {
            for probe in probes {
                let analytic = FrequencyResponse.magnitudeDB(
                    specs: specSet, atFrequency: probe, sampleRate: sampleRate)
                let measured = BiquadProcessorTests.measuredGainDB(
                    specs: specSet, frequency: probe, sampleRate: sampleRate)
                #expect(abs(measured - analytic) < 0.05,
                        Comment(rawValue: "\(probe) Hz: analytic \(analytic), measured \(measured)"))
            }
        }
    }

    @Test("A boosting filter's impulse response decays to nothing")
    func impulseResponseDecays() {
        for spec in AutoEQReferenceTests.xm5Filters {
            var biquad = Biquad(coefficients: BiquadDesigner.coefficients(for: spec, sampleRate: 48_000))
            var peakAfterSettling = 0.0
            for index in 0..<200_000 {
                let output = biquad.process(index == 0 ? 1.0 : 0.0)
                #expect(output.isFinite)
                // After two seconds nothing should be left ringing.
                if index > 96_000 { peakAfterSettling = max(peakAfterSettling, abs(output)) }
            }
            #expect(peakAfterSettling < 1e-9,
                    Comment(rawValue: "\(spec.type) at \(spec.frequency) Hz still ringing: \(peakAfterSettling)"))
            #expect(biquad.stateIsFinite)
        }
    }

    @Test("Full-scale and pathological input never makes the state non-finite")
    func survivesHostileInput() {
        var cascade = BiquadCascade(specs: AutoEQReferenceTests.xm5Filters, sampleRate: 48_000)
        var generator = SystemRandomNumberGenerator()
        for index in 0..<100_000 {
            let input: Double
            switch index % 5 {
            case 0: input = 1.0
            case 1: input = -1.0
            case 2: input = Double.random(in: -1...1, using: &generator)
            case 3: input = 0.0
            default: input = index % 2 == 0 ? 1.0 : -1.0   // full-scale square wave
            }
            let output = cascade.process(input)
            #expect(output.isFinite)
        }
    }

    @Test("Reset clears the delay line")
    func resetClearsState() {
        var biquad = Biquad(coefficients: BiquadDesigner.coefficients(
            for: FilterSpec(type: .peaking, frequency: 100, gainDB: 12, q: 8),
            sampleRate: 48_000))
        for _ in 0..<100 { _ = biquad.process(1.0) }
        #expect(!biquad.isSettled)
        biquad.reset()
        #expect(biquad.isSettled)
        #expect(biquad.process(0.0) == 0.0)
    }

    @Test("Cascaded filters add in decibels")
    func cascadeAdditivity() {
        let sampleRate = 48_000.0
        let first = FilterSpec(type: .peaking, frequency: 500, gainDB: 4, q: 1)
        let second = FilterSpec(type: .peaking, frequency: 3_000, gainDB: -3, q: 2)
        for probe in [100.0, 500.0, 1_500.0, 3_000.0, 10_000.0] {
            let combined = FrequencyResponse.magnitudeDB(
                specs: [first, second], atFrequency: probe, sampleRate: sampleRate)
            let sum = FrequencyResponse.magnitudeDB(specs: [first], atFrequency: probe, sampleRate: sampleRate)
                + FrequencyResponse.magnitudeDB(specs: [second], atFrequency: probe, sampleRate: sampleRate)
            #expect(abs(combined - sum) < 1e-9)
        }
    }
}
