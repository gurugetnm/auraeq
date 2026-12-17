import Testing
import Foundation
@testable import AuraEQCore
@testable import AuraEQDSP

struct EQComposerTests {

    @Test("A listening preset plus the correction layer applies both, correction first")
    func combinesCorrectionWithListeningPreset() {
        let hipHop = BuiltInPresets.preset(id: BuiltInPresets.Identifier.hipHop)!
        let result = EQComposer.compose(EQComposer.Input(
            preset: hipHop,
            correction: BuiltInCorrections.sonyWH1000XM5,
            applyCorrection: true
        ))
        #expect(result.correctionSuppressed == false)
        #expect(result.configuration.parametricFilters.count == 10)
        #expect(result.configuration.graphicGainsDB == hipHop.configuration.graphicGainsDB)
        // Correction filters are at the front of the chain.
        #expect(result.configuration.parametricFilters[0].frequency == 105)
    }

    @Test("Selecting a measurement-based preset suppresses the separate correction layer")
    func doesNotStackTwoCorrections() {
        // The failure this prevents: XM5 Reference selected with the correction layer
        // also on would apply the measured correction twice, roughly doubling every
        // cut and boost. The user would hear something badly wrong and have no way
        // to tell why.
        let reference = BuiltInPresets.preset(id: BuiltInPresets.Identifier.xm5Reference)!
        let result = EQComposer.compose(EQComposer.Input(
            preset: reference,
            correction: BuiltInCorrections.sonyWH1000XM5,
            applyCorrection: true
        ))
        #expect(result.correctionSuppressed)
        #expect(result.correctionSuppressionReason != nil)
        #expect(result.configuration.parametricFilters.count == 10,
                "the preset's own filters, not twenty")

        // And the response must equal the single correction, not twice it.
        for frequency in [72.0, 162.0, 1_069.0, 10_000.0] {
            let composed = FrequencyResponse.magnitudeDB(
                specs: result.configuration.allFilterSpecs(),
                atFrequency: frequency, sampleRate: 48_000)
            let single = FrequencyResponse.magnitudeDB(
                specs: BuiltInCorrections.sonyWH1000XM5.filters,
                atFrequency: frequency, sampleRate: 48_000)
            #expect(abs(composed - single) < 1e-9, Comment(rawValue: "\(frequency) Hz"))
        }
    }

    @Test("Correction strength scales the correction's gains and nothing else")
    func correctionStrengthScales() {
        let flat = BuiltInPresets.preset(id: BuiltInPresets.Identifier.flat)!
        for strength in [0.0, 0.25, 0.5, 1.0] {
            let result = EQComposer.compose(EQComposer.Input(
                preset: flat,
                correction: BuiltInCorrections.sonyWH1000XM5,
                applyCorrection: true,
                correctionStrength: strength
            ))
            for (index, filter) in result.configuration.parametricFilters.enumerated() {
                let original = BuiltInCorrections.sonyWH1000XM5.filters[index]
                #expect(abs(filter.gainDB - original.gainDB * strength) < 1e-9)
                // Frequency and Q are untouched: only the depth changes.
                #expect(filter.frequency == original.frequency)
                #expect(filter.q == original.q)
            }
        }
    }

    @Test("Correction strength is clamped to a sensible range")
    func correctionStrengthIsClamped() {
        let correction = BuiltInCorrections.sonyWH1000XM5
        #expect(correction.scaled(by: 5.0) == correction.scaled(by: 1.0))
        #expect(correction.scaled(by: -2.0).allSatisfy { $0.gainDB == 0 })
    }

    @Test("No correction layer when the headphone is not recognised")
    func noCorrectionWithoutAMatch() {
        let hipHop = BuiltInPresets.preset(id: BuiltInPresets.Identifier.hipHop)!
        let result = EQComposer.compose(EQComposer.Input(
            preset: hipHop, correction: nil, applyCorrection: true))
        #expect(result.configuration.parametricFilters.isEmpty)
        #expect(result.correctionSuppressed == false)
    }

    @Test("The master switch and preamp mode come from the input, not the preset")
    func inputOverridesPresetFlags() {
        let deepBass = BuiltInPresets.preset(id: BuiltInPresets.Identifier.deepBass)!
        let off = EQComposer.compose(EQComposer.Input(preset: deepBass, masterEnabled: false))
        #expect(off.configuration.isEnabled == false)

        let manual = EQComposer.compose(EQComposer.Input(
            preset: deepBass, automaticPreamp: false, manualPreampDB: -3))
        #expect(manual.configuration.preampMode == .manual)
        #expect(PreampCalculator.effectivePreampDB(
            for: manual.configuration, sampleRate: 48_000) == -3)
    }

    @Test("With maximum headroom, a composed configuration with the correction layer cannot clip",
          arguments: [false, true])
    func composedConfigurationStaysSafe(matchVolume: Bool) {
        // Maximum headroom: the curve itself never exceeds 0 dB. Volume matched:
        // it may, by at most the limiter depth, and the limiter takes the rest
        // (kernel tests prove no sample passes its threshold).
        let ceiling = matchVolume ? PreampCalculator.maximumLimiterDepthDB + 0.01 : 0.01
        for identifier in BuiltInPresets.all.map(\.id) {
            let preset = BuiltInPresets.preset(id: identifier)!
            let result = EQComposer.compose(EQComposer.Input(
                preset: preset,
                correction: BuiltInCorrections.sonyWH1000XM5,
                applyCorrection: true,
                automaticPreamp: true,
                matchVolume: matchVolume
            ))
            let curve = FrequencyResponse.curveDB(
                configuration: result.configuration,
                frequencies: FrequencyResponse.logSpacedFrequencies(count: 512),
                sampleRate: 48_000)
            #expect((curve.max() ?? 0) <= ceiling,
                    Comment(rawValue: "\(preset.name) peaks at \(curve.max() ?? 0) dB"))
        }
    }
}

