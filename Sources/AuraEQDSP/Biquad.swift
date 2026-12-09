import Foundation

/// A single second-order section in transposed direct form II.
///
/// TDF-II is the usual choice for floating point: it needs only two state words per
/// channel and keeps the summing node well scaled, which matters when ten of these
/// are chained. This is the reference implementation — `process` is allocation-free
/// and branch-free so it is safe to call from a render callback, and the tests
/// measure its actual impulse and steady-state response rather than trusting the
/// coefficient maths alone.
public struct Biquad: Sendable {
    public var coefficients: BiquadCoefficients
    private var state1: Double = 0
    private var state2: Double = 0

    public init(coefficients: BiquadCoefficients = .identity) {
        self.coefficients = coefficients
    }

    /// Clear the delay line. Call when starting a stream or after a device change,
    /// never mid-stream — zeroing state in the middle of audio is an audible click.
    public mutating func reset() {
        state1 = 0
        state2 = 0
    }

    /// One sample through the section.
    @inline(__always)
    public mutating func process(_ input: Double) -> Double {
        let output = coefficients.b0 * input + state1
        state1 = coefficients.b1 * input - coefficients.a1 * output + state2
        state2 = coefficients.b2 * input - coefficients.a2 * output
        return output
    }

    /// Process a buffer in place.
    @inline(__always)
    public mutating func process(_ samples: inout [Double]) {
        for index in samples.indices {
            samples[index] = process(samples[index])
        }
    }

    /// True when the internal state has decayed to effectively nothing, which is how
    /// the tests check that a filter is genuinely stable rather than slowly ringing.
    public var isSettled: Bool {
        abs(state1) < 1e-12 && abs(state2) < 1e-12
    }

    /// Exposed for tests that need to confirm state does not become NaN or infinite.
    public var stateIsFinite: Bool {
        state1.isFinite && state2.isFinite
    }
}

/// An ordered chain of biquad sections, which is how both the graphic and the
/// parametric EQ are realised.
public struct BiquadCascade: Sendable {
    public private(set) var sections: [Biquad]

    public init(coefficients: [BiquadCoefficients]) {
        self.sections = coefficients.map(Biquad.init(coefficients:))
    }

    public init(specs: [FilterSpec], sampleRate: Double) {
        self.init(coefficients: specs.map {
            BiquadDesigner.coefficients(for: $0, sampleRate: sampleRate)
        })
    }

    public var count: Int { sections.count }

    public mutating func reset() {
        for index in sections.indices { sections[index].reset() }
    }

    @inline(__always)
    public mutating func process(_ input: Double) -> Double {
        var value = input
        for index in sections.indices {
            value = sections[index].process(value)
        }
        return value
    }

    public mutating func process(_ samples: inout [Double]) {
        for index in samples.indices {
            samples[index] = process(samples[index])
        }
    }

    /// Summed magnitude response of the whole chain, in decibels.
    ///
    /// Cascaded filters multiply in magnitude, so they add in decibels.
    public func magnitudeDB(atFrequency frequency: Double, sampleRate: Double) -> Double {
        sections.reduce(0.0) {
            $0 + $1.coefficients.magnitudeDB(atFrequency: frequency, sampleRate: sampleRate)
        }
    }

    public var allSectionsStable: Bool {
        sections.allSatisfy { $0.coefficients.isStable }
    }
}
