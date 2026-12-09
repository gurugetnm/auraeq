import Foundation

/// A filter set parsed out of an AutoEQ / REW style text file.
public struct AutoEQProfile: Equatable, Sendable {
    public var preampDB: Double
    public var filters: [FilterSpec]
    /// Lines the parser recognised as filters but could not use, so the UI can tell
    /// the user what was dropped instead of silently importing a partial profile.
    public var skippedLines: [String]

    public init(preampDB: Double, filters: [FilterSpec], skippedLines: [String] = []) {
        self.preampDB = preampDB
        self.filters = filters
        self.skippedLines = skippedLines
    }
}

public enum AutoEQImportError: Error, LocalizedError, Equatable {
    case noFiltersFound
    case unreadableFile(String)
    case tooManyFilters(Int, limit: Int)

    public var errorDescription: String? {
        switch self {
        case .noFiltersFound:
            return "No EQ filters were found in that file. AuraEQ expects an AutoEQ or REW "
                + "\"ParametricEQ\", \"FixedBandEQ\" or \"GraphicEQ\" text file."
        case .unreadableFile(let reason):
            return "The file could not be read: \(reason)"
        case .tooManyFilters(let count, let limit):
            return "That profile has \(count) filters; AuraEQ can run \(limit)."
        }
    }
}

/// Reads the text formats AutoEQ and Room EQ Wizard export.
///
/// Two shapes are handled:
///
/// * Parametric / fixed band, one filter per line:
///   `Filter 1: ON PK Fc 1069 Hz Gain 4.5 dB Q 0.64`
/// * Graphic, a single line of frequency/gain pairs:
///   `GraphicEQ: 20 -8.6; 21 -8.6; ...`
///
/// Being tolerant here matters: these files are produced by several tools with small
/// formatting differences, and a user importing their headphone's correction should
/// not have to care which one wrote it.
public enum AutoEQImporter {

    public static func parse(_ text: String) throws -> AutoEQProfile {
        var preampDB = 0.0
        var filters: [FilterSpec] = []
        var skipped: [String] = []

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }

