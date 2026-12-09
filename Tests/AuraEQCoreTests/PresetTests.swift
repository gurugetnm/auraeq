import Testing
import Foundation
@testable import AuraEQCore
@testable import AuraEQDSP

struct BuiltInPresetTests {

    @Test("Every preset the project promises is present, exactly once")
    func allPresetsExist() {
        let expected = [
            "Flat", "XM5 Balanced", "XM5 Reference", "Hip-Hop", "Deep Bass",
            "Clear Vocals", "Sinhala Music", "Acoustic", "Cinema", "Late Night", "Custom",
        ]
        let names = BuiltInPresets.all.map(\.name)
        for name in expected {
            #expect(names.contains(name), Comment(rawValue: "missing \(name)"))
        }
        #expect(names.count == expected.count)
        #expect(Set(names).count == names.count, "preset names must be unique")
        #expect(Set(BuiltInPresets.all.map(\.id)).count == names.count, "preset ids must be unique")
    }

    @Test("Flat really is flat")
    func flatIsFlat() {
        let flat = BuiltInPresets.preset(id: BuiltInPresets.Identifier.flat)!
        #expect(flat.configuration.isFlat)
        #expect(flat.configuration.allFilterSpecs().isEmpty)
        #expect(PreampCalculator.effectivePreampDB(for: flat.configuration, sampleRate: 48_000) == 0)
        // And it must not alter a signal at all.
        for frequency in FrequencyResponse.logSpacedFrequencies(count: 64) {
            let response = FrequencyResponse.curveDB(
                configuration: flat.configuration, frequencies: [frequency], sampleRate: 48_000)[0]
            #expect(abs(response) < 1e-12)
        }
    }

    @Test("Measurement-based and listening presets are kept distinct")
    func provenanceIsHonest() {
        let reference = BuiltInPresets.preset(id: BuiltInPresets.Identifier.xm5Reference)!
        #expect(reference.provenance == .measurementBased)
        #expect(reference.notes.contains("AutoEQ"))
        #expect(reference.headphoneModelKey == "sony-wh-1000xm5")

        // XM5 Balanced adds a shelf chosen by ear, so claiming it is
        // measurement-based would be a false claim about its provenance.
        let balanced = BuiltInPresets.preset(id: BuiltInPresets.Identifier.xm5Balanced)!
        #expect(balanced.provenance == .subjective)

        let listeningPresets = [
            BuiltInPresets.Identifier.hipHop,
            BuiltInPresets.Identifier.deepBass,
            BuiltInPresets.Identifier.clearVocals,
            BuiltInPresets.Identifier.sinhalaMusic,
            BuiltInPresets.Identifier.acoustic,
            BuiltInPresets.Identifier.cinema,
            BuiltInPresets.Identifier.lateNight,
        ]
        for identifier in listeningPresets {
            let preset = BuiltInPresets.preset(id: identifier)!
            #expect(preset.provenance == .subjective, Comment(rawValue: preset.name))
            #expect(!preset.notes.isEmpty, Comment(rawValue: "\(preset.name) needs a description"))
        }
    }

    @Test("XM5 Reference carries the published filter values unchanged")
    func referenceMatchesPublishedCorrection() {
        let reference = BuiltInPresets.preset(id: BuiltInPresets.Identifier.xm5Reference)!
        let correction = BuiltInCorrections.sonyWH1000XM5
        #expect(reference.configuration.parametricFilters.count == 10)
        for (index, filter) in reference.configuration.parametricFilters.enumerated() {
            #expect(filter.type == correction.filters[index].type)
            #expect(filter.frequency == correction.filters[index].frequency)
            #expect(filter.gainDB == correction.filters[index].gainDB)
            #expect(filter.q == correction.filters[index].q)
        }
        // The correction lives in the parametric section only, so it cannot be
        // accidentally combined with the ten graphic sliders.
        #expect(reference.configuration.graphicGainsDB == GraphicEQBands.flatGains)
    }

