import Foundation

/// A scalar that moves towards its target over a fixed time constant.
///
/// Used for the preamp and the dry/wet (bypass) gain. Stepping either of those
/// instantly produces a click, and a one-pole smoother removes it for the cost of
/// one multiply-add per sample.
public struct SmoothedValue: Sendable {
    public private(set) var current: Double
    public private(set) var target: Double
    private var coefficient: Double

    /// - Parameters:
    ///   - value: starting and target value.
    ///   - timeConstant: seconds to cover roughly 63% of a change. 0.02 is short
    ///     enough to feel immediate on a slider and long enough to be inaudible.
    public init(value: Double = 0, sampleRate: Double = 48_000, timeConstant: Double = 0.02) {
        self.current = value
        self.target = value
        self.coefficient = SmoothedValue.coefficient(sampleRate: sampleRate, timeConstant: timeConstant)
    }

    private static func coefficient(sampleRate: Double, timeConstant: Double) -> Double {
        guard sampleRate > 0, timeConstant > 0 else { return 1 }
        return 1.0 - exp(-1.0 / (timeConstant * sampleRate))
    }

    public mutating func setSampleRate(_ sampleRate: Double, timeConstant: Double = 0.02) {
        coefficient = SmoothedValue.coefficient(sampleRate: sampleRate, timeConstant: timeConstant)
    }

    public mutating func setTarget(_ value: Double) {
        target = value.isFinite ? value : target
    }

    /// Jump straight to a value. Only safe when no audio is flowing.
    public mutating func snap(to value: Double) {
        guard value.isFinite else { return }
        current = value
        target = value
    }

    @inline(__always)
    public mutating func next() -> Double {
        current += (target - current) * coefficient
        return current
    }

    public var hasSettled: Bool {
        abs(target - current) < 1e-9
    }
}
