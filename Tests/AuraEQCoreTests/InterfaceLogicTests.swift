import Testing
import Foundation
@testable import AuraEQCore
import AuraEQDSP

struct ABComparisonTests {
    let p1 = UUID(), p2 = UUID(), p3 = UUID()

    @Test("The active slot follows the selected preset")
    func activeSlotFollowsSelection() {
        var ab = ABComparison()
        ab.noteSelection(p1)
        #expect(ab.slotA == p1)
        #expect(ab.slotB == nil)
        #expect(!ab.isComparing)
    }

    @Test("Switching to an empty slot keeps the current preset and arms the slot")
    func emptySlotTakesCurrent() {
        var ab = ABComparison()
        ab.noteSelection(p1)
        let target = ab.activate(.b, currentPresetID: p1, exists: { _ in true })
        #expect(target == nil)
        #expect(ab.active == .b)
        #expect(ab.slotB == p1)
    }

    @Test("A then B then flip back selects each slot's own preset")
    func flipsBetweenSlots() {
        var ab = ABComparison()
        ab.noteSelection(p1)
        _ = ab.activate(.b, currentPresetID: p1, exists: { _ in true })
        ab.noteSelection(p2)
        #expect(ab.isComparing)
        let back = ab.toggle(currentPresetID: p2, exists: { _ in true })
        #expect(back == p1)
        #expect(ab.active == .a)
        let forward = ab.toggle(currentPresetID: p1, exists: { _ in true })
        #expect(forward == p2)
    }

    @Test("A deleted preset in a slot is replaced by the current one, not selected")
    func deletedPresetIsNotSelected() {
        var ab = ABComparison(slotA: p1, slotB: p3, active: .a)
        let target = ab.activate(.b, currentPresetID: p1, exists: { $0 != p3 })
        #expect(target == nil)
        #expect(ab.slotB == p1)
    }
}

struct ResponseScaleTests {
    @Test("20 Hz and 20 kHz sit on the edges; 632 Hz in the middle")
    func frequencyEdges() {
        let scale = ResponseScale(width: 1_000, height: 300)
        #expect(abs(scale.x(forFrequency: 20)) < 1e-9)
        #expect(abs(scale.x(forFrequency: 20_000) - 1_000) < 1e-9)
        #expect(abs(scale.x(forFrequency: sqrt(20 * 20_000)) - 500) < 1e-6)
    }

    @Test("Frequency and gain survive a round trip through points")
    func roundTrip() {
        let scale = ResponseScale(width: 731, height: 263, decibelRange: 15)
        for frequency in [31.0, 125, 1_000, 4_321, 16_000] {
            let back = scale.frequency(forX: scale.x(forFrequency: frequency))
            #expect(abs(back - frequency) / frequency < 1e-9)
        }
        for gain in [-15.0, -6.5, 0, 3.2, 15] {
            #expect(abs(scale.decibels(forY: scale.y(forDecibels: gain)) - gain) < 1e-9)
        }
    }

    @Test("Values outside the visible span are pinned to its edges")
    func clamps() {
        let scale = ResponseScale(width: 100, height: 100, decibelRange: 12)
        #expect(scale.y(forDecibels: 40) == 0)
        #expect(scale.y(forDecibels: -40) == 100)
        #expect(scale.decibels(forY: -50) == 12)
        #expect(abs(scale.frequency(forX: 500) - 20_000) < 1e-6)
    }

    @Test("Grid lines are symmetric and include 0 dB")
    func grid() {
        #expect(ResponseScale(width: 1, height: 1, decibelRange: 15).gridDecibels == [-12, -6, 0, 6, 12])
        #expect(ResponseScale(width: 1, height: 1, decibelRange: 12).gridDecibels == [-12, -9, -6, -3, 0, 3, 6, 9, 12])
    }

    @Test("Frequency labels")
    func labels() {
        #expect(ResponseScale.frequencyLabel(31) == "31")
        #expect(ResponseScale.frequencyLabel(1_000) == "1k")
        #expect(ResponseScale.frequencyLabel(2_500) == "2.5k")
        #expect(ResponseScale.frequencyLabel(16_000) == "16k")
    }
}

struct GainAdjustmentTests {
    @Test("Steps round to a tenth of a dB and stop at the range")
    func steps() {
        #expect(GainAdjustment.adjusted(0, by: 0.5) == 0.5)
        #expect(GainAdjustment.adjusted(11.8, by: 0.5) == 12)
        #expect(GainAdjustment.adjusted(-11.95, by: -0.1) == -12)
        #expect(GainAdjustment.adjusted(0.04, by: -0.1) == -0.1)
        #expect(GainAdjustment.adjusted(0.1, by: -0.1).sign == .plus)
        #expect(GainAdjustment.clampedAndRounded(.nan) == 0)
    }

