import Foundation
import SwiftUI
import Combine
import AuraEQDSP
import AuraEQCore
import AuraEQAudio

/// The app's single source of truth, and the only place that talks to the engine.
///
/// Views read from here and call methods on here; nothing in the view layer
/// touches Core Audio or the settings file. Keeping that boundary means the UI
/// cannot accidentally do HAL work on the main thread, which is the one thing that
/// deadlocks this design.
///
/// `ObservableObject` rather than `@Observable`: the newer macro needs `@State` to
/// own the object in a view, and `@State` is a macro whose compiler plugin ships
/// only with Xcode. This machine has the Command Line Tools alone, so the project
/// uses the `ObservableObject` / `@StateObject` idiom, which is plain property
/// wrappers and compiles everywhere. See docs/ARCHITECTURE.md, ADR 6.
@MainActor
final class AppModel: ObservableObject {

    static let shared = AppModel()

    // MARK: Observable state

    @Published var settings: AppSettings
    @Published var library: PresetLibrary
    @Published var engineState: AudioEngine.State = .stopped
    /// Finer lifecycle: waiting for audio (output released), processing, ….
    @Published private(set) var engineActivity: AudioEngine.Activity = .idle
    @Published var deviceState: OutputDeviceState = .none
    @Published var availableDevices: [AudioDeviceDescriptor] = []
    @Published var diagnostics: AudioEngine.Diagnostics?

    /// Set when the engine is running but macOS is not scheduling IO, which is what
    /// a missing System Audio Recording permission looks like.
    @Published var captureBlocked = false
    @Published var captureCheckInProgress = false
    @Published var captureCheckResult: AudioEngine.CaptureCheck?

    /// Non-nil when the selected preset already is a correction, so the separate
    /// correction layer has been switched off. Shown in the UI rather than letting
    /// the toggle appear to do nothing.
    @Published var correctionSuppressionNote: String?

    /// Meter readings live in their own object; see `MeterModel` for why.
    let meters = MeterModel()

    /// The rate the tap is running at. Published only when it changes, rather
    /// than read from `diagnostics`, so views that need it are not redrawn by
    /// every diagnostics refresh.
    @Published private(set) var tapSampleRate: Double?

    /// A message to show the user. Cleared when they dismiss it.
    @Published var alertMessage: String?

    /// Transient interface state that does not belong in settings: which band the
    /// user is currently dragging, so the graph can mark it.
    @Published var highlightedFrequency: Double?

    /// Why AuraEQ changed what it was doing when the output device last changed.
    /// Shown in the window, so an automatic switch is never silent.
    @Published var deviceDecisionReason: String?

    /// What happened when the output device last changed, as a dismissable
    /// notice. Derived from Core Audio's device list only.
    @Published var outputNotice: String?
    private var previousOutputDevice: AudioDeviceDescriptor?
    private var hasHandledFirstDevice = false

    /// Two preset slots for comparing by ear. Not persisted.
    @Published private(set) var abComparison = ABComparison()

    /// Held while the user presses "Hold to bypass". Never saved, and never
    /// changes the master switch or a device profile.
    @Published private(set) var temporaryBypass = false

    /// Debug builds only (the diagnostics default): show a status screen without
    /// changing any real state, for screenshots. It can never unlock the EQ.
    @Published var previewStatusOverride: EngineStatus.Kind?

    private let store = SettingsStore()
    private let engine: AudioEngine

    // MARK: Lifecycle

