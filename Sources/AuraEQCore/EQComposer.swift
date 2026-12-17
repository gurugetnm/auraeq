import Foundation
import AuraEQDSP

/// Builds the one `EQConfiguration` the engine runs, from the pieces the user
/// controls.
///
/// This is where the "do not stack two corrections" rule is actually enforced.
/// AuraEQ allows at most one measurement-based headphone correction and at most one
/// listening preset at a time. A measurement-based preset already *is* the
/// correction, so selecting one switches the separate correction layer off rather
/// than adding to it — which is the mistake that makes EQ setups sound wrong, and it
/// is not something a user should have to reason about.
public enum EQComposer {

    public struct Input: Equatable, Sendable {
        public var preset: Preset
        /// The correction for the connected headphone, when one is known.
        public var correction: HeadphoneCorrection?
        /// Whether the user asked for the correction layer.
        public var applyCorrection: Bool
        public var correctionStrength: Double
        public var masterEnabled: Bool
        public var automaticPreamp: Bool
        /// With the automatic preamp: volume-matched (true) or maximum headroom.
        public var matchVolume: Bool
        public var manualPreampDB: Double

        public init(
            preset: Preset,
            correction: HeadphoneCorrection? = nil,
            applyCorrection: Bool = false,
            correctionStrength: Double = 1.0,
            masterEnabled: Bool = true,
            automaticPreamp: Bool = true,
            matchVolume: Bool = true,
            manualPreampDB: Double = 0
        ) {
            self.preset = preset
            self.correction = correction
            self.applyCorrection = applyCorrection
            self.correctionStrength = correctionStrength
            self.masterEnabled = masterEnabled
            self.automaticPreamp = automaticPreamp
            self.matchVolume = matchVolume
            self.manualPreampDB = manualPreampDB
        }
    }

    public struct Result: Equatable, Sendable {
        public var configuration: EQConfiguration
        /// True when the correction layer was dropped because the selected preset is
        /// already a measurement-based correction. The UI shows this, so the setting
        /// appearing to have no effect is explained rather than mysterious.
        public var correctionSuppressed: Bool
        public var correctionSuppressionReason: String?

        public init(
            configuration: EQConfiguration,
            correctionSuppressed: Bool = false,
            correctionSuppressionReason: String? = nil
        ) {
            self.configuration = configuration
            self.correctionSuppressed = correctionSuppressed
            self.correctionSuppressionReason = correctionSuppressionReason
        }
    }

    public static func compose(_ input: Input) -> Result {
        var configuration = input.preset.configuration
        configuration.isEnabled = input.masterEnabled
        configuration.preampMode = !input.automaticPreamp ? .manual
            : input.matchVolume ? .volumeMatched : .automatic
        configuration.manualPreampDB = input.manualPreampDB

        let presetIsCorrection = input.preset.provenance == .measurementBased
            && !input.preset.configuration.parametricFilters.isEmpty

        guard input.applyCorrection, let correction = input.correction else {
            return Result(configuration: configuration)
        }

        if presetIsCorrection {
            return Result(
                configuration: configuration,
                correctionSuppressed: true,
                correctionSuppressionReason:
                    "\"\(input.preset.name)\" is already a measurement-based correction for "
                    + "\(correction.modelName), so the separate correction layer is off. "
                    + "Applying both would double the correction."
            )
        }

        // The correction goes first, then the listening preset's own shaping. Order
        // does not change a linear filter chain's magnitude response, but keeping
        // the correction at the front makes the chain readable in diagnostics.
        configuration.parametricFilters =
            correction.scaled(by: input.correctionStrength) + configuration.parametricFilters
        return Result(configuration: configuration)
    }

    /// The headroom the composed configuration needs, for display next to the preamp.
    public static func requiredHeadroomDB(for configuration: EQConfiguration, sampleRate: Double) -> Double {
        FrequencyResponse.peakGainDB(specs: configuration.allFilterSpecs(), sampleRate: sampleRate)
    }
}
