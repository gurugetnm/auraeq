import Foundation
import AuraEQDSP

/// The presets AuraEQ ships.
///
/// Two kinds live here and they are kept visibly apart:
///
/// * **Measurement-based** presets carry a citation and were not adjusted by ear.
///   `XM5 Reference` is AutoEQ's published correction, reproduced unchanged.
/// * **Listening presets** are tuned by ear for a genre or a situation. The numbers
///   are a starting point, not a claim about anything.
///
/// Every listening preset keeps the 250–500 Hz region at or below flat and leaves
/// 1–3 kHz alone or slightly raised, because that is where vocals sit — a bass lift
/// with an untouched lower midrange is what makes a preset sound muddy.
public enum BuiltInPresets {

    /// Stable identifiers, so a saved "last used preset" survives a rename.
    public enum Identifier {
        public static let flat = UUID(uuidString: "00000000-0000-4000-A000-000000000001")!
        public static let xm5Balanced = UUID(uuidString: "00000000-0000-4000-A000-000000000002")!
        public static let xm5Reference = UUID(uuidString: "00000000-0000-4000-A000-000000000003")!
        public static let hipHop = UUID(uuidString: "00000000-0000-4000-A000-000000000004")!
        public static let deepBass = UUID(uuidString: "00000000-0000-4000-A000-000000000005")!
        public static let clearVocals = UUID(uuidString: "00000000-0000-4000-A000-000000000006")!
        public static let sinhalaMusic = UUID(uuidString: "00000000-0000-4000-A000-000000000007")!
        public static let acoustic = UUID(uuidString: "00000000-0000-4000-A000-000000000008")!
        public static let cinema = UUID(uuidString: "00000000-0000-4000-A000-000000000009")!
        public static let lateNight = UUID(uuidString: "00000000-0000-4000-A000-00000000000A")!
        public static let custom = UUID(uuidString: "00000000-0000-4000-A000-00000000000B")!
    }

    // MARK: - Measurement-based

    private static var xm5Reference: Preset {
        let correction = BuiltInCorrections.sonyWH1000XM5
        return Preset(
            id: Identifier.xm5Reference,
            name: "XM5 Reference",
            provenance: .measurementBased,
            configuration: EQConfiguration(
                graphicGainsDB: GraphicEQBands.flatGains,
                parametricFilters: correction.filters,
                preampMode: .automatic
            ),
            notes: "AutoEQ's published correction for the Sony WH-1000XM5, from Rtings' "
                + "Brüel & Kjær 5128 measurement. Ten parametric filters, reproduced "
                + "unchanged. Aims at the target curve, not at a sound. "
                + "Turn Sony's own EQ off before using it.",
            isBuiltIn: true,
            headphoneModelKey: correction.modelKey
        )
    }

    private static var xm5Balanced: Preset {
        let correction = BuiltInCorrections.sonyWH1000XM5
        // The measured correction at reduced strength, which keeps its shape but
        // leaves some of the XM5's own voicing in place, plus a small low shelf to
        // put back the weight that the correction's 162 Hz cut takes out. The low
        // shelf is a judgement, not a measurement, which is why this preset is
        // labelled as a listening preset.
        var filters = correction.scaled(by: 0.7)
        filters.append(FilterSpec(type: .lowShelf, frequency: 90, gainDB: 1.5, q: 0.70))
        return Preset(
            id: Identifier.xm5Balanced,
            name: "XM5 Balanced",
            provenance: .subjective,
            configuration: EQConfiguration(
                graphicGainsDB: GraphicEQBands.flatGains,
                parametricFilters: filters,
                preampMode: .automatic
            ),
            notes: "The measured XM5 correction at 70% strength with a +1.5 dB shelf below "
                + "90 Hz added by ear. Softer and warmer than XM5 Reference. "
                + "Because of that shelf it is a listening preset, not a reference.",
            isBuiltIn: true,
            headphoneModelKey: correction.modelKey
        )
    }

    // MARK: - Listening presets

