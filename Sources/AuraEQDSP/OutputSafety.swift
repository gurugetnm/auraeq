import Foundation

/// Final-stage protection against sending out-of-range samples.
///
/// A correction EQ with a boost can push an already-loud master past full scale even
/// after the preamp, and whatever the Core Audio output device does with a sample
/// above 1.0 is not something to find out by ear. This stage is the last thing in
/// the chain.
public enum OutputSafety {

    /// Threshold where soft limiting begins. Below this the signal is untouched.
    public static let kneeStart: Double = 0.891_250_938  // -1 dBFS

    /// Smooth saturation above the knee, asymptotic to 1.0.
    ///
    /// Deliberately a waveshaper rather than a look-ahead limiter: it adds no
    /// latency, needs no state, and cannot pump. It only ever engages on material
    /// that would otherwise have clipped hard, where some harmonic distortion is
    /// strictly better than a wrapped or truncated sample.
    @inline(__always)
    public static func softClip(_ sample: Double) -> Double {
        guard sample.isFinite else { return 0 }
        let magnitude = abs(sample)
        if magnitude <= kneeStart { return sample }
        let sign: Double = sample < 0 ? -1 : 1
        let over = magnitude - kneeStart
        let range = 1.0 - kneeStart
        // tanh-shaped knee, normalised so magnitude == kneeStart maps to itself and
        // the curve approaches but never reaches 1.0.
        let shaped = kneeStart + range * tanh(over / range)
        return sign * min(shaped, 0.999_969_5)  // one LSB below full scale at 16-bit
    }

    /// Hard safety net for anything that is not a usable sample.
    @inline(__always)
    public static func sanitise(_ sample: Double) -> Double {
        guard sample.isFinite else { return 0 }
        return min(max(sample, -1.0), 1.0)
    }
}

/// Peak and RMS levels for one block, for the meters and the clipping indicator.
public struct LevelReading: Sendable, Equatable {
    public var peak: Double
    public var rms: Double
    /// True when at least one sample in the block reached the soft-clip knee, so the
    /// indicator reflects a measurement rather than an estimate.
    public var didClip: Bool

    public init(peak: Double = 0, rms: Double = 0, didClip: Bool = false) {
        self.peak = peak
        self.rms = rms
        self.didClip = didClip
    }

    public static let silent = LevelReading()

    public var peakDB: Double { LevelReading.decibels(peak) }
    public var rmsDB: Double { LevelReading.decibels(rms) }

    public static func decibels(_ amplitude: Double) -> Double {
        amplitude > 1e-9 ? 20.0 * log10(amplitude) : -120.0
    }
}
