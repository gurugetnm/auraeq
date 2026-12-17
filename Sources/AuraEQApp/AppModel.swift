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

    private let store = SettingsStore()
    private let engine: AudioEngine
    private var levelTimer: Timer?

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
        refreshDevices()
        engine.beginObservingDeviceChanges()
        if !settings.restorePreviousPreset {
            settings.selectedPresetID = BuiltInPresets.Identifier.flat
        }
        applyConfiguration()
        if settings.audioCapturePermissionConfirmed {
            startEngine()
        }
        startLevelPolling()
    }

    func shutDown() {
        levelTimer?.invalidate()
        levelTimer = nil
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
            masterEnabled: settings.eqEnabled,
            automaticPreamp: settings.automaticPreamp,
            manualPreampDB: manualPreampDB
        ))
    }

    @Published var manualPreampDB: Double = 0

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
        persist()
    }

    func select(presetID: UUID) {
        settings.selectedPresetID = presetID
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
        var target = selectedPreset
        if target.isBuiltIn {
            guard let copy = try? library.duplicate(id: target.id, named: "\(target.name) (edited)") else {
                return
            }
            target = copy
            settings.selectedPresetID = copy.id
        }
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

    func updateParametricFilters(_ filters: [FilterSpec]) {
        var target = selectedPreset
        if target.isBuiltIn {
            guard let copy = try? library.duplicate(id: target.id, named: "\(target.name) (edited)") else {
                return
            }
            target = copy
            settings.selectedPresetID = copy.id
        }
        var configuration = target.configuration
        configuration.parametricFilters = filters
        try? library.update(id: target.id, configuration: EQConfigurationBox(configuration))
        settings.userPresets = library.userPresets
        applyConfiguration()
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
                // Wait for macOS to actually run IO. A muting tap whose IO has not
                // started mutes nothing, so waiting costs no audio.
                self.engine.waitForFirstIO { outcome in
                    Task { @MainActor in
                        if outcome == .engineNotRunning { return }
                        let blocked = outcome == .timedOut
                        self.captureBlocked = blocked
                        if blocked {
                            // Do not sit there muting nothing.
                            self.engine.stop()
                            self.settings.audioCapturePermissionConfirmed = false
                            self.persist()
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

    /// How many views currently show a meter. Polling runs only while one does,
    /// so a closed window or a menu-bar-only session costs no main-thread work.
    private var meterViewerCount = 0

    func meterViewAppeared() {
        meterViewerCount += 1
        if meterViewerCount == 1 { startLevelPolling() }
    }

    func meterViewDisappeared() {
        meterViewerCount = max(0, meterViewerCount - 1)
        if meterViewerCount == 0 {
            levelTimer?.invalidate()
            levelTimer = nil
            meters.clear()
        }
    }

    private func startLevelPolling() {
        levelTimer?.invalidate()
        // 20 Hz. The meters read values the audio thread wrote; nothing on the
        // audio thread waits for this, and only the meter views redraw.
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollLevels() }
        }
        // Let the system coalesce wake-ups; a meter a few ms late is invisible.
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        levelTimer = timer
    }

    private var lastClipCount: UInt64 = 0

    private func pollLevels() {
        guard engineState.isActive, NSApp.occlusionState.contains(.visible) else {
            meters.clear()
            return
        }
        let levels = engine.currentLevels()
        meters.update(input: levels.input, output: levels.output)
        let clips = engine.currentClipEventCount()
        if clips != lastClipCount {
            lastClipCount = clips
            meters.flashClip()
        }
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
