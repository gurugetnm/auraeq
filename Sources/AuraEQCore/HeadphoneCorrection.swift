import Foundation
import AuraEQDSP

/// A measurement-derived correction for a specific headphone, with the provenance
/// kept alongside the numbers.
///
/// The citation fields are not decoration. A correction filter set is only
/// meaningful if you know which unit was measured, on which rig, against which
/// target — two reputable measurements of the same headphone on different fixtures
/// disagree by several decibels above 5 kHz. Carrying the source lets the UI say
/// where a number came from instead of presenting it as fact.
public struct HeadphoneCorrection: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// Human-readable model, e.g. "Sony WH-1000XM5".
    public var modelName: String
    /// Stable key used to match against a detected audio device.
    public var modelKey: String
    /// Who published the underlying frequency-response measurement.
    public var measurementSource: String
    /// The measurement rig, e.g. "Brüel & Kjær 5128".
    public var measurementRig: String
    /// The target curve the correction aims at.
    public var targetCurve: String
    /// Where the filter values came from, verbatim enough to re-fetch.
    public var derivationNote: String
    /// Licence of the source data.
    public var licence: String
    /// Things a listener should know before trusting this correction.
    public var caveats: [String]
    /// The correction itself, as parametric filters.
    public var filters: [FilterSpec]
    /// The preamp the source publishes for this filter set, in decibels.
    public var publishedPreampDB: Double

    public init(
        id: String,
        modelName: String,
        modelKey: String,
        measurementSource: String,
        measurementRig: String,
        targetCurve: String,
        derivationNote: String,
        licence: String,
        caveats: [String],
        filters: [FilterSpec],
        publishedPreampDB: Double
    ) {
        self.id = id
        self.modelName = modelName
        self.modelKey = modelKey
        self.measurementSource = measurementSource
        self.measurementRig = measurementRig
        self.targetCurve = targetCurve
        self.derivationNote = derivationNote
        self.licence = licence
        self.caveats = caveats
        self.filters = filters
        self.publishedPreampDB = publishedPreampDB
    }

    /// A correction scaled towards flat, for listeners who find a full correction
    /// too stark. 1.0 is the measured correction; 0.0 is no correction.
    ///
    /// Scaling gains is not the same as re-fitting the correction at a lower
    /// strength, but for the modest boosts and cuts in a headphone correction the
    /// difference is small, and it is an honest, reversible operation.
    public func scaled(by strength: Double) -> [FilterSpec] {
        let factor = min(max(strength, 0), 1)
        return filters.map { filter in
            var copy = filter
            if filter.type.usesGain { copy.gainDB = filter.gainDB * factor }
            return copy
        }
    }
}

/// The corrections AuraEQ ships.
///
/// See `docs/MEASUREMENTS.md` for the full provenance of every number here.
public enum BuiltInCorrections {

    /// Sony WH-1000XM5, from AutoEQ's published result for Rtings' measurement on a
    /// Brüel & Kjær 5128.
    ///
    /// The ten parametric filters and the -4.2 dB preamp are AutoEQ's own output,
    /// reproduced verbatim. They are not AuraEQ's invention and were not tuned by
    /// ear. AutoEQ is MIT licensed; the underlying measurement is Rtings'.
    public static let sonyWH1000XM5 = HeadphoneCorrection(
        id: "sony-wh-1000xm5-autoeq-rtings-5128",
        modelName: "Sony WH-1000XM5",
        modelKey: "sony-wh-1000xm5",
        measurementSource: "Rtings, via AutoEQ (jaakkopasanen/AutoEq)",
        measurementRig: "Brüel & Kjær 5128",
        targetCurve: "AutoEQ default target for the B&K 5128 over-ear dataset",
        derivationNote: "AutoEq repository, "
            + "results/Rtings/Bruel & Kjaer 5128 over-ear/Sony WH-1000XM5/Sony WH-1000XM5 ParametricEQ.txt. "
            + "Filter values and preamp copied unchanged.",
        licence: "AutoEQ project: MIT. Underlying measurement data: Rtings.",
        caveats: [
            "Measured on one sample of the headphone. Unit-to-unit variation above "
                + "5 kHz is normally a decibel or two, and more at the very top.",
            "Measured on a Brüel & Kjær 5128 rig, which does not match your head. "
                + "Treat the treble corrections as approximate.",
            "The XM5's own response changes with noise cancelling, ambient mode and "
                + "firmware version. The measurement reflects one such state.",
            "Turn off Sony's own equaliser and any DSEE / Clear Bass setting in the "
                + "Sony Headphones Connect app, or you will be stacking two corrections.",
            "AAC over Bluetooth is lossy. A correction cannot undo codec artefacts.",
        ],
        filters: [
            FilterSpec(type: .lowShelf,  frequency: 105,    gainDB: -2.4, q: 0.70),
            FilterSpec(type: .peaking,   frequency: 162,    gainDB: -4.9, q: 0.77),
            FilterSpec(type: .peaking,   frequency: 1069,   gainDB:  4.5, q: 0.64),
            FilterSpec(type: .peaking,   frequency: 1672,   gainDB: -3.6, q: 2.91),
            FilterSpec(type: .peaking,   frequency: 72,     gainDB:  1.7, q: 1.77),
            FilterSpec(type: .highShelf, frequency: 10_000, gainDB:  4.2, q: 0.70),
            FilterSpec(type: .peaking,   frequency: 3359,   gainDB: -2.2, q: 3.34),
            FilterSpec(type: .peaking,   frequency: 2550,   gainDB:  1.9, q: 5.34),
            FilterSpec(type: .peaking,   frequency: 5848,   gainDB:  1.3, q: 5.58),
            FilterSpec(type: .peaking,   frequency: 884,    gainDB: -0.7, q: 4.97),
        ],
        publishedPreampDB: -4.2
    )

    public static let all: [HeadphoneCorrection] = [sonyWH1000XM5]

    public static func correction(forModelKey key: String) -> HeadphoneCorrection? {
        all.first { $0.modelKey == key }
    }
}
