import Foundation
import AuraEQDSP

/// Reads and writes `AppSettings` as JSON on disk.
///
/// Writes are atomic: the new file is written beside the old one and then moved into
/// place, so a crash or a power cut during a save cannot leave a half-written
/// settings file. A settings file that fails to parse is moved aside rather than
/// deleted, and the app starts from defaults — the user keeps their old file in case
/// it is recoverable, and still gets a working app.
public final class SettingsStore {

    public enum LoadOutcome: Equatable, Sendable {
        case loaded
        case noFileYet
        /// The file existed but could not be decoded. It was renamed to this path.
        case recoveredFromCorruptFile(movedTo: URL)
    }

    private let directory: URL
    private let fileName = "settings.json"

    public var fileURL: URL { directory.appendingPathComponent(fileName) }

    /// - Parameter directory: where to keep the settings file. Defaults to
    ///   `~/Library/Application Support/AuraEQ`. Injectable so the tests can use a
    ///   temporary directory instead of the real one.
    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.directory = support.appendingPathComponent("AuraEQ", isDirectory: true)
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    @discardableResult
    public func save(_ settings: AppSettings) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try SettingsStore.encoder.encode(settings)
        let temporary = directory.appendingPathComponent("\(fileName).\(UUID().uuidString).tmp")
        try data.write(to: temporary, options: .atomic)
        // replaceItemAt keeps the destination intact if the move fails.
        if FileManager.default.fileExists(atPath: fileURL.path) {
            _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: fileURL)
        }
        return fileURL
    }

    public func load() -> (settings: AppSettings, outcome: LoadOutcome) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return (.default, .noFileYet)
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let settings = try SettingsStore.decoder.decode(AppSettings.self, from: data)
            return (migrate(settings), .loaded)
        } catch {
            let timestamp = ISO8601DateFormatter().string(from: Date())
                .replacingOccurrences(of: ":", with: "-")
            let moved = directory.appendingPathComponent("settings-unreadable-\(timestamp).json")
            try? FileManager.default.moveItem(at: fileURL, to: moved)
            return (.default, .recoveredFromCorruptFile(movedTo: moved))
        }
    }

    /// Bring an older file forward. There is only one schema so far; the hook exists
    /// so that the first real migration does not have to invent the mechanism.
    private func migrate(_ settings: AppSettings) -> AppSettings {
        var result = settings
        if result.schemaVersion < AppSettings.currentSchemaVersion {
            result.schemaVersion = AppSettings.currentSchemaVersion
        }
        return result
    }

    // MARK: - Preset import and export

    public func exportPreset(_ preset: Preset, to url: URL) throws {
        var exported = preset
        exported.isBuiltIn = false
        try SettingsStore.encoder.encode(exported).write(to: url, options: .atomic)
    }

    /// Import a preset from AuraEQ's own JSON format.
    ///
    /// The imported preset always gets a fresh identifier and is marked as the
    /// user's, so importing can never overwrite a built-in or collide with an
    /// existing preset.
    public func importPreset(from url: URL) throws -> Preset {
        let data = try Data(contentsOf: url)
        var preset = try SettingsStore.decoder.decode(Preset.self, from: data)
        preset.id = UUID()
        preset.isBuiltIn = false
        if preset.provenance != .measurementBased { preset.provenance = .user }
        preset.modifiedAt = Date()
        return preset
    }
}

/// The preset list the app works with: the built-ins plus the user's own.
///
/// Built-ins are never stored on disk — they come from code, so a future version can
/// correct a preset's values without having to migrate every user's copy of it.
public struct PresetLibrary: Equatable, Sendable {
    public private(set) var userPresets: [Preset]

    public init(userPresets: [Preset] = []) {
        self.userPresets = userPresets
    }

    public var builtInPresets: [Preset] { BuiltInPresets.all }

    public var allPresets: [Preset] { builtInPresets + userPresets }

    public func preset(id: UUID) -> Preset? {
        allPresets.first { $0.id == id }
    }

    /// Presets offered for a device, hiding headphone-specific ones that do not apply.
    public func presets(forModelKey key: String?) -> [Preset] {
        allPresets.filter { $0.headphoneModelKey == nil || $0.headphoneModelKey == key }
    }

