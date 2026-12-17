import Foundation

/// The ten ISO one-third-octave-ish centres used by the graphic equaliser.
///
/// These are the decade-aligned centres every consumer ten-band EQ uses (31 Hz
/// doubling to 16 kHz), not the exact ISO R40 preferred numbers. They are kept as a
/// fixed list so a saved preset's band order can never shift under a user.
public enum GraphicEQBands {
    public static let centreFrequencies: [Double] = [31, 62, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    public static let count = centreFrequencies.count

    /// Gain range offered per band, in decibels.
    public static let gainRange: ClosedRange<Double> = -12...12

    /// Q for the fixed bands.
    ///
    /// 1.41 is what AutoEQ's `--fixed-band-eq` uses for octave-spaced bands, and
    /// matching it means an imported AutoEQ fixed-band profile lands on these ten
    /// sliders with the response its author intended.
    public static let bandQ: Double = 1.41

    public static func specs(gainsDB: [Double]) -> [FilterSpec] {
        zip(centreFrequencies, gainsDB).map { frequency, gain in
            FilterSpec(
                type: .peaking,
                frequency: frequency,
                gainDB: gain,
                q: bandQ,
                isEnabled: abs(gain) >= 0.001
            )
        }
    }

    public static let flatGains = [Double](repeating: 0, count: count)
}

/// How the preamp value is decided.
public enum PreampMode: String, Codable, Sendable, CaseIterable {
    /// Use whatever the user (or the imported profile) set.
    case manual
    /// Derive just enough negative gain to keep the summed response from clipping.
    /// Maximum headroom: the limiter should never have to act, at the cost of
    /// presets with large boosts sounding noticeably quieter than Flat.
    case automatic
    /// Set the gain so the equalised sound is about as loud as Flat, and let the
    /// output limiter catch the peaks that would otherwise exceed full scale. The
    /// limiter is never asked for more than `PreampCalculator.maximumLimiterDepthDB`.
    case volumeMatched
}

/// A complete, self-contained description of what the equaliser should do.
///
/// Everything the audio thread needs is derivable from this one value, which is
/// what makes atomic preset switching possible: build the next configuration's
/// coefficients on a background queue, then swap one pointer.
public struct EQConfiguration: Codable, Equatable, Sendable {
    /// Master switch. When false the engine still runs but passes audio through
    /// untouched, so toggling it cannot drop a buffer.
    public var isEnabled: Bool
    /// Ten graphic bands, in `GraphicEQBands.centreFrequencies` order.
    public var graphicGainsDB: [Double]
    /// Additional free-form parametric filters, applied after the graphic bands.
    public var parametricFilters: [FilterSpec]
    /// Manual preamp in decibels. Ignored when `preampMode` is `.automatic`.
    public var manualPreampDB: Double
    public var preampMode: PreampMode
    /// Extra headroom beyond the computed peak when `preampMode` is `.automatic`.
    public var automaticPreampMarginDB: Double

    public static let preampRange: ClosedRange<Double> = -24...12

    public init(
        isEnabled: Bool = true,
        graphicGainsDB: [Double] = GraphicEQBands.flatGains,
        parametricFilters: [FilterSpec] = [],
        manualPreampDB: Double = 0,
        preampMode: PreampMode = .automatic,
        automaticPreampMarginDB: Double = 0.5
    ) {
        self.isEnabled = isEnabled
        self.graphicGainsDB = EQConfiguration.normalise(graphicGainsDB)
        self.parametricFilters = parametricFilters
        self.manualPreampDB = manualPreampDB
        self.preampMode = preampMode
        self.automaticPreampMarginDB = automaticPreampMarginDB
    }

    /// Pad or truncate a gain array to exactly ten bands so a hand-edited or
    /// older preset file can never desynchronise the band list.
    static func normalise(_ gains: [Double]) -> [Double] {
        var result = gains.map { $0.isFinite ? $0 : 0 }
        if result.count < GraphicEQBands.count {
            result.append(contentsOf: [Double](repeating: 0, count: GraphicEQBands.count - result.count))
        } else if result.count > GraphicEQBands.count {
            result = Array(result.prefix(GraphicEQBands.count))
        }
        return result.map { min(max($0, GraphicEQBands.gainRange.lowerBound), GraphicEQBands.gainRange.upperBound) }
    }

    /// Every filter in the order it is applied: graphic bands first, then parametric.
    public func allFilterSpecs() -> [FilterSpec] {
        GraphicEQBands.specs(gainsDB: graphicGainsDB).filter { !$0.isTransparent }
            + parametricFilters.filter { !$0.isTransparent }
    }

    public var isFlat: Bool {
        allFilterSpecs().isEmpty
    }

    public static let flat = EQConfiguration()
}