struct SettingsPersistenceTests {

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("auraeq-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Settings round-trip through disk unchanged")
    func roundTrip() throws {
        let directory = SettingsPersistenceTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)

        var settings = AppSettings.default
        settings.launchAtLogin = true
        settings.eqEnabled = false
        settings.selectedPresetID = BuiltInPresets.Identifier.sinhalaMusic
        settings.audioCapturePermissionConfirmed = true
        settings.deviceProfiles["uid-xm5"] = DeviceProfile(
            deviceUID: "uid-xm5",
            deviceName: "WH-1000XM5",
            presetID: BuiltInPresets.Identifier.xm5Reference,
            applyHeadphoneCorrection: true,
            correctionStrength: 0.8
        )
        settings.userPresets = [
            BuiltInPresets.preset(id: BuiltInPresets.Identifier.hipHop)!.duplicated(named: "My Rap"),
        ]

        try store.save(settings)
        let (loaded, outcome) = store.load()
        #expect(outcome == .loaded)
        #expect(loaded.launchAtLogin)
        #expect(loaded.eqEnabled == false)
        #expect(loaded.selectedPresetID == BuiltInPresets.Identifier.sinhalaMusic)
        #expect(loaded.audioCapturePermissionConfirmed)
        #expect(loaded.deviceProfiles["uid-xm5"]?.correctionStrength == 0.8)
        #expect(loaded.userPresets.count == 1)
        #expect(loaded.userPresets[0].name == "My Rap")
        #expect(loaded.userPresets[0].configuration
                == BuiltInPresets.preset(id: BuiltInPresets.Identifier.hipHop)!.configuration)
    }

    @Test("A first run with no settings file starts from defaults")
    func noFileYet() {
        let directory = SettingsPersistenceTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (settings, outcome) = SettingsStore(directory: directory).load()
        #expect(outcome == .noFileYet)
        #expect(settings == AppSettings.default)
    }

    @Test("A corrupt settings file is moved aside, not deleted, and the app still starts")
    func corruptFileIsRecovered() throws {
        let directory = SettingsPersistenceTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{ this is not json".utf8).write(to: store.fileURL)

        let (settings, outcome) = store.load()
        #expect(settings == AppSettings.default)
        guard case .recoveredFromCorruptFile(let movedTo) = outcome else {
            Issue.record("expected recovery, got \(outcome)")
            return
        }
        #expect(FileManager.default.fileExists(atPath: movedTo.path),
                "the unreadable file must be kept for the user")
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    @Test("A settings file missing newer keys decodes field by field instead of failing")
    func partialFileDecodes() throws {
        // What a file written by an older build looks like.
        let directory = SettingsPersistenceTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json = """
        { "schemaVersion": 1, "launchAtLogin": true, "eqEnabled": false }
        """
        try Data(json.utf8).write(to: store.fileURL)

        let (settings, outcome) = store.load()
        #expect(outcome == .loaded)
        #expect(settings.launchAtLogin)
        #expect(settings.eqEnabled == false)
        // Everything absent keeps its default rather than being lost.
        #expect(settings.automaticHeadphoneDetection == AppSettings.default.automaticHeadphoneDetection)
        #expect(settings.usePerDeviceProfiles == AppSettings.default.usePerDeviceProfiles)
        #expect(settings.userPresets.isEmpty)
    }

    @Test("Saving twice leaves one valid file, not a pile of temporaries")
    func saveIsAtomicAndTidy() throws {
        let directory = SettingsPersistenceTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        for index in 0..<5 {
            var settings = AppSettings.default
            settings.launchAtLogin = index % 2 == 0
            try store.save(settings)
        }
        let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(contents.filter { $0.hasSuffix(".tmp") }.isEmpty, Comment(rawValue: "\(contents)"))
        #expect(store.load().outcome == .loaded)
    }

    @Test("A preset exports and imports as its own file")
    func presetExportImport() throws {
        let directory = SettingsPersistenceTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        let url = directory.appendingPathComponent("preset.auraeq.json")

        let source = BuiltInPresets.preset(id: BuiltInPresets.Identifier.xm5Reference)!
        try store.exportPreset(source, to: url)
        let imported = try store.importPreset(from: url)

        #expect(imported.name == source.name)
        #expect(imported.configuration == source.configuration)
        // A fresh identifier and no built-in flag, so an import can never shadow or
        // overwrite a shipped preset.
        #expect(imported.id != source.id)
        #expect(imported.isBuiltIn == false)
        // Provenance survives for a measurement-based preset: relabelling AutoEQ's
        // correction as the user's own would lose where the numbers came from.
        #expect(imported.provenance == .measurementBased)
    }
}