            if let value = parsePreamp(line) {
                preampDB = value
                continue
            }
            if let graphic = parseGraphicEQLine(line) {
                // A graphic line is a complete profile on its own.
                return AutoEQProfile(preampDB: preampDB, filters: graphic, skippedLines: skipped)
            }
            if line.lowercased().hasPrefix("filter") {
                if let spec = parseFilterLine(line) {
                    filters.append(spec)
                } else if !isIntentionallyOffFilter(line) {
                    skipped.append(line)
                }
                continue
            }
        }

        guard !filters.isEmpty else { throw AutoEQImportError.noFiltersFound }
        guard filters.count <= RealtimeEQKernel.maxSections else {
            throw AutoEQImportError.tooManyFilters(filters.count, limit: RealtimeEQKernel.maxSections)
        }
        return AutoEQProfile(preampDB: preampDB, filters: filters, skippedLines: skipped)
    }

    public static func parse(contentsOf url: URL) throws -> AutoEQProfile {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw AutoEQImportError.unreadableFile(error.localizedDescription)
        }
        guard let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else {
            throw AutoEQImportError.unreadableFile("not valid text")
        }
        return try parse(text)
    }

    // MARK: - Line parsers

    /// `Preamp: -4.2 dB`
    static func parsePreamp(_ line: String) -> Double? {
        let lower = line.lowercased()
        guard lower.hasPrefix("preamp") else { return nil }
        return firstNumber(in: line)
    }

    /// `Filter 1: ON PK Fc 1069 Hz Gain 4.5 dB Q 0.64`
    ///
    /// Filters marked `OFF` or with type `None` are imported as bypassed bands rather
    /// than dropped, so the band layout of the original profile is preserved.
    static func parseFilterLine(_ line: String) -> FilterSpec? {
        let tokens = line
            .replacingOccurrences(of: ":", with: " ")
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
        guard tokens.count >= 4 else { return nil }

        var isEnabled = true
        var type: FilterType?
        var frequency: Double?
        var gain: Double = 0
        var q: Double = 0.707

        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let upper = token.uppercased()
            switch upper {
            case "ON": isEnabled = true
            case "OFF": isEnabled = false
            case "FC":
                if index + 1 < tokens.count { frequency = Double(sanitiseNumber(tokens[index + 1])) }
            case "GAIN":
                if index + 1 < tokens.count { gain = Double(sanitiseNumber(tokens[index + 1])) ?? 0 }
            case "Q":
                if index + 1 < tokens.count { q = Double(sanitiseNumber(tokens[index + 1])) ?? 0.707 }
            case "BW":
                // Bandwidth in octaves, as REW sometimes writes. Q = sqrt(2^BW) / (2^BW - 1).
                if index + 1 < tokens.count, let bandwidth = Double(sanitiseNumber(tokens[index + 1])),
                   bandwidth > 0 {
                    let ratio = pow(2.0, bandwidth)
                    q = ratio.squareRoot() / (ratio - 1)
                }
            default:
                if type == nil, let parsed = FilterType.fromAutoEQCode(upper) { type = parsed }
            }
            index += 1
        }

        guard let type, let frequency, frequency > 0 else { return nil }
        return FilterSpec(type: type, frequency: frequency, gainDB: gain, q: q, isEnabled: isEnabled)
    }

    static func isIntentionallyOffFilter(_ line: String) -> Bool {
        let upper = line.uppercased()
        return upper.contains(" OFF ") || upper.contains("NONE")
    }

    /// `GraphicEQ: 20 -8.6; 21 -8.6; ...`
    ///
    /// A graphic file is a dense sampled curve, not a filter list. Rather than
    /// pretend to fit filters to it — which would be inventing values — the curve is
    /// resampled onto AuraEQ's ten fixed bands by averaging each band's octave.
    /// The limitation is reported to the user at import time.
    static func parseGraphicEQLine(_ line: String) -> [FilterSpec]? {
        guard let colonIndex = line.firstIndex(of: ":") else { return nil }
        let head = line[line.startIndex..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
        guard head.replacingOccurrences(of: " ", with: "") == "graphiceq" else { return nil }

        var points: [(frequency: Double, gainDB: Double)] = []
        for pair in line[line.index(after: colonIndex)...].split(separator: ";") {
            let parts = pair.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2,
                  let frequency = Double(sanitiseNumber(parts[0])),
                  let gain = Double(sanitiseNumber(parts[1])),
                  frequency > 0 else { continue }
            points.append((frequency, gain))
        }
        guard points.count >= 2 else { return nil }
        return graphicBandSpecs(from: points)
    }

    /// Average a sampled curve into the ten fixed bands.
    static func graphicBandSpecs(from points: [(frequency: Double, gainDB: Double)]) -> [FilterSpec] {
        let sorted = points.sorted { $0.frequency < $1.frequency }
        var gains: [Double] = []
        for centre in GraphicEQBands.centreFrequencies {
            // One octave around the centre.
            let lower = centre / 1.414_213_6
            let upper = centre * 1.414_213_6
            let inBand = sorted.filter { $0.frequency >= lower && $0.frequency <= upper }
            if inBand.isEmpty {
                gains.append(interpolate(sorted, at: centre))
            } else {
                gains.append(inBand.reduce(0) { $0 + $1.gainDB } / Double(inBand.count))
            }
        }
        // A graphic export already has its preamp folded in as an overall offset.
        // Remove the mean so the ten bands describe shape, and let AuraEQ's own
        // preamp handle level.
        let mean = gains.reduce(0, +) / Double(gains.count)
        gains = gains.map { $0 - mean }
        return GraphicEQBands.specs(gainsDB: gains)
    }

    static func interpolate(_ points: [(frequency: Double, gainDB: Double)], at frequency: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if frequency <= first.frequency { return first.gainDB }
        if frequency >= last.frequency { return last.gainDB }
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            if frequency <= current.frequency {
                let span = log10(current.frequency) - log10(previous.frequency)
                guard span > 0 else { return current.gainDB }
                let position = (log10(frequency) - log10(previous.frequency)) / span
                return previous.gainDB + (current.gainDB - previous.gainDB) * position
            }
        }
        return last.gainDB
    }

    static func sanitiseNumber(_ token: String) -> String {
        token.replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: CharacterSet(charactersIn: "+()[]"))
    }

    static func firstNumber(in line: String) -> Double? {
        var current = ""
        for character in line {
            if character.isNumber || character == "." || character == "-" || character == "+" {
                current.append(character)
            } else if !current.isEmpty {
                if let value = Double(current) { return value }
                current = ""
            }
        }
        return Double(current)
    }
}

/// Writes AuraEQ's own filter sets back out in AutoEQ's parametric format, so a
/// preset built here can be taken to any other equaliser.
public enum AutoEQExporter {
    public static func parametricText(preampDB: Double, filters: [FilterSpec]) -> String {
        var lines = [String(format: "Preamp: %.1f dB", preampDB)]
        for (index, filter) in filters.enumerated() {
            lines.append(String(
                format: "Filter %d: %@ %@ Fc %.0f Hz Gain %.1f dB Q %.2f",
                index + 1,
                filter.isEnabled ? "ON" : "OFF",
                filter.type.autoEQCode,
                filter.frequency,
                filter.gainDB,
                filter.q
            ))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