    private init() {
        let loaded = store.load()
        self.settings = loaded.settings
        self.library = PresetLibrary(userPresets: loaded.settings.userPresets)
        self.engine = AudioEngine(captureConfirmed: loaded.settings.audioCapturePermissionConfirmed)

        if case .recoveredFromCorruptFile(let movedTo) = loaded.outcome {
            alertMessage = "AuraEQ could not read its settings file, so it has started with "
                + "defaults. The old file was kept at \(movedTo.path) in case you want to "
                + "look at it."
        }

        engine.onCaptureBlocked = { [weak self] in
            Task { @MainActor in
                // Shows the permission screen. The confirmation is kept: the
                // audio check re-establishes capture, and a relaunch tries again.
                self?.captureBlocked = true
                self?.debugDiagnostics?.note("capture-blocked", "no IO while audio played")
            }
        }
        engine.onActivityChange = { [weak self] activity in
            // The uptime is taken here, on halQueue, so the logged time is when
            // the transition happened rather than when the main actor got to it.
            let uptime = ProcessInfo.processInfo.systemUptime
            Task { @MainActor in
                self?.engineActivity = activity
                self?.debugDiagnostics?.note("activity", "\(activity.rawValue)@\(uptime)")
            }
        }
        engine.onStateChange = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                self.engineState = state
                // The rate is fixed for the life of a tap, so reading it once per
                // state change keeps it current without polling.
                self.refreshDiagnostics()
            }
        }
        engine.onOutputDeviceChange = { [weak self] device in
            Task { @MainActor in self?.handleOutputDeviceChange(device) }
        }
    }

    /// Opt-in instrumentation; nil unless its defaults key is set. See
    /// `DebugDiagnostics`.
    private var debugDiagnostics: DebugDiagnostics?

    private var hasStarted = false

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        if debugDiagnostics == nil {
            debugDiagnostics = DebugDiagnostics(model: self, engine: engine)
        }
        applyAppearance()
        refreshDevices()
        engine.beginObservingDeviceChanges()
        if !settings.restorePreviousPreset {
            settings.selectedPresetID = BuiltInPresets.Identifier.flat
        }
        abComparison.noteSelection(selectedPreset.id)
        applyConfiguration()
        engine.setIdlePolicy(settings.outputIdlePolicy)
        if settings.audioCapturePermissionConfirmed {
            startEngine()
        }
    }

    /// Push the multipoint / idle-release settings to the engine and save them.
    func applyIdlePolicy() {
        engine.setIdlePolicy(settings.outputIdlePolicy)
        persist()
    }

    func shutDown() {
        persist()
        // Synchronous so the tap is destroyed before the process exits. The tap's
        // mutedWhenTapped behaviour would restore audio anyway; this just makes it
        // immediate rather than leaving it to the HAL to notice.
        let done = DispatchSemaphore(value: 0)
        engine.stop { done.signal() }
        _ = done.wait(timeout: .now() + 2)
    }

    // MARK: Presets and configuration

    var selectedPreset: Preset {
        library.preset(id: settings.selectedPresetID ?? BuiltInPresets.Identifier.flat)
            ?? BuiltInPresets.preset(id: BuiltInPresets.Identifier.flat)!
    }

    var offeredPresets: [Preset] {
        library.presets(forModelKey: deviceState.recognisedModelKey)
    }

    var activeCorrection: HeadphoneCorrection? {
        guard let key = deviceState.recognisedModelKey else { return nil }
        return BuiltInCorrections.correction(forModelKey: key)
    }

    var currentDeviceProfile: DeviceProfile? {
        guard let uid = deviceState.device?.uid else { return nil }
        return settings.deviceProfiles[uid]
    }

    var appliesCorrection: Bool {
        currentDeviceProfile?.applyHeadphoneCorrection ?? false
    }

    var correctionStrength: Double {
        currentDeviceProfile?.correctionStrength ?? 1.0
    }

    /// The configuration the engine is running, rebuilt from the current state.
    var composedConfiguration: EQConfiguration {
        composed().configuration
    }

    private func composed() -> EQComposer.Result {
        EQComposer.compose(EQComposer.Input(
            preset: selectedPreset,
            correction: activeCorrection,
            applyCorrection: appliesCorrection,
            correctionStrength: correctionStrength,
            masterEnabled: settings.eqEnabled && !temporaryBypass,
            automaticPreamp: settings.automaticPreamp,
            matchVolume: settings.matchPresetVolume,
            manualPreampDB: settings.manualPreampDB
        ))
    }

    /// The preamp used when the automatic preamp is off. Persisted.
    var manualPreampDB: Double {
        get { settings.manualPreampDB }
        set {
            settings.manualPreampDB = min(max(newValue, EQConfiguration.preampRange.lowerBound),
                                          EQConfiguration.preampRange.upperBound)
        }
    }

    var effectivePreampDB: Double {
        PreampCalculator.effectivePreampDB(
            for: composedConfiguration,
            sampleRate: tapSampleRate ?? 48_000
        )
    }

    func applyConfiguration() {
        let result = composed()
        correctionSuppressionNote = result.correctionSuppressed
            ? result.correctionSuppressionReason
            : nil
        engine.apply(result.configuration)
        persistSoon()
    }

    /// Save shortly after the last change rather than on every one. A drag on a
    /// band or a graph point changes the configuration many times a second; the
    /// engine takes every change (it ramps), the disk only the last.
    private var pendingSave: DispatchWorkItem?

    func persistSoon() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.persist() }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func select(presetID: UUID) {
        settings.selectedPresetID = presetID
        abComparison.noteSelection(presetID)
        if settings.usePerDeviceProfiles, let uid = deviceState.device?.uid {
            var profile = settings.deviceProfiles[uid]
                ?? DeviceProfile(deviceUID: uid, deviceName: deviceState.displayName)
            profile.presetID = presetID
            settings.deviceProfiles[uid] = profile
        }
        applyConfiguration()
    }

    func setEQEnabled(_ enabled: Bool) {
        settings.eqEnabled = enabled
        applyConfiguration()
    }

    /// Edit the live preset's bands. Built-ins are duplicated first, so moving a
    /// slider on a shipped preset never silently rewrites it.
    func setGraphicGain(bandIndex: Int, to value: Double) {
        guard let target = editableSelectedPreset() else { return }
        var configuration = target.configuration
        var gains = configuration.graphicGainsDB
        guard bandIndex >= 0, bandIndex < gains.count else { return }
        gains[bandIndex] = value
        configuration = EQConfiguration(
            isEnabled: configuration.isEnabled,
            graphicGainsDB: gains,
            parametricFilters: configuration.parametricFilters,
            manualPreampDB: configuration.manualPreampDB,
            preampMode: configuration.preampMode,
            automaticPreampMarginDB: configuration.automaticPreampMarginDB
        )
        try? library.update(id: target.id, configuration: EQConfigurationBox(configuration))
        settings.userPresets = library.userPresets
        applyConfiguration()
    }

    /// The preset an edit goes to. Built-ins and measurement-based presets are
    /// copied to a new user preset first, so their values and their "measured"
    /// label are never changed (`PresetLibrary.editableTarget`).
    private func editableSelectedPreset() -> Preset? {
        guard let target = try? library.editableTarget(for: selectedPreset.id) else { return nil }
        if target.isNewCopy {
            settings.selectedPresetID = target.preset.id
            abComparison.noteSelection(target.preset.id)
        }
        return target.preset
    }

    func updateParametricFilters(_ filters: [FilterSpec]) {
        guard let target = editableSelectedPreset() else { return }
        var configuration = target.configuration
        configuration.parametricFilters = filters
        try? library.update(id: target.id, configuration: EQConfigurationBox(configuration))
        settings.userPresets = library.userPresets
        applyConfiguration()
    }

    /// Set all ten bands to 0 dB.
    func resetGraphicBands() {
        guard selectedPreset.configuration.graphicGainsDB.contains(where: { $0 != 0 }),
              let target = editableSelectedPreset() else { return }
        var configuration = target.configuration
        configuration.graphicGainsDB = GraphicEQBands.flatGains
        try? library.update(id: target.id, configuration: EQConfigurationBox(configuration))
        settings.userPresets = library.userPresets
        applyConfiguration()
    }

    /// Remove every parametric filter from the selected preset.
    func clearParametricFilters() {
        guard !selectedPreset.configuration.parametricFilters.isEmpty else { return }
        updateParametricFilters([])
    }

    /// The preset the selected one was copied from, when it still exists.
    var selectedPresetSource: Preset? {
        library.source(of: selectedPreset.id)
    }

    /// Put the selected (user) preset back to the values it was copied from.
    func revertSelectedPreset() {
        do {
            try library.revertToSource(id: selectedPreset.id)
            settings.userPresets = library.userPresets
            applyConfiguration()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    /// Save the selected preset's own values (never the correction layer, which
    /// would then be applied twice) as a new user preset, and select it.
    func saveSelectedPresetAs(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let copy = try? library.duplicate(id: selectedPreset.id, named: library.uniqueName(basedOn: trimmed))
        else { return }
        settings.userPresets = library.userPresets
        select(presetID: copy.id)
    }

    func duplicatePreset(id: UUID) {
        guard let copy = try? library.duplicate(id: id) else { return }
        settings.userPresets = library.userPresets
        select(presetID: copy.id)
    }

    func renamePreset(id: UUID, to name: String) {
        do {
            try library.rename(id: id, to: name)
            settings.userPresets = library.userPresets
            persist()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func deletePreset(id: UUID) {
        do {
            try library.delete(id: id)
            settings.userPresets = library.userPresets
            for (uid, profile) in settings.deviceProfiles where profile.presetID == id {
                settings.deviceProfiles[uid]?.presetID = nil
            }
            if settings.selectedPresetID == id {
                settings.selectedPresetID = BuiltInPresets.Identifier.flat
            }
            applyConfiguration()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func exportPreset(id: UUID, to url: URL) {
        if id == selectedPreset.id { exportSelectedPreset(to: url); return }
        guard let preset = library.preset(id: id) else { return }
        do {
            if url.pathExtension.lowercased() == "txt" {
                let configuration = preset.configuration
                let text = AutoEQExporter.parametricText(
                    preampDB: PreampCalculator.effectivePreampDB(
                        for: configuration, sampleRate: tapSampleRate ?? 48_000),
                    filters: configuration.allFilterSpecs())
                try text.write(to: url, atomically: true, encoding: .utf8)
            } else {
                try store.exportPreset(preset, to: url)
            }
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    /// Whether a preset applies to the current output. Headphone-specific presets
    /// are offered only for that headphone, as in the preset menu.
    func isOffered(_ preset: Preset) -> Bool {
        preset.headphoneModelKey == nil || preset.headphoneModelKey == deviceState.recognisedModelKey
    }

    // MARK: A/B and bypass

    func activateABSlot(_ slot: ABComparison.Slot) {
        let target = abComparison.activate(slot, currentPresetID: selectedPreset.id,
                                           exists: { [library] in library.preset(id: $0) != nil })
        if let target { select(presetID: target) }
    }

    func toggleAB() {
        activateABSlot(abComparison.active.other)
    }

    func setTemporaryBypass(_ bypassed: Bool) {
        guard temporaryBypass != bypassed else { return }
        temporaryBypass = bypassed
        engine.apply(composed().configuration)
    }

    // MARK: Appearance

    func setAppearance(_ appearance: AppearancePreference) {
        settings.appearance = appearance
        applyAppearance()
        persist()
    }

    func applyAppearance() {
        switch settings.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Device profiles

    /// Remember `presetID` for a device, applied the next time it becomes the
    /// output. For the current device it is applied now.
    func setProfilePreset(deviceUID: String, deviceName: String, presetID: UUID?) {
        var profile = settings.deviceProfiles[deviceUID]
            ?? DeviceProfile(deviceUID: deviceUID, deviceName: deviceName)
        profile.presetID = presetID
        settings.deviceProfiles[deviceUID] = profile
        if deviceUID == deviceState.device?.uid, let presetID {
            select(presetID: presetID)
        } else {
            persist()
        }
    }

    func forgetProfile(deviceUID: String) {
        settings.deviceProfiles.removeValue(forKey: deviceUID)
        persist()
    }

    func duplicateSelectedPreset() {
        guard let copy = try? library.duplicate(id: selectedPreset.id) else { return }
        settings.userPresets = library.userPresets
        settings.selectedPresetID = copy.id
        applyConfiguration()
    }

    func renameSelectedPreset(to name: String) {
        do {
            try library.rename(id: selectedPreset.id, to: name)
            settings.userPresets = library.userPresets
            persist()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func deleteSelectedPreset() {
        do {
            try library.delete(id: selectedPreset.id)
            settings.userPresets = library.userPresets
            settings.selectedPresetID = BuiltInPresets.Identifier.flat
            applyConfiguration()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func setApplyCorrection(_ apply: Bool) {
        guard let uid = deviceState.device?.uid else { return }
        var profile = settings.deviceProfiles[uid]
            ?? DeviceProfile(deviceUID: uid, deviceName: deviceState.displayName)
        profile.applyHeadphoneCorrection = apply
        settings.deviceProfiles[uid] = profile
        applyConfiguration()
    }

    func setCorrectionStrength(_ strength: Double) {
        guard let uid = deviceState.device?.uid else { return }
        var profile = settings.deviceProfiles[uid]
            ?? DeviceProfile(deviceUID: uid, deviceName: deviceState.displayName)
        profile.correctionStrength = strength
        settings.deviceProfiles[uid] = profile
        applyConfiguration()
    }

    // MARK: Import and export

    func importAutoEQProfile(from url: URL) {
        do {
            let profile = try AutoEQImporter.parse(contentsOf: url)
            let name = url.deletingPathExtension().lastPathComponent
            let preset = Preset(
                name: library.uniqueName(basedOn: name),
                provenance: .measurementBased,
                configuration: EQConfiguration(
                    parametricFilters: profile.filters,
                    manualPreampDB: profile.preampDB,
                    preampMode: settings.automaticPreamp ? .automatic : .manual
                ),
                notes: "Imported from \(url.lastPathComponent). Preamp in the file: "
                    + String(format: "%.1f dB", profile.preampDB)
                    + (profile.skippedLines.isEmpty
                       ? "."
                       : ". \(profile.skippedLines.count) line(s) could not be read and were skipped.")
            )
            let added = library.add(preset)
            settings.userPresets = library.userPresets
            settings.selectedPresetID = added.id
            applyConfiguration()
            if !profile.skippedLines.isEmpty {
                alertMessage = "Imported \(profile.filters.count) filters. "
                    + "\(profile.skippedLines.count) line(s) could not be read:\n"
                    + profile.skippedLines.prefix(5).joined(separator: "\n")
            }
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func exportSelectedPreset(to url: URL) {
        do {
            if url.pathExtension.lowercased() == "txt" {
                let text = AutoEQExporter.parametricText(
                    preampDB: effectivePreampDB,
                    filters: composedConfiguration.allFilterSpecs()
                )
                try text.write(to: url, atomically: true, encoding: .utf8)
            } else {
                try store.exportPreset(selectedPreset, to: url)
            }
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func importPresetFile(from url: URL) {
        do {
            let preset = try store.importPreset(from: url)
            let added = library.add(preset)
            settings.userPresets = library.userPresets
            settings.selectedPresetID = added.id
            applyConfiguration()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func exportSettings(to url: URL) {
        do {
            settings.userPresets = library.userPresets
            let data = try JSONEncoder.auraEQ.encode(settings)
            try data.write(to: url, options: .atomic)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func importSettings(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let imported = try JSONDecoder.auraEQ.decode(AppSettings.self, from: data)
            settings = imported
            library = PresetLibrary(userPresets: imported.userPresets)
            applyConfiguration()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    // MARK: Engine

    func startEngine() {
        engine.start { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                if case .failure(let failure) = result {
                    self.alertMessage = failure.localizedDescription
                    return
                }
                // The engine starts in an unmuted standby and engages the mute on
                // its own when IO begins. No IO in time is only a problem if audio
                // is playing on the device: with nothing playing there is no IO
                // either (measured 2026-12-17), and treating that as a refused
                // permission made every launch into silence drop the
                // confirmation. Standby is harmless, so the engine stays up.
                self.engine.waitForFirstIO { outcome in
                    Task { @MainActor in
                        switch outcome {
                        case .engineNotRunning:
                            return
                        case .started:
                            self.captureBlocked = false
                        case .timedOut:
                            self.engine.isOutputRunningElsewhere { running in
                                Task { @MainActor in self.captureBlocked = running }
                            }
                        }
                    }
                }
            }
        }
    }

    func stopEngine() {
        engine.stop()
    }

    func runCaptureCheck() {
        captureCheckInProgress = true
        captureCheckResult = nil
        engine.verifyCapture(timeout: 10) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.captureCheckInProgress = false
                self.captureCheckResult = result
                switch result {
                case .audioCaptured:
                    self.settings.audioCapturePermissionConfirmed = true
                    self.captureBlocked = false
                    self.persist()
                    self.startEngine()
                case .workingButNothingPlaying, .blockedByPermission, .couldNotStart:
                    self.settings.audioCapturePermissionConfirmed = false
                    self.persist()
                }
            }
        }
    }

    func refreshDiagnostics() {
        engine.diagnostics { [weak self] diagnostics in
            Task { @MainActor in
                guard let self else { return }
                self.diagnostics = diagnostics
                // IO arriving later (playback started after a quiet launch)
                // clears a blocked warning raised while nothing was flowing.
                if self.captureBlocked, diagnostics.renderedFrames > 0 {
                    self.captureBlocked = false
                }
                if self.tapSampleRate != diagnostics.tapSampleRate {
                    self.tapSampleRate = diagnostics.tapSampleRate
                }
            }
        }
    }

    // MARK: Devices

    func refreshDevices() {
        availableDevices = SystemAudioDevices.outputDevices()
        handleOutputDeviceChange(SystemAudioDevices.defaultOutputDescriptor())
    }

    private func handleOutputDeviceChange(_ device: AudioDeviceDescriptor?) {
        let override = device.flatMap { settings.deviceProfiles[$0.uid]?.modelKeyOverride }
        let matched = settings.automaticHeadphoneDetection
            ? device.flatMap { HeadphoneMatcher.modelKey(forDeviceNamed: $0.name) }
            : nil
        deviceState = OutputDeviceState(
            device: device,
            recognisedModelKey: override ?? matched,
            modelWasSetManually: override != nil
        )
        availableDevices = SystemAudioDevices.outputDevices()

        if hasHandledFirstDevice {
            let transition = OutputTransition.classify(
                previous: previousOutputDevice, current: device, available: availableDevices)
            if transition != .none { outputNotice = transition.message }
        }
        previousOutputDevice = device
        hasHandledFirstDevice = true

        guard let device else {
            settings.eqEnabled = false
            applyConfiguration()
            return
        }

        let decision = DeviceActivationPolicy.decide(DeviceActivationPolicy.Input(
            device: device,
            recognisedModelKey: deviceState.recognisedModelKey,
            profile: settings.usePerDeviceProfiles ? settings.deviceProfiles[device.uid] : nil,
            currentPresetID: settings.selectedPresetID,
            currentPresetModelKey: settings.selectedPresetID
                .flatMap { library.preset(id: $0) }?.headphoneModelKey,
            currentPresetExists: settings.selectedPresetID
                .map { library.preset(id: $0) != nil } ?? false,
            eqEnabled: settings.eqEnabled,
            usePerDeviceProfiles: settings.usePerDeviceProfiles,
            bypassOnUnknownDevice: settings.bypassOnUnknownDevice,
            correctionAvailable: activeCorrection != nil
        ))

        if let presetID = decision.presetID, library.preset(id: presetID) != nil {
            settings.selectedPresetID = presetID
        }
        settings.eqEnabled = decision.eqEnabled
        if let apply = decision.applyCorrection {
            var profile = settings.deviceProfiles[device.uid]
                ?? DeviceProfile(deviceUID: device.uid, deviceName: device.name)
            profile.applyHeadphoneCorrection = apply
            settings.deviceProfiles[device.uid] = profile
        }
        deviceDecisionReason = decision.reason

        applyConfiguration()
    }

    func setModelOverride(_ key: String?) {
        guard let uid = deviceState.device?.uid else { return }
        var profile = settings.deviceProfiles[uid]
            ?? DeviceProfile(deviceUID: uid, deviceName: deviceState.displayName)
        profile.modelKeyOverride = key
        settings.deviceProfiles[uid] = profile
        handleOutputDeviceChange(deviceState.device)
    }

    // MARK: Metering

    /// Levels the audio thread last measured. Cheap: reads two scalars.
    func meterLevels() -> (input: LevelReading, output: LevelReading) {
        engine.currentLevels()
    }

    func clipEventCount() -> UInt64 {
        engine.currentClipEventCount()
    }

    /// The output limiter's gain reduction in the last block, in dB (≤ 0).
    func limiterGainReductionDB() -> Double {
        engine.currentLimiterGainReductionDB()
    }

    // MARK: Persistence

    func persist() {
        settings.userPresets = library.userPresets
        do {
            try store.save(settings)
        } catch {
            alertMessage = "AuraEQ could not save its settings: \(error.localizedDescription)"
        }
    }
}

extension JSONEncoder {
    static var auraEQ: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var auraEQ: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
