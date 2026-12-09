import Foundation

/// How a device is attached, mirroring Core Audio's transport types without
/// depending on Core Audio, so the matching rules can be unit-tested.
public enum DeviceTransport: String, Codable, Sendable, CaseIterable {
    case builtIn
    case bluetooth
    case usb
    case displayPort
    case airPlay
    case virtual
    case aggregate
    case other

    public var displayName: String {
        switch self {
        case .builtIn: return "Built-in"
        case .bluetooth: return "Bluetooth"
        case .usb: return "USB"
        case .displayPort: return "DisplayPort"
        case .airPlay: return "AirPlay"
        case .virtual: return "Virtual"
        case .aggregate: return "Aggregate"
        case .other: return "Other"
        }
    }
}

/// Everything AuraEQ needs to know about an output device, as a plain value.
///
/// Deliberately free of `AudioObjectID` so the detection and profile-selection rules
/// are testable without hardware; the Core Audio layer builds these.
public struct AudioDeviceDescriptor: Codable, Equatable, Sendable, Identifiable, Hashable {
    /// Core Audio's device UID. Stable across reconnects for a given device, which is
    /// what per-device profiles are keyed on.
    public var uid: String
    public var name: String
    public var transport: DeviceTransport
    public var nominalSampleRate: Double
    public var outputChannelCount: Int

    public var id: String { uid }

    public init(
        uid: String,
        name: String,
        transport: DeviceTransport,
        nominalSampleRate: Double = 48_000,
        outputChannelCount: Int = 2
    ) {
        self.uid = uid
        self.name = name
        self.transport = transport
        self.nominalSampleRate = nominalSampleRate
        self.outputChannelCount = outputChannelCount
    }
}

/// Recognises known headphone models from a device's advertised name.
///
/// Name matching is the only option available: Core Audio does not expose a model
/// identifier for a Bluetooth audio device, and reading one over AVRCP or a Sony
/// vendor protocol would mean pairing with the headphone as a peripheral, which is
/// far more invasive than an equaliser needs to be. The cost is that a renamed
/// device stops being recognised, which is why a manual override exists.
public enum HeadphoneMatcher {

    public struct Rule: Sendable {
        public let modelKey: String
        public let modelName: String
        /// Normalised substrings that identify the model.
        public let patterns: [String]
        /// Normalised substrings that rule it out, to keep near-identical model
        /// numbers apart.
        public let antiPatterns: [String]
    }

    public static let rules: [Rule] = [
        Rule(
            modelKey: "sony-wh-1000xm5",
            modelName: "Sony WH-1000XM5",
            // "WH-1000XM5", "WH1000XM5", "WH 1000 XM5" all normalise to wh1000xm5.
            patterns: ["wh1000xm5"],
            antiPatterns: ["wh1000xm2", "wh1000xm3", "wh1000xm4", "wh1000xm6", "wf1000xm5"]
        ),
    ]

    /// Lower-cased with every separator removed, so punctuation and spacing in the
    /// advertised name cannot defeat a match.
    public static func normalise(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The model key for a device, or nil when nothing is recognised.
    public static func modelKey(forDeviceNamed name: String) -> String? {
        let normalised = normalise(name)
        for rule in rules {
            if rule.antiPatterns.contains(where: { normalised.contains($0) }) { continue }
            if rule.patterns.contains(where: { normalised.contains($0) }) { return rule.modelKey }
        }
        return nil
    }

    public static func modelName(forModelKey key: String) -> String? {
        rules.first { $0.modelKey == key }?.modelName
    }
}

/// What AuraEQ currently believes about the output device, as one value the UI can
/// render without asking any further questions.
public struct OutputDeviceState: Equatable, Sendable {
    public var device: AudioDeviceDescriptor?
    /// Recognised model key, from the name or from a user override.
    public var recognisedModelKey: String?
    /// True when the model key came from the user rather than from name matching.
    public var modelWasSetManually: Bool

    public init(
        device: AudioDeviceDescriptor? = nil,
        recognisedModelKey: String? = nil,
        modelWasSetManually: Bool = false
    ) {
        self.device = device
        self.recognisedModelKey = recognisedModelKey
        self.modelWasSetManually = modelWasSetManually
    }

    public var isBluetooth: Bool { device?.transport == .bluetooth }

    /// Only ever true for a device that is the current output *and* recognised.
    /// There is no inference from "a device with this name was once paired".
    public var hasRecognisedHeadphones: Bool {
        device != nil && recognisedModelKey != nil
    }

    public var displayName: String { device?.name ?? "No output device" }

    public static let none = OutputDeviceState()
}
