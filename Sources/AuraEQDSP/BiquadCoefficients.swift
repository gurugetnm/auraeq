import Foundation

/// Normalised second-order IIR coefficients, with `a0` already divided out.
///
/// Stored as `Double` because the coefficients for a low-frequency filter at a high
/// sample rate (say 31 Hz at 96 kHz) need more mantissa than `Float` has before the
/// pole placement starts drifting audibly. The realtime path converts to whatever
/// precision the kernel wants; the maths happens here, once, off the audio thread.
public struct BiquadCoefficients: Equatable, Sendable {
    public var b0: Double
    public var b1: Double
    public var b2: Double
    public var a1: Double
    public var a2: Double

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    /// Unity gain, no filtering.
    public static let identity = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    /// Every coefficient is finite and the poles sit inside the unit circle.
    ///
    /// For a normalised biquad, stability is exactly the Jury/Schur condition:
    /// `|a2| < 1` and `|a1| < 1 + a2`.
    public var isStable: Bool {
        guard b0.isFinite, b1.isFinite, b2.isFinite, a1.isFinite, a2.isFinite else {
            return false
        }
        return abs(a2) < 1.0 && abs(a1) < 1.0 + a2
    }

    /// Complex magnitude of the transfer function on the unit circle, in decibels.
    ///
    /// `H(e^jw) = (b0 + b1 e^-jw + b2 e^-2jw) / (1 + a1 e^-jw + a2 e^-2jw)`
    ///
    /// Evaluating the actual discrete-time transfer function (rather than the
    /// analogue prototype) is what makes the on-screen curve match what you hear,
    /// including the bilinear-transform warping near Nyquist.
    public func magnitudeDB(atFrequency frequency: Double, sampleRate: Double) -> Double {
        let omega = 2.0 * Double.pi * frequency / sampleRate
        let cos1 = cos(omega), sin1 = sin(omega)
        let cos2 = cos(2 * omega), sin2 = sin(2 * omega)

        let numeratorReal = b0 + b1 * cos1 + b2 * cos2
        let numeratorImag = -(b1 * sin1 + b2 * sin2)
        let denominatorReal = 1.0 + a1 * cos1 + a2 * cos2
        let denominatorImag = -(a1 * sin1 + a2 * sin2)

        let numeratorMagnitudeSquared = numeratorReal * numeratorReal + numeratorImag * numeratorImag
        let denominatorMagnitudeSquared = denominatorReal * denominatorReal + denominatorImag * denominatorImag

        guard denominatorMagnitudeSquared > 0, numeratorMagnitudeSquared > 0 else {
            return numeratorMagnitudeSquared <= 0 ? -200.0 : 200.0
        }
        // 10 * log10 of a squared ratio is the same as 20 * log10 of the ratio,
        // and saves two square roots.
        return 10.0 * log10(numeratorMagnitudeSquared / denominatorMagnitudeSquared)
    }
}

/// Designs biquads from `FilterSpec` values using the Audio EQ Cookbook formulas.
///
/// The cookbook is the de-facto standard: matching it is what makes an AutoEQ or
/// REW profile reproduce here with the response its author measured.
public enum BiquadDesigner {

    /// Design a filter for a given sample rate.
    ///
    /// Returns `.identity` rather than an unstable filter whenever the inputs cannot
    /// produce one — a disabled band, a zero-gain peak, a corner above Nyquist. The
    /// audio thread must never be handed coefficients that can blow up, so the only
    /// failure mode offered here is "does nothing".
    public static func coefficients(for spec: FilterSpec, sampleRate: Double) -> BiquadCoefficients {
        guard sampleRate > 0, sampleRate.isFinite else { return .identity }
        guard spec.isEnabled else { return .identity }

        let clamped = spec.clamped(sampleRate: sampleRate)
        if clamped.type.usesGain && abs(clamped.gainDB) < 0.0005 { return .identity }

        let omega = 2.0 * Double.pi * clamped.frequency / sampleRate
        let cosOmega = cos(omega)
        let sinOmega = sin(omega)
        let alpha = sinOmega / (2.0 * clamped.q)

        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0

        switch clamped.type {
        case .peaking:
            // A is an amplitude ratio for half the gain, because a peaking filter
            // applies A on the numerator and 1/A on the denominator.
            let a = pow(10.0, clamped.gainDB / 40.0)
            b0 = 1 + alpha * a
            b1 = -2 * cosOmega
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * cosOmega
            a2 = 1 - alpha / a

        case .lowShelf:
            let a = pow(10.0, clamped.gainDB / 40.0)
            let sqrtA = sqrt(a)
            let twoSqrtAAlpha = 2.0 * sqrtA * alpha
            b0 = a * ((a + 1) - (a - 1) * cosOmega + twoSqrtAAlpha)
            b1 = 2 * a * ((a - 1) - (a + 1) * cosOmega)
            b2 = a * ((a + 1) - (a - 1) * cosOmega - twoSqrtAAlpha)
            a0 = (a + 1) + (a - 1) * cosOmega + twoSqrtAAlpha
            a1 = -2 * ((a - 1) + (a + 1) * cosOmega)
            a2 = (a + 1) + (a - 1) * cosOmega - twoSqrtAAlpha

        case .highShelf:
            let a = pow(10.0, clamped.gainDB / 40.0)
            let sqrtA = sqrt(a)
            let twoSqrtAAlpha = 2.0 * sqrtA * alpha
            b0 = a * ((a + 1) + (a - 1) * cosOmega + twoSqrtAAlpha)
            b1 = -2 * a * ((a - 1) + (a + 1) * cosOmega)
            b2 = a * ((a + 1) + (a - 1) * cosOmega - twoSqrtAAlpha)
            a0 = (a + 1) - (a - 1) * cosOmega + twoSqrtAAlpha
            a1 = 2 * ((a - 1) - (a + 1) * cosOmega)
            a2 = (a + 1) - (a - 1) * cosOmega - twoSqrtAAlpha

        case .lowPass:
            b0 = (1 - cosOmega) / 2
            b1 = 1 - cosOmega
            b2 = (1 - cosOmega) / 2
            a0 = 1 + alpha
            a1 = -2 * cosOmega
            a2 = 1 - alpha

        case .highPass:
            b0 = (1 + cosOmega) / 2
            b1 = -(1 + cosOmega)
            b2 = (1 + cosOmega) / 2
            a0 = 1 + alpha
            a1 = -2 * cosOmega
            a2 = 1 - alpha

        case .bandPass:
            // Constant 0 dB peak gain form.
            b0 = alpha
            b1 = 0
            b2 = -alpha
            a0 = 1 + alpha
            a1 = -2 * cosOmega
            a2 = 1 - alpha

        case .notch:
            b0 = 1
            b1 = -2 * cosOmega
            b2 = 1
            a0 = 1 + alpha
            a1 = -2 * cosOmega
            a2 = 1 - alpha
        }

        guard a0 != 0, a0.isFinite else { return .identity }
        let result = BiquadCoefficients(
            b0: b0 / a0,
            b1: b1 / a0,
            b2: b2 / a0,
            a1: a1 / a0,
            a2: a2 / a0
        )
        return result.isStable ? result : .identity
    }
}
