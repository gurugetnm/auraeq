import Foundation
import AuraEQDSP

/// Where a preset's numbers came from.
///
/// This distinction is surfaced in the UI rather than kept as a code comment,
/// because the two kinds carry very different weight: one is a measurement with a
/// citation, the other is somebody's taste.
public enum PresetProvenance: String, Codable, Sendable, CaseIterable {
    /// Derived from a published frequency-response measurement and a target curve.
    case measurementBased
    /// Tuned by ear for a genre or a listening situation. Not a correction.
    case subjective
    /// Created or edited by the user.
    case user

    public var displayName: String {
        switch self {
        case .measurementBased: return "Measurement-based"
        case .subjective: return "Listening preset"
        case .user: return "Custom"
        }
    }

    public var explanation: String {
        switch self {
        case .measurementBased:
            return "Built from a published measurement of this headphone against a target curve. "
                + "Aims at accuracy, not a particular sound."
        case .subjective:
            return "Tuned by ear for a kind of music or a listening situation. "
                + "Not based on a measurement of your headphones."
        case .user:
            return "Your own preset."
        }
    }
}

/// A named, storable equaliser setting.
public struct Preset: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var provenance: PresetProvenance
    public var configuration: EQConfiguration
    /// Free text shown in the UI: what the preset is for, and for measurement-based
    /// presets, where the data came from.
    public var notes: String
    /// True for the presets AuraEQ ships, which cannot be deleted or renamed in place.
    public var isBuiltIn: Bool
    /// When set, this preset is only offered for a matching headphone model.
    public var headphoneModelKey: String?
    public var createdAt: Date
    public var modifiedAt: Date
    /// The preset this one was copied from, when it was made by duplicating or
    /// editing another. Lets "Reset" put back the original's values.
    public var derivedFromID: UUID?

    public init(
        id: UUID = UUID(),
        name: String,
        provenance: PresetProvenance,
        configuration: EQConfiguration,
        notes: String = "",
        isBuiltIn: Bool = false,
        headphoneModelKey: String? = nil,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        derivedFromID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.provenance = provenance
        self.configuration = configuration
        self.notes = notes
        self.isBuiltIn = isBuiltIn
        self.headphoneModelKey = headphoneModelKey
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.derivedFromID = derivedFromID
    }

    /// A user-owned copy, as made by "Duplicate".
    public func duplicated(named newName: String? = nil) -> Preset {
        Preset(
            id: UUID(),
            name: newName ?? "\(name) Copy",
            provenance: .user,
            configuration: configuration,
            notes: notes,
            isBuiltIn: false,
            headphoneModelKey: headphoneModelKey,
            createdAt: Date(),
            modifiedAt: Date(),
            derivedFromID: id
        )
    }
}
