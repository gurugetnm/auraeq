import Foundation

/// Magnitude-response maths shared by the on-screen graph, the automatic preamp and
/// the tests.
///
/// There is deliberately one implementation: the curve the user sees is computed by
/// the same code that decides how much headroom the preamp needs, so the graph can
/// never disagree with what the engine actually does.
public enum FrequencyResponse {

    /// Logarithmically spaced analysis frequencies, as used for the graph and for
    /// peak searches.
    public static func logSpacedFrequencies(
        from lower: Double = 20,
        to upper: Double = 20_000,
        count: Int = 512
    ) -> [Double] {
        guard count > 1, lower > 0, upper > lower else { return [lower] }
        let logLower = log10(lower)
        let logUpper = log10(upper)
        let step = (logUpper - logLower) / Double(count - 1)
        return (0..<count).map { pow(10.0, logLower + Double($0) * step) }
    }

    /// Combined magnitude of a filter set at one frequency, in decibels.
    public static func magnitudeDB(
        specs: [FilterSpec],
        atFrequency frequency: Double,
        sampleRate: Double
    ) -> Double {
        specs.reduce(0.0) { total, spec in
            total + BiquadDesigner
                .coefficients(for: spec, sampleRate: sampleRate)
                .magnitudeDB(atFrequency: frequency, sampleRate: sampleRate)
        }
    }

    /// Combined magnitude across a set of frequencies.
    ///
    /// Coefficients are designed once per filter rather than once per frequency,
    /// which is what makes this cheap enough to run on every UI update.
    public static func curveDB(
        specs: [FilterSpec],
        frequencies: [Double],
        sampleRate: Double
    ) -> [Double] {
        let coefficients = specs.map {
            BiquadDesigner.coefficients(for: $0, sampleRate: sampleRate)
        }
        return frequencies.map { frequency in
            coefficients.reduce(0.0) {
                $0 + $1.magnitudeDB(atFrequency: frequency, sampleRate: sampleRate)
            }
        }
    }

    /// The response of a whole configuration, preamp included.
    public static func curveDB(
        configuration: EQConfiguration,
        frequencies: [Double],
        sampleRate: Double
    ) -> [Double] {
        let filterCurve = curveDB(
            specs: configuration.allFilterSpecs(),
            frequencies: frequencies,
            sampleRate: sampleRate
        )
        let preamp = PreampCalculator.effectivePreampDB(for: configuration, sampleRate: sampleRate)
        return filterCurve.map { $0 + preamp }
    }

    /// Largest positive gain anywhere in the audible band, in decibels.
    ///
    /// Zero when nothing boosts. This is the number the automatic preamp cancels.
    public static func peakGainDB(
        specs: [FilterSpec],
        sampleRate: Double,
        resolution: Int = 1_024
    ) -> Double {
        guard !specs.isEmpty else { return 0 }
        // Search up to just below Nyquist so a 16 kHz band is still seen at 44.1 kHz.
        let upper = min(20_000.0, sampleRate * 0.49)
        guard upper > 20 else { return 0 }
        let frequencies = logSpacedFrequencies(from: 20, to: upper, count: resolution)
        let curve = curveDB(specs: specs, frequencies: frequencies, sampleRate: sampleRate)
        return max(0, curve.max() ?? 0)
    }
}

/// Works out how much the signal must be attenuated before the filters so that the
/// filters' own boosts cannot drive it past full scale.
public enum PreampCalculator {

    /// The attenuation needed to cancel the largest boost in the response.
    ///
    /// This is the standard conservative rule an AutoEQ profile's own "Preamp" line
    /// follows: look at the peak of the correction curve and back the level off by
    /// that much, plus a small margin. It costs headroom rather than risking
    /// clipping, which is the right trade for a correction EQ.
    public static func automaticPreampDB(
        specs: [FilterSpec],
        sampleRate: Double,
        marginDB: Double = 0.5
    ) -> Double {
        let peak = FrequencyResponse.peakGainDB(specs: specs, sampleRate: sampleRate)
        guard peak > 0 else { return 0 }
        let value = -(peak + max(0, marginDB))
        return max(EQConfiguration.preampRange.lowerBound, value)
    }

    /// The preamp the engine will actually apply for a configuration.
    public static func effectivePreampDB(
        for configuration: EQConfiguration,
        sampleRate: Double
    ) -> Double {
        guard configuration.isEnabled else { return 0 }
        switch configuration.preampMode {
        case .manual:
            let value = configuration.manualPreampDB.isFinite ? configuration.manualPreampDB : 0
            return min(max(value, EQConfiguration.preampRange.lowerBound),
                       EQConfiguration.preampRange.upperBound)
        case .automatic:
            return automaticPreampDB(
                specs: configuration.allFilterSpecs(),
                sampleRate: sampleRate,
                marginDB: configuration.automaticPreampMarginDB
            )
        case .volumeMatched:
            return volumeMatchedPreampDB(
                specs: configuration.allFilterSpecs(),
                sampleRate: sampleRate,
                marginDB: configuration.automaticPreampMarginDB
            )
        }
    }

    /// The most the volume-matched preamp may sit above the clip-safe one.
    ///
    /// This bounds how hard the output limiter can be asked to work: a full-scale
    /// signal at the frequency of the biggest boost would be pulled down by at most
    /// this much. Chosen from measurement, see docs/AUDIO_VERIFICATION.md.
    public static let maximumLimiterDepthDB = 6.0

    /// Gain that keeps the equalised sound about as loud as Flat, bounded so the
    /// limiter never has to remove more than `maximumLimiterDepthDB`.
    ///
    /// Never below the clip-safe preamp, because going quieter than that would
    /// lose loudness for no protection. Zero for a flat response, so Flat stays
    /// bit-exact.
    public static func volumeMatchedPreampDB(
        specs: [FilterSpec],
        sampleRate: Double,
        marginDB: Double = 0.5
    ) -> Double {
        guard !specs.isEmpty else { return 0 }
        let clipSafe = automaticPreampDB(specs: specs, sampleRate: sampleRate, marginDB: marginDB)
        let matched = -LoudnessMatch.loudnessChangeDB(specs: specs, sampleRate: sampleRate)
        let bounded = min(max(matched, clipSafe), clipSafe + maximumLimiterDepthDB)
        return min(max(bounded, EQConfiguration.preampRange.lowerBound),
                   EQConfiguration.preampRange.upperBound)
    }

    /// Linear amplitude multiplier for a decibel value.
    @inline(__always)
    public static func linearGain(fromDB decibels: Double) -> Double {
        guard decibels.isFinite else { return 1 }
        return pow(10.0, decibels / 20.0)
    }
}
