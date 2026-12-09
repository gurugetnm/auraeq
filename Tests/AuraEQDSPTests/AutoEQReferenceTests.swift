import Testing
import Foundation
@testable import AuraEQDSP

/// Cross-checks AuraEQ's biquad designer against an independently computed response.
///
/// The fixture is AutoEQ's own `parametric_eq` curve for the Sony WH-1000XM5: the
/// magnitude response AutoEQ calculated for the same ten filter parameters AuraEQ
/// ships. If AuraEQ's cookbook implementation, its shelf Q convention or its
/// transfer-function evaluation were wrong, the two curves would diverge.
///
/// This is the test that makes the shipped correction trustworthy. Agreeing with the
/// tool that produced the numbers is stronger evidence than any self-consistent
/// check of our own maths.
struct AutoEQReferenceTests {

    /// AutoEQ's published filter set for the XM5, verbatim.
    static let xm5Filters: [FilterSpec] = [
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
    ]

    /// AutoEQ's own parametric response is computed at 44.1 kHz, which is where the
    /// two curves agree most closely (worst 0.084 dB, against 0.116 dB at 48 kHz and
    /// 0.419 dB at 96 kHz). The spread with sample rate is the bilinear transform
    /// warping the high shelf differently, which is real and expected, not an error.
    static let sampleRate: Double = 44_100

    struct ReferencePoint {
        let frequency: Double
        let expectedDB: Double
    }

    static func loadReference() throws -> [ReferencePoint] {
        let url = try #require(
            Bundle.module.url(forResource: "xm5-autoeq-parametric-response", withExtension: "csv",
                              subdirectory: "Fixtures")
                ?? Bundle.module.url(forResource: "xm5-autoeq-parametric-response", withExtension: "csv")
        )
        let text = try String(contentsOf: url, encoding: .utf8)
        var points: [ReferencePoint] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("#") || line.hasPrefix("frequency") { continue }
            let parts = line.split(separator: ",")
            guard parts.count == 2,
                  let frequency = Double(parts[0]),
                  let gain = Double(parts[1]) else { continue }
            points.append(ReferencePoint(frequency: frequency, expectedDB: gain))
        }
        return points
    }

    @Test("Cascade response matches AutoEQ's own computed curve for the XM5 filter set")
    func matchesAutoEQResponse() throws {
        let reference = try AutoEQReferenceTests.loadReference()
        #expect(reference.count > 500, "fixture should cover the audible band densely")

        var worstError = 0.0
        var worstFrequency = 0.0
        var sumOfSquares = 0.0

        for point in reference {
            let computed = FrequencyResponse.magnitudeDB(
                specs: AutoEQReferenceTests.xm5Filters,
                atFrequency: point.frequency,
                sampleRate: AutoEQReferenceTests.sampleRate
            )
            let error = abs(computed - point.expectedDB)
            sumOfSquares += error * error
            if error > worstError {
                worstError = error
                worstFrequency = point.frequency
            }
        }

        let rmsError = (sumOfSquares / Double(reference.count)).squareRoot()

        let summary = String(
            format: "worst %.4f dB at %.1f Hz, RMS %.4f dB",
            worstError, worstFrequency, rmsError
        )

        // AutoEQ rounds its published filter parameters to one decimal of gain and
        // two of Q before writing them out, so a residual of this size is parameter
        // rounding rather than an implementation difference. An independent
        // reimplementation of the same cookbook formulas reproduces AuraEQ's numbers
        // to floating-point noise, which is what pins the cause down.
        //
        // Measured on this filter set: worst 0.084 dB, RMS 0.033 dB. The thresholds
        // sit just above that, so a genuine regression in the designer -- a wrong
        // shelf convention, a sign error, a bad normalisation -- moves the error by
        // whole decibels and trips this immediately. 0.1 dB is itself well under the
        // roughly 0.5 to 1 dB a listener can detect.
        #expect(worstError < 0.1, Comment(rawValue: summary))
        #expect(rmsError < 0.04, Comment(rawValue: summary))
    }

    @Test("Every shipped XM5 filter designs to a stable biquad")
    func filtersAreStable() {
        for rate in [44_100.0, 48_000.0, 88_200.0, 96_000.0, 192_000.0] {
            for filter in AutoEQReferenceTests.xm5Filters {
                let coefficients = BiquadDesigner.coefficients(for: filter, sampleRate: rate)
                #expect(coefficients.isStable,
                        Comment(rawValue: "\(filter.type) at \(filter.frequency) Hz, fs \(rate) Hz"))
            }
        }
    }
}
