import Foundation

/// The biquad filter shapes AuraEQ can realise.
///
/// Names and semantics match the Robert Bristow-Johnson "Audio EQ Cookbook"
/// formulas, which are also what REW, AutoEQ and most parametric EQs use. Keeping
/// the same convention is what lets an imported AutoEQ profile sound the same here
/// as it does in the tool that produced it.
public enum FilterType: String, Codable, CaseIterable, Sendable, Hashable {
    case peaking
    case lowShelf
    case highShelf
    case lowPass
    case highPass
    case bandPass
    case notch

    /// Whether the `gainDB` of a spec affects this shape at all.
    public var usesGain: Bool {
        switch self {
        case .peaking, .lowShelf, .highShelf: return true
        case .lowPass, .highPass, .bandPass, .notch: return false
        }
    }

    public var displayName: String {
        switch self {
        case .peaking: return "Peak"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .lowPass: return "Low Pass"
        case .highPass: return "High Pass"
        case .bandPass: return "Band Pass"
        case .notch: return "Notch"
        }
    }

    /// The abbreviation used in AutoEQ / REW parametric text files.
    public var autoEQCode: String {
        switch self {
        case .peaking: return "PK"
        case .lowShelf: return "LSC"
        case .highShelf: return "HSC"
        case .lowPass: return "LPQ"
        case .highPass: return "HPQ"
        case .bandPass: return "BP"
        case .notch: return "NO"
        }
    }

    public static func fromAutoEQCode(_ code: String) -> FilterType? {
        switch code.uppercased() {
        case "PK", "PEQ", "MODAL": return .peaking
        case "LSC", "LS", "LSQ": return .lowShelf
        case "HSC", "HS", "HSQ": return .highShelf
        case "LPQ", "LP": return .lowPass
        case "HPQ", "HP": return .highPass
        case "BP": return .bandPass
        case "NO", "NOTCH": return .notch
        default: return nil
        }
    }
}

/// One filter band, described in the terms a user manipulates: a shape, a centre
/// or corner frequency, a gain and a Q.
///
/// This is a value type on purpose. The audio thread never sees a `FilterSpec`;
/// it only ever sees `BiquadCoefficients` that were computed ahead of time.
public struct FilterSpec: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var type: FilterType
    /// Centre frequency (peaking/notch/band-pass) or corner frequency (shelves,
    /// low/high pass), in hertz.
    public var frequency: Double
    public var gainDB: Double
    public var q: Double
    /// A bypassed filter contributes nothing to the response and is skipped.
    public var isEnabled: Bool

    public static let frequencyRange: ClosedRange<Double> = 20...20_000
    public static let gainRange: ClosedRange<Double> = -24...24
    public static let qRange: ClosedRange<Double> = 0.1...24

    public init(
        id: UUID = UUID(),
        type: FilterType = .peaking,
        frequency: Double = 1_000,
        gainDB: Double = 0,
        q: Double = 0.707,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.type = type
        self.frequency = frequency
        self.gainDB = gainDB
        self.q = q
        self.isEnabled = isEnabled
    }

    /// A copy with every parameter forced into a range the biquad maths can handle.
    ///
    /// Clamping here rather than at the UI boundary means a hand-edited preset file
    /// or a malformed import can never produce NaN coefficients on the audio thread.
    public func clamped(sampleRate: Double) -> FilterSpec {
        var copy = self
        // Keep the corner strictly below Nyquist. Above about 0.49 * Fs the
        // bilinear transform warps enough to make shelves and peaks misbehave.
        let maxFrequency = max(FilterSpec.frequencyRange.lowerBound, sampleRate * 0.49)
        copy.frequency = min(max(frequency.isFinite ? frequency : 1_000,
                                 FilterSpec.frequencyRange.lowerBound),
                             maxFrequency)
        copy.gainDB = min(max(gainDB.isFinite ? gainDB : 0,
                              FilterSpec.gainRange.lowerBound),
                          FilterSpec.gainRange.upperBound)
        copy.q = min(max(q.isFinite && q > 0 ? q : 0.707,
                         FilterSpec.qRange.lowerBound),
                     FilterSpec.qRange.upperBound)
        return copy
    }

    /// True when the filter provably does nothing, so it can be skipped entirely.
    public var isTransparent: Bool {
        guard isEnabled else { return true }
        return type.usesGain && abs(gainDB) < 0.001
    }
}