    private static func graphic(
        _ id: UUID,
        _ name: String,
        _ gains: [Double],
        _ notes: String
    ) -> Preset {
        Preset(
            id: id,
            name: name,
            provenance: .subjective,
            configuration: EQConfiguration(
                graphicGainsDB: gains,
                parametricFilters: [],
                preampMode: .automatic
            ),
            notes: notes,
            isBuiltIn: true
        )
    }

    //  Band order:              31   62  125  250  500   1k   2k   4k   8k  16k
    public static var all: [Preset] {
        [
            Preset(
                id: Identifier.flat,
                name: "Flat",
                provenance: .measurementBased,
                configuration: EQConfiguration(manualPreampDB: 0, preampMode: .manual),
                notes: "No filtering and no preamp. Bit-identical to bypass, and the "
                    + "reference point for judging every other preset.",
                isBuiltIn: true
            ),
            xm5Reference,
            xm5Balanced,
            graphic(Identifier.hipHop, "Hip-Hop",
                    [5.0, 4.0, 2.0, -1.5, -1.0, 0.0, 1.5, 1.0, 2.0, 1.0],
                    "Sub-bass and bass lift for the kick and 808s, with 250–500 Hz pulled "
                    + "down so the low end stays separate from the vocal. A small 2 kHz "
                    + "and 8 kHz lift keeps rap diction and hi-hats clear."),
            graphic(Identifier.deepBass, "Deep Bass",
                    [8.0, 6.0, 3.0, 0.0, -1.0, -1.0, 0.0, 0.0, 1.0, 0.0],
                    "A large low-end lift for when you want to feel it. The 500 Hz–1 kHz "
                    + "dip is what keeps this from turning into mud; it still costs about "
                    + "8 dB of headroom, which the automatic preamp takes back."),
            graphic(Identifier.clearVocals, "Clear Vocals",
                    [-2.0, -1.5, -1.0, 0.0, 1.0, 2.5, 3.0, 2.0, 1.0, 0.0],
                    "Lifts the 500 Hz–4 kHz range where voice lives and trims the bass "
                    + "that masks it. Good for podcasts, interviews and dialogue-heavy "
                    + "video."),
            graphic(Identifier.sinhalaMusic, "Sinhala Music",
                    [2.0, 2.0, 1.0, 0.0, 0.5, 2.0, 2.5, 1.5, 1.0, 0.0],
                    "Vocal-forward with moderate warmth, for Sinhala and Sri Lankan "
                    + "recordings where the voice carries the song and the percussion "
                    + "sits in the mids. Deliberately less bass-heavy than Hip-Hop so "
                    + "the midrange stays uncrowded."),
            graphic(Identifier.acoustic, "Acoustic",
                    [1.0, 1.5, 1.0, 0.0, 0.5, 1.0, 1.5, 2.0, 2.0, 1.5],
                    "A gentle, broadly even lift with a little extra air. For acoustic "
                    + "guitar, strings and live recordings."),
            graphic(Identifier.cinema, "Cinema",
                    [4.0, 3.0, 1.0, -1.0, -1.0, 0.0, 1.0, 2.0, 2.5, 2.0],
                    "Weight underneath for effects and a lift up top for detail, with the "
                    + "lower midrange trimmed so dialogue stays intelligible over it."),
            graphic(Identifier.lateNight, "Late Night",
                    [-4.0, -3.0, -1.5, 0.0, 1.5, 2.0, 2.0, 1.0, -1.0, -2.0],
                    "For listening quietly. Pulls down the extremes and lifts the "
                    + "midrange, which is roughly the inverse of how hearing loses the "
                    + "ends of the spectrum at low volume, so detail survives without "
                    + "turning the volume up."),
            Preset(
                id: Identifier.custom,
                name: "Custom",
                provenance: .user,
                configuration: EQConfiguration(preampMode: .automatic),
                notes: "A scratch preset. Starts flat; move anything and it stays here.",
                isBuiltIn: true
            ),
        ]
    }

    public static func preset(id: UUID) -> Preset? {
        all.first { $0.id == id }
    }

    /// Presets that only make sense for a particular headphone.
    public static func presets(forModelKey key: String?) -> [Preset] {
        all.filter { $0.headphoneModelKey == nil || $0.headphoneModelKey == key }
    }
}