    @Test("Every listening preset stays inside the ten-band range")
    func listeningPresetsAreInRange() {
        for preset in BuiltInPresets.all {
            for gain in preset.configuration.graphicGainsDB {
                #expect(GraphicEQBands.gainRange.contains(gain),
                        Comment(rawValue: "\(preset.name): \(gain) dB out of range"))
            }
        }
    }

    @Test("No preset needs more headroom than the preamp can provide")
    func presetsStayWithinHeadroom() {
        for preset in BuiltInPresets.all {
            let configuration = preset.configuration
            let headroom = EQComposer.requiredHeadroomDB(for: configuration, sampleRate: 48_000)
            #expect(headroom <= -EQConfiguration.preampRange.lowerBound,
                    Comment(rawValue: "\(preset.name) needs \(headroom) dB"))
            // And with the automatic preamp on, the net peak must not exceed 0 dB.
            var automatic = configuration
            automatic.preampMode = .automatic
            let curve = FrequencyResponse.curveDB(
                configuration: automatic,
                frequencies: FrequencyResponse.logSpacedFrequencies(count: 512),
                sampleRate: 48_000)
            #expect((curve.max() ?? 0) <= 0.01,
                    Comment(rawValue: "\(preset.name) peaks at \(curve.max() ?? 0) dB after preamp"))
        }
    }

    @Test("Bass-forward presets do not also boost the lower midrange")
    func bassPresetsAvoidMud() {
        // The stated design rule for these presets: a bass lift with an untouched
        // 250-500 Hz band is what makes a preset sound muddy. Hold the presets to it.
        let bassForward = [
            BuiltInPresets.Identifier.hipHop,
            BuiltInPresets.Identifier.deepBass,
            BuiltInPresets.Identifier.cinema,
        ]
        let index250 = GraphicEQBands.centreFrequencies.firstIndex(of: 250)!
        let index500 = GraphicEQBands.centreFrequencies.firstIndex(of: 500)!
        for identifier in bassForward {
            let preset = BuiltInPresets.preset(id: identifier)!
            let gains = preset.configuration.graphicGainsDB
            #expect(gains[0] > 2.0, Comment(rawValue: "\(preset.name) should lift the bass"))
            #expect(gains[index250] <= 0.0, Comment(rawValue: "\(preset.name) 250 Hz = \(gains[index250])"))
            #expect(gains[index500] <= 0.0, Comment(rawValue: "\(preset.name) 500 Hz = \(gains[index500])"))
        }
    }

    @Test("Vocal-forward presets keep the vocal range at or above flat")
    func vocalPresetsPreserveVocals() {
        let vocalForward = [
            BuiltInPresets.Identifier.clearVocals,
            BuiltInPresets.Identifier.sinhalaMusic,
        ]
        let index1k = GraphicEQBands.centreFrequencies.firstIndex(of: 1_000)!
        let index2k = GraphicEQBands.centreFrequencies.firstIndex(of: 2_000)!
        for identifier in vocalForward {
            let gains = BuiltInPresets.preset(id: identifier)!.configuration.graphicGainsDB
            #expect(gains[index1k] > 0)
            #expect(gains[index2k] > 0)
        }
    }

    @Test("Headphone-specific presets are hidden when that headphone is not connected")
    func headphoneSpecificFiltering() {
        let withXM5 = BuiltInPresets.presets(forModelKey: "sony-wh-1000xm5")
        #expect(withXM5.contains { $0.name == "XM5 Reference" })

        let withNothing = BuiltInPresets.presets(forModelKey: nil)
        #expect(!withNothing.contains { $0.name == "XM5 Reference" })
        #expect(withNothing.contains { $0.name == "Hip-Hop" })
        #expect(withNothing.contains { $0.name == "Flat" })
    }

    @Test("Every shipped preset designs to stable filters at every supported rate")
    func presetsAreStable() {
        for preset in BuiltInPresets.all {
            for rate in [44_100.0, 48_000.0, 88_200.0, 96_000.0, 192_000.0] {
                for spec in preset.configuration.allFilterSpecs() {
                    #expect(BiquadDesigner.coefficients(for: spec, sampleRate: rate).isStable,
                            Comment(rawValue: "\(preset.name) at \(rate) Hz"))
                }
            }
        }
    }

    @Test("A preset round-trips through JSON without losing anything")
    func presetCoding() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for preset in BuiltInPresets.all {
            let decoded = try decoder.decode(Preset.self, from: encoder.encode(preset))
            #expect(decoded.name == preset.name)
            #expect(decoded.provenance == preset.provenance)
            #expect(decoded.configuration == preset.configuration)
            #expect(decoded.headphoneModelKey == preset.headphoneModelKey)
        }
    }

    @Test("Duplicating a built-in produces an editable user copy")
    func duplication() {
        let source = BuiltInPresets.preset(id: BuiltInPresets.Identifier.hipHop)!
        let copy = source.duplicated()
        #expect(copy.id != source.id)
        #expect(copy.isBuiltIn == false)
        #expect(copy.provenance == .user)
        #expect(copy.configuration == source.configuration)
        #expect(copy.name == "Hip-Hop Copy")
    }
}
