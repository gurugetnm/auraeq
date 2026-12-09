import Testing
import Foundation
@testable import AuraEQDSP

/// Tests the importer against the exact text the real tools emit.
struct AutoEQImportTests {

    static let parametricFile = """
    Preamp: -4.2 dB
    Filter 1: ON LSC Fc 105 Hz Gain -2.4 dB Q 0.70
    Filter 2: ON PK Fc 162 Hz Gain -4.9 dB Q 0.77
    Filter 3: ON PK Fc 1069 Hz Gain 4.5 dB Q 0.64
    Filter 4: ON PK Fc 1672 Hz Gain -3.6 dB Q 2.91
    Filter 5: ON PK Fc 72 Hz Gain 1.7 dB Q 1.77
    Filter 6: ON HSC Fc 10000 Hz Gain 4.2 dB Q 0.70
    Filter 7: ON PK Fc 3359 Hz Gain -2.2 dB Q 3.34
    Filter 8: ON PK Fc 2550 Hz Gain 1.9 dB Q 5.34
    Filter 9: ON PK Fc 5848 Hz Gain 1.3 dB Q 5.58
    Filter 10: ON PK Fc 884 Hz Gain -0.7 dB Q 4.97
    """

    static let fixedBandFile = """
    Preamp: -8.3 dB
    Filter 1: ON PK Fc 31 Hz Gain -2.7 dB Q 1.41
    Filter 2: ON PK Fc 62 Hz Gain -0.8 dB Q 1.41
    Filter 3: ON PK Fc 125 Hz Gain -4.6 dB Q 1.41
    Filter 4: ON PK Fc 250 Hz Gain -2.8 dB Q 1.41
    Filter 5: ON PK Fc 500 Hz Gain 1.6 dB Q 1.41
    Filter 6: ON PK Fc 1000 Hz Gain 4.0 dB Q 1.41
    Filter 7: ON PK Fc 2000 Hz Gain 0.0 dB Q 1.41
    Filter 8: ON PK Fc 4000 Hz Gain -0.1 dB Q 1.41
    Filter 9: ON PK Fc 8000 Hz Gain 0.8 dB Q 1.41
    Filter 10: ON PK Fc 16000 Hz Gain 8.3 dB Q 1.41
    """

    @Test("The real XM5 parametric file parses to exactly the published filters")
    func parsesParametricFile() throws {
        let profile = try AutoEQImporter.parse(AutoEQImportTests.parametricFile)
        #expect(profile.preampDB == -4.2)
        #expect(profile.filters.count == 10)
        #expect(profile.skippedLines.isEmpty)

        #expect(profile.filters[0].type == .lowShelf)
        #expect(profile.filters[0].frequency == 105)
        #expect(profile.filters[0].gainDB == -2.4)
        #expect(profile.filters[0].q == 0.70)

        #expect(profile.filters[5].type == .highShelf)
        #expect(profile.filters[5].frequency == 10_000)
        #expect(profile.filters[5].gainDB == 4.2)

        #expect(profile.filters.allSatisfy { $0.isEnabled })
        #expect(profile.filters.dropFirst(6).allSatisfy { $0.type == .peaking })
    }

    @Test("An imported profile reproduces the response of the shipped correction")
    func importedProfileMatchesShippedCorrection() throws {
        // The strongest check available: parse the published text, and confirm the
        // resulting response is the same as the hardcoded filter list the app ships.
        // If either the parser or the shipped table drifts, this catches it.
        let profile = try AutoEQImporter.parse(AutoEQImportTests.parametricFile)
        for frequency in FrequencyResponse.logSpacedFrequencies(count: 128) {
            let imported = FrequencyResponse.magnitudeDB(
                specs: profile.filters, atFrequency: frequency, sampleRate: 48_000)
            let shipped = FrequencyResponse.magnitudeDB(
                specs: AutoEQReferenceTests.xm5Filters, atFrequency: frequency, sampleRate: 48_000)
            #expect(abs(imported - shipped) < 1e-9, Comment(rawValue: "\(frequency) Hz"))
        }
    }

    @Test("A fixed-band file maps onto the ten graphic centres")
    func parsesFixedBandFile() throws {
        let profile = try AutoEQImporter.parse(AutoEQImportTests.fixedBandFile)
        #expect(profile.preampDB == -8.3)
        #expect(profile.filters.count == 10)
        #expect(profile.filters.map(\.frequency) == GraphicEQBands.centreFrequencies)
        #expect(profile.filters.allSatisfy { $0.q == 1.41 })
        // A 0.0 dB band is imported as a band, not dropped, so the layout survives.
        #expect(profile.filters[6].gainDB == 0.0)
    }

    @Test("A graphic curve is resampled onto the ten bands with its offset removed")
    func parsesGraphicEQLine() throws {
        // A curve that is flat at -8 dB everywhere except a bump around 1 kHz.
        var pairs: [String] = []
        for frequency in [20, 31, 62, 125, 250, 500, 700, 1_000, 1_400, 2_000, 4_000, 8_000, 16_000, 20_000] {
            let gain = (frequency >= 700 && frequency <= 1_400) ? -2.0 : -8.0
            pairs.append("\(frequency) \(gain)")
        }
        let line = "GraphicEQ: " + pairs.joined(separator: "; ")
        let profile = try AutoEQImporter.parse(line)

        #expect(profile.filters.count == 10)
        #expect(profile.filters.map(\.frequency) == GraphicEQBands.centreFrequencies)
        // The constant -8 dB offset is removed, so the mean is about zero and the
        // 1 kHz band is the one that stands out.
        let gains = profile.filters.map(\.gainDB)
        let mean = gains.reduce(0, +) / Double(gains.count)
        #expect(abs(mean) < 1e-9, Comment(rawValue: "mean \(mean)"))
        let oneKilohertzIndex = GraphicEQBands.centreFrequencies.firstIndex(of: 1_000)!
        #expect(gains[oneKilohertzIndex] == gains.max())
        #expect(gains[oneKilohertzIndex] > 3.0)
    }