    /// A name that does not collide with an existing preset.
    public func uniqueName(basedOn name: String) -> String {
        let existing = Set(allPresets.map(\.name))
        guard existing.contains(name) else { return name }
        var index = 2
        while existing.contains("\(name) \(index)") { index += 1 }
        return "\(name) \(index)"
    }

    // MARK: Mutation
    //
    // Each of these returns a result rather than throwing, because every one of them
    // is driven by a UI action where "you cannot rename a built-in" is a message to
    // show, not an error to propagate.

    public enum MutationError: Error, Equatable, LocalizedError {
        case presetNotFound
        case cannotModifyBuiltIn(String)

        public var errorDescription: String? {
            switch self {
            case .presetNotFound:
                return "That preset no longer exists."
            case .cannotModifyBuiltIn(let name):
                return "\"\(name)\" is a built-in preset. Duplicate it to make changes."
            }
        }
    }

    @discardableResult
    public mutating func add(_ preset: Preset) -> Preset {
        var copy = preset
        copy.isBuiltIn = false
        copy.name = uniqueName(basedOn: copy.name)
        userPresets.append(copy)
        return copy
    }

    /// Presets of one kind, in library order.
    public func presets(withProvenance provenance: PresetProvenance) -> [Preset] {
        allPresets.filter { $0.provenance == provenance }
    }

    /// The preset an edit to `id` should be written to.
    ///
    /// A built-in is never edited in place, and neither is a measurement-based
    /// preset the user imported: changing its numbers would leave a "measured"
    /// label on values nobody measured. Either is duplicated first, and the copy
    /// is the user's own (`.user`). Anything else is returned as it is.
    public mutating func editableTarget(for id: UUID) throws -> (preset: Preset, isNewCopy: Bool) {
        guard let source = preset(id: id) else { throw MutationError.presetNotFound }
        if !source.isBuiltIn && source.provenance != .measurementBased {
            return (source, false)
        }
        var copy = source.duplicated(named: "\(source.name) (edited)")
        // The source's description no longer describes the copy once it changes.
        copy.notes = "Your edit of “\(source.name)”."
        return (add(copy), true)
    }

    @discardableResult
    public mutating func duplicate(id: UUID, named newName: String? = nil) throws -> Preset {
        guard let source = preset(id: id) else { throw MutationError.presetNotFound }
        let copy = source.duplicated(named: newName ?? "\(source.name) Copy")
        return add(copy)
    }

    public mutating func rename(id: UUID, to newName: String) throws {
        guard let index = userPresets.firstIndex(where: { $0.id == id }) else {
            if let builtIn = BuiltInPresets.preset(id: id) {
                throw MutationError.cannotModifyBuiltIn(builtIn.name)
            }
            throw MutationError.presetNotFound
        }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        userPresets[index].name = trimmed
        userPresets[index].modifiedAt = Date()
    }

    public mutating func delete(id: UUID) throws {
        guard let index = userPresets.firstIndex(where: { $0.id == id }) else {
            if let builtIn = BuiltInPresets.preset(id: id) {
                throw MutationError.cannotModifyBuiltIn(builtIn.name)
            }
            throw MutationError.presetNotFound
        }
        userPresets.remove(at: index)
    }

    /// The preset `id` was copied from, if it still exists.
    public func source(of id: UUID) -> Preset? {
        guard let derived = preset(id: id)?.derivedFromID, derived != id else { return nil }
        return preset(id: derived)
    }

    /// Put back the values of the preset this one was copied from. The preset
    /// stays the user's own; only its configuration changes.
    public mutating func revertToSource(id: UUID) throws {
        guard let source = source(of: id) else { throw MutationError.presetNotFound }
        try update(id: id, configuration: EQConfigurationBox(source.configuration))
    }

    public mutating func update(id: UUID, configuration: EQConfigurationBox) throws {
        guard let index = userPresets.firstIndex(where: { $0.id == id }) else {
            if let builtIn = BuiltInPresets.preset(id: id) {
                throw MutationError.cannotModifyBuiltIn(builtIn.name)
            }
            throw MutationError.presetNotFound
        }
        userPresets[index].configuration = configuration.value
        userPresets[index].modifiedAt = Date()
    }
}

/// A thin wrapper so `update(id:configuration:)` reads clearly at the call site and
/// does not need to import the DSP module's type into every caller's signature.
public struct EQConfigurationBox: Sendable {
    public let value: EQConfiguration
    public init(_ value: EQConfiguration) { self.value = value }
}