    @Test("A drag the full height spans the whole range; a fine drag a tenth of it")
    func drags() {
        #expect(GainAdjustment.dragged(from: -12, deltaY: -150, height: 150, fine: false) == 12)
        #expect(GainAdjustment.dragged(from: 0, deltaY: -150, height: 150, fine: true) == 2.4)
        #expect(GainAdjustment.dragged(from: 0, deltaY: 75, height: 150, fine: false) == -12)
    }
}

struct EngineStatusTests {
    @Test("The equaliser stays locked until capture is confirmed, whatever the engine says")
    func lockedUntilConfirmed() {
        let status = EngineStatus.resolve(.init(captureConfirmed: false, engine: .running))
        #expect(status.kind == .needsPermission)
        #expect(!status.isEqualizerUnlocked)
        let checking = EngineStatus.resolve(.init(captureConfirmed: false, captureCheckInProgress: true))
        #expect(checking.kind == .verifyingCapture)
        #expect(!checking.isEqualizerUnlocked)
    }

    @Test("Blocked capture relocks a previously confirmed Mac")
    func blockedRelocks() {
        let status = EngineStatus.resolve(.init(captureConfirmed: true, captureBlocked: true))
        #expect(status.kind == .captureBlocked)
        #expect(!status.isEqualizerUnlocked)
        #expect(status.tone == .warning)
    }

    @Test("Engine states map to what the user is told")
    func mapping() {
        func kind(_ engine: EngineCondition, _ activity: EngineActivityCondition = .processing,
                  device: Bool = true) -> EngineStatus.Kind {
            EngineStatus.resolve(.init(captureConfirmed: true, hasOutputDevice: device,
                                       engine: engine, activity: activity)).kind
        }
        #expect(kind(.running) == .equalizing)
        #expect(kind(.running, .waitingForAudio) == .standby)
        #expect(kind(.bypassed) == .bypassed)
        #expect(kind(.bypassed, .waitingForAudio) == .bypassed)
        #expect(kind(.running, .recovering) == .recovering)
        #expect(kind(.running, .resuming) == .standby)
        #expect(kind(.running, .suspending) == .standby)
        #expect(kind(.failed("x")) == .failed("x"))
        #expect(kind(.starting) == .starting)
        #expect(kind(.stopped) == .stopped)
        #expect(kind(.running, device: false) == .noOutputDevice)
    }

    @Test("Only real processing is shown in the accent tone; failure is an error")
    func tones() {
        #expect(EngineStatus.resolve(.init(captureConfirmed: true)).tone == .active)
        #expect(EngineStatus.resolve(.init(captureConfirmed: true, engine: .bypassed)).tone == .neutral)
        #expect(EngineStatus.resolve(.init(captureConfirmed: true, engine: .failed("x"))).tone == .error)
    }
}

struct OutputTransitionTests {
    let xm5 = AudioDeviceDescriptor(uid: "bt-1", name: "WH-1000XM5", transport: .bluetooth)
    let speakers = AudioDeviceDescriptor(uid: "builtin", name: "MacBook Pro Speakers", transport: .builtIn)
    let usb = AudioDeviceDescriptor(uid: "usb-1", name: "USB DAC", transport: .usb)

    @Test("A Bluetooth output that leaves the device list is a disconnection")
    func bluetoothGone() {
        let t = OutputTransition.classify(previous: xm5, current: speakers, available: [speakers])
        #expect(t == .bluetoothDisconnected(name: "WH-1000XM5", fallback: "MacBook Pro Speakers"))
    }

    @Test("A Bluetooth output that is still listed was only switched away from")
    func bluetoothStillThere() {
        let t = OutputTransition.classify(previous: xm5, current: speakers, available: [speakers, xm5])
        #expect(t == .switched(from: "WH-1000XM5", to: "MacBook Pro Speakers"))
    }

    @Test("A wired device leaving is a switch, never a Bluetooth claim")
    func wiredGone() {
        let t = OutputTransition.classify(previous: usb, current: speakers, available: [speakers])
        #expect(t == .switched(from: "USB DAC", to: "MacBook Pro Speakers"))
    }

    @Test("Same device, first device, and no device at all")
    func edges() {
        #expect(OutputTransition.classify(previous: xm5, current: xm5, available: [xm5]) == .none)
        #expect(OutputTransition.classify(previous: nil, current: xm5, available: [xm5]) == .connected(name: "WH-1000XM5"))
        #expect(OutputTransition.classify(previous: xm5, current: nil, available: []) == .allOutputsLost(previous: "WH-1000XM5"))
        #expect(OutputTransition.none.message == nil)
    }
}