    @Test("Filters marked OFF import as bypassed bands rather than vanishing")
    func preservesDisabledFilters() throws {
        let text = """
        Preamp: -1.0 dB
        Filter 1: ON PK Fc 100 Hz Gain 3.0 dB Q 1.00
        Filter 2: OFF PK Fc 200 Hz Gain 0.0 dB Q 1.00
        Filter 3: ON PK Fc 400 Hz Gain -2.0 dB Q 1.00
        """
        let profile = try AutoEQImporter.parse(text)
        #expect(profile.filters.count == 3)
        #expect(profile.filters[1].isEnabled == false)
        #expect(profile.filters[1].frequency == 200)
    }

    @Test("Bandwidth in octaves converts to the equivalent Q")
    func convertsBandwidthToQ() throws {
        // One octave of bandwidth is Q = sqrt(2) / 1 = 1.4142.
        let profile = try AutoEQImporter.parse("Filter 1: ON PK Fc 1000 Hz Gain 3.0 dB BW 1.00")
        #expect(profile.filters.count == 1)
        #expect(abs(profile.filters[0].q - 1.414_2) < 0.001, Comment(rawValue: "\(profile.filters[0].q)"))
    }

    @Test("Formatting variations in real-world exports still parse")
    func toleratesFormattingVariation() throws {
        let variants = [
            "Filter 1: ON PK Fc 1000 Hz Gain 3,5 dB Q 1,20",         // comma decimals
            "Filter  1 :  ON   PK   Fc  1000 Hz  Gain  3.5 dB  Q 1.2", // extra spacing
            "filter 1: on pk fc 1000 hz gain 3.5 db q 1.2",           // lower case
            "Filter 1: ON PEQ Fc 1000 Hz Gain 3.5 dB Q 1.2",          // PEQ alias
        ]
        for variant in variants {
            let profile = try AutoEQImporter.parse(variant)
            #expect(profile.filters.count == 1, Comment(rawValue: variant))
            #expect(profile.filters[0].frequency == 1_000, Comment(rawValue: variant))
            #expect(abs(profile.filters[0].gainDB - 3.5) < 0.001, Comment(rawValue: variant))
            #expect(abs(profile.filters[0].q - 1.2) < 0.001, Comment(rawValue: variant))
        }
    }

    @Test("Comments and blank lines are ignored")
    func ignoresCommentsAndBlanks() throws {
        let text = """
        # Generated by AutoEq
        Preamp: -2.0 dB

        # the filters follow
        Filter 1: ON PK Fc 500 Hz Gain 2.0 dB Q 1.00
        """
        let profile = try AutoEQImporter.parse(text)
        #expect(profile.preampDB == -2.0)
        #expect(profile.filters.count == 1)
    }

    @Test("A file with no filters is reported rather than silently importing nothing")
    func rejectsEmptyProfile() {
        #expect(throws: AutoEQImportError.noFiltersFound) {
            try AutoEQImporter.parse("Preamp: -3.0 dB\nsome unrelated text\n")
        }
        #expect(throws: AutoEQImportError.noFiltersFound) {
            try AutoEQImporter.parse("")
        }
    }

    @Test("A profile with more filters than the engine can run is refused with a count")
    func rejectsOversizedProfile() {
        var lines = ["Preamp: 0.0 dB"]
        for index in 1...(RealtimeEQKernel.maxSections + 5) {
            lines.append("Filter \(index): ON PK Fc \(100 + index * 10) Hz Gain 1.0 dB Q 1.00")
        }
        #expect(throws: AutoEQImportError.self) {
            try AutoEQImporter.parse(lines.joined(separator: "\n"))
        }
    }

    @Test("Hostile input cannot produce unstable filters")
    func hostileInputIsSafe() throws {
        let text = """
        Preamp: -999999 dB
        Filter 1: ON PK Fc 0 Hz Gain 500 dB Q 0
        Filter 2: ON PK Fc 999999999 Hz Gain -500 dB Q 99999
        Filter 3: ON LSC Fc -100 Hz Gain 50 dB Q -3
        """
        let profile = try AutoEQImporter.parse(text)
        for filter in profile.filters {
            for rate in [44_100.0, 48_000.0, 192_000.0] {
                #expect(BiquadDesigner.coefficients(for: filter, sampleRate: rate).isStable)
            }
        }
    }

    @Test("Export then import round-trips a filter set")
    func exportRoundTrip() throws {
        let original = AutoEQReferenceTests.xm5Filters
        let text = AutoEQExporter.parametricText(preampDB: -4.2, filters: original)
        let reimported = try AutoEQImporter.parse(text)
        #expect(reimported.preampDB == -4.2)
        #expect(reimported.filters.count == original.count)
        for (index, filter) in reimported.filters.enumerated() {
            #expect(filter.type == original[index].type)
            #expect(abs(filter.frequency - original[index].frequency) < 1)
            #expect(abs(filter.gainDB - original[index].gainDB) < 0.05)
            #expect(abs(filter.q - original[index].q) < 0.005)
        }
    }
}