struct PresetLibraryTests {

    @Test("The library offers built-ins plus the user's own")
    func combinesBuiltInAndUser() {
        var library = PresetLibrary()
        #expect(library.allPresets.count == BuiltInPresets.all.count)
        let added = library.add(Preset(name: "Mine", provenance: .user, configuration: .flat))
        #expect(library.allPresets.count == BuiltInPresets.all.count + 1)
        #expect(library.preset(id: added.id)?.name == "Mine")
    }

    @Test("Adding a preset with a taken name gets a distinct one")
    func namesAreDeduplicated() {
        var library = PresetLibrary()
        let first = library.add(Preset(name: "Hip-Hop", provenance: .user, configuration: .flat))
        #expect(first.name == "Hip-Hop 2")
        let second = library.add(Preset(name: "Hip-Hop", provenance: .user, configuration: .flat))
        #expect(second.name == "Hip-Hop 3")
    }

    @Test("Built-in presets cannot be renamed, deleted or edited in place")
    func builtInsAreProtected() {
        var library = PresetLibrary()
        let builtIn = BuiltInPresets.Identifier.hipHop
        #expect(throws: PresetLibrary.MutationError.self) {
            try library.rename(id: builtIn, to: "Something")
        }
        #expect(throws: PresetLibrary.MutationError.self) {
            try library.delete(id: builtIn)
        }
        #expect(throws: PresetLibrary.MutationError.self) {
            try library.update(id: builtIn, configuration: EQConfigurationBox(.flat))
        }
        // The built-in is untouched.
        #expect(library.preset(id: builtIn)?.name == "Hip-Hop")
    }

    @Test("A user preset can be renamed, edited, duplicated and deleted")
    func userPresetLifecycle() throws {
        var library = PresetLibrary()
        let created = library.add(Preset(name: "Scratch", provenance: .user, configuration: .flat))

        try library.rename(id: created.id, to: "Renamed")
        #expect(library.preset(id: created.id)?.name == "Renamed")

        let edited = EQConfiguration(graphicGainsDB: [3, 2, 1, 0, 0, 0, 0, 0, 0, 0])
        try library.update(id: created.id, configuration: EQConfigurationBox(edited))
        #expect(library.preset(id: created.id)?.configuration == edited)

        let copy = try library.duplicate(id: created.id)
        #expect(copy.configuration == edited)
        #expect(copy.id != created.id)

        try library.delete(id: created.id)
        #expect(library.preset(id: created.id) == nil)
        #expect(library.preset(id: copy.id) != nil)
    }

    @Test("Duplicating a built-in is allowed and yields an editable copy")
    func duplicatingBuiltInWorks() throws {
        var library = PresetLibrary()
        let copy = try library.duplicate(id: BuiltInPresets.Identifier.xm5Reference)
        #expect(copy.isBuiltIn == false)
        try library.rename(id: copy.id, to: "XM5 Tweaked")
        #expect(library.preset(id: copy.id)?.name == "XM5 Tweaked")
    }

    @Test("Renaming or deleting something that does not exist is reported")
    func missingPreset() {
        var library = PresetLibrary()
        #expect(throws: PresetLibrary.MutationError.presetNotFound) {
            try library.rename(id: UUID(), to: "x")
        }
        #expect(throws: PresetLibrary.MutationError.presetNotFound) {
            try library.delete(id: UUID())
        }
    }

    @Test("Whitespace-only renames are ignored rather than producing a nameless preset")
    func rejectsBlankNames() throws {
        var library = PresetLibrary()
        let created = library.add(Preset(name: "Keep", provenance: .user, configuration: .flat))
        try library.rename(id: created.id, to: "   ")
        #expect(library.preset(id: created.id)?.name == "Keep")
    }
}

struct PreampModeCompositionTests {
    @Test("The automatic preamp is volume-matched by default, maximum headroom on request, manual when off")
    func preampModes() {
        let preset = BuiltInPresets.preset(id: BuiltInPresets.Identifier.deepBass)!
        #expect(EQComposer.compose(.init(preset: preset)).configuration.preampMode == .volumeMatched)
        #expect(EQComposer.compose(.init(preset: preset, matchVolume: false)).configuration.preampMode == .automatic)
        #expect(EQComposer.compose(.init(preset: preset, automaticPreamp: false)).configuration.preampMode == .manual)
    }

    @Test("Settings written before volume matching existed decode with it on")
    func olderSettingsDefaultToVolumeMatch() throws {
        let old = #"{"schemaVersion":1,"automaticPreamp":true}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(settings.matchPresetVolume)
    }
}