struct PresetEditingRuleTests {
    @Test("Editing a built-in writes to a new user copy and leaves the original alone")
    func builtInIsCopied() throws {
        var library = PresetLibrary()
        let original = try #require(BuiltInPresets.preset(id: BuiltInPresets.Identifier.xm5Reference))
        let target = try library.editableTarget(for: original.id)
        #expect(target.isNewCopy)
        #expect(target.preset.provenance == .user)
        #expect(!target.preset.isBuiltIn)
        #expect(target.preset.id != original.id)
        #expect(target.preset.notes == "Your edit of “XM5 Reference”.")
        #expect(BuiltInPresets.preset(id: original.id)?.configuration == original.configuration)
        #expect(BuiltInPresets.preset(id: original.id)?.provenance == .measurementBased)
    }

    @Test("An imported measurement-based preset is copied, so its measured values keep their label")
    func importedMeasurementIsCopied() throws {
        var library = PresetLibrary()
        let filters = [FilterSpec(type: .peaking, frequency: 100, gainDB: -3, q: 1)]
        let imported = library.add(Preset(
            name: "Imported", provenance: .measurementBased,
            configuration: EQConfiguration(parametricFilters: filters)))
        let target = try library.editableTarget(for: imported.id)
        #expect(target.isNewCopy)
        #expect(target.preset.provenance == .user)
        #expect(library.preset(id: imported.id)?.provenance == .measurementBased)
        #expect(library.preset(id: imported.id)?.configuration.parametricFilters == filters)
    }

    @Test("The user's own preset is edited in place")
    func userPresetInPlace() throws {
        var library = PresetLibrary()
        let mine = library.add(Preset(name: "Mine", provenance: .user, configuration: .flat))
        let target = try library.editableTarget(for: mine.id)
        #expect(!target.isNewCopy)
        #expect(target.preset.id == mine.id)
        #expect(library.userPresets.count == 1)
    }

    @Test("Presets group by provenance")
    func grouping() {
        var library = PresetLibrary()
        library.add(Preset(name: "Mine", provenance: .user, configuration: .flat))
        let measured = library.presets(withProvenance: .measurementBased)
        #expect(measured.allSatisfy { $0.provenance == .measurementBased })
        #expect(library.presets(withProvenance: .user).contains { $0.name == "Mine" })
        let total = PresetProvenance.allCases.map { library.presets(withProvenance: $0).count }.reduce(0, +)
        #expect(total == library.allPresets.count)
    }
}

struct InterfaceSettingsTests {
    @Test("An older settings file without the new fields decodes to the defaults")
    func olderFileDecodes() throws {
        let json = #"{"schemaVersion":1,"eqEnabled":false}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.appearance == .system)
        #expect(settings.manualPreampDB == 0)
        #expect(settings.eqEnabled == false)
    }

    @Test("Appearance and manual preamp round-trip, and an out-of-range preamp is clamped")
    func roundTrip() throws {
        var settings = AppSettings()
        settings.appearance = .dark
        settings.manualPreampDB = -4.5
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.appearance == .dark)
        #expect(decoded.manualPreampDB == -4.5)

        let wild = #"{"manualPreampDB":99,"appearance":"sepia"}"#.data(using: .utf8)!
        let clamped = try JSONDecoder().decode(AppSettings.self, from: wild)
        #expect(clamped.manualPreampDB == EQConfiguration.preampRange.upperBound)
        #expect(clamped.appearance == .system)
    }
}

struct PresetRevertTests {
    @Test("An edited copy can be put back to the values of the preset it came from")
    func revertsToSource() throws {
        var library = PresetLibrary()
        let target = try library.editableTarget(for: BuiltInPresets.Identifier.deepBass)
        #expect(target.preset.derivedFromID == BuiltInPresets.Identifier.deepBass)
        var edited = target.preset.configuration
        edited.graphicGainsDB[0] = -9
        try library.update(id: target.preset.id, configuration: EQConfigurationBox(edited))
        try library.revertToSource(id: target.preset.id)
        let reverted = try #require(library.preset(id: target.preset.id))
        #expect(reverted.configuration == BuiltInPresets.preset(id: BuiltInPresets.Identifier.deepBass)?.configuration)
        #expect(reverted.provenance == .user)
    }

    @Test("A preset with no surviving source cannot be reverted")
    func noSource() throws {
        var library = PresetLibrary()
        let mine = library.add(Preset(name: "Mine", provenance: .user, configuration: .flat))
        #expect(library.source(of: mine.id) == nil)
        #expect(throws: PresetLibrary.MutationError.presetNotFound) { try library.revertToSource(id: mine.id) }
    }

    @Test("A preset file written before derivedFromID existed still decodes")
    func olderPresetDecodes() throws {
        let preset = Preset(name: "Old", provenance: .user, configuration: .flat)
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(preset)) as! [String: Any]
        object.removeValue(forKey: "derivedFromID")
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(Preset.self, from: data)
        #expect(decoded.derivedFromID == nil)
        #expect(decoded.name == "Old")
    }
}
