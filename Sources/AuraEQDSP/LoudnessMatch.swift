import Foundation

/// How much louder or quieter a filter set makes typical programme material.
///
/// Used by the volume-matched preamp, so a preset is judged on its tone rather
/// than on being quieter: with the peak-cancelling preamp alone, Deep Bass was
/// measured 9.7 dB quieter than Flat on real music (2026-12-17), which makes any
/// preset sound worse than it is.
///
/// The estimate is the power gain of the response averaged over a pink-noise
/// spectrum (equal energy per octave, so uniform weight on a logarithmic
/// frequency grid) and weighted by the ITU-R BS.1770 K-weighting curve, which is
/// what loudness meters use to approximate how loud a sound is perceived. It is
/// an estimate of perceived loudness for broadband material, not a measurement of
/// any particular track.
public enum LoudnessMatch {

    /// Change in K-weighted loudness the filters cause, in decibels. Positive means
    /// louder. Zero for an empty filter set.
    public static func loudnessChangeDB(specs: [FilterSpec], sampleRate: Double) -> Double {
        guard !specs.isEmpty, sampleRate > 0 else { return 0 }
        let upper = min(20_000.0, sampleRate * 0.49)
        let frequencies = FrequencyResponse.logSpacedFrequencies(from: 20, to: upper, count: 256)
        let curve = FrequencyResponse.curveDB(
            specs: specs, frequencies: frequencies, sampleRate: sampleRate)
        var weighted = 0.0
        var total = 0.0
        for (frequency, gainDB) in zip(frequencies, curve) {
            let weight = kWeightingPower(atFrequency: frequency)
            weighted += weight * pow(10.0, gainDB / 10.0)
            total += weight
        }
        guard total > 0, weighted > 0 else { return 0 }
        return 10.0 * log10(weighted / total)
    }

    /// |H(f)|² of the BS.1770 K-weighting pre-filter (high shelf, then high-pass).
    ///
    /// The standard publishes these coefficients for 48 kHz. Evaluating that
    /// digital filter at an analysis frequency gives the curve itself, which is
    /// all a weighting needs; it is never run on audio here.
    static func kWeightingPower(atFrequency frequency: Double) -> Double {
        let shelf = BiquadCoefficients(
            b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285,
            a1: -1.69065929318241, a2: 0.73248077421585)
        let highPass = BiquadCoefficients(
            b0: 1, b1: -2, b2: 1,
            a1: -1.99004745483398, a2: 0.99007225036621)
        let decibels = shelf.magnitudeDB(atFrequency: frequency, sampleRate: 48_000)
            + highPass.magnitudeDB(atFrequency: frequency, sampleRate: 48_000)
        return pow(10.0, decibels / 10.0)
    }
}
