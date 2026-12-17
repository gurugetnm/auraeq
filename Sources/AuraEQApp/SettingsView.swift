import SwiftUI
import ServiceManagement
import AuraEQCore
import AuraEQAudio

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TabView {
            GeneralSettingsView(model: model)
                .tabItem { Label("General", systemImage: "gear") }
            DeviceSettingsView(model: model)
                .tabItem { Label("Devices", systemImage: "headphones") }
            DiagnosticsView(model: model)
                .tabItem { Label("Diagnostics", systemImage: "waveform.badge.magnifyingglass") }
        }
        .frame(width: 520, height: 430)
    }
}

struct GeneralSettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.settings.launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                Toggle("Show the main window at launch", isOn: Binding(
                    get: { model.settings.showMainWindowAtLaunch },
                    set: { model.settings.showMainWindowAtLaunch = $0; model.persist() }
                ))
            }

            Section("Headphones") {
                Toggle("Detect headphones automatically", isOn: Binding(
                    get: { model.settings.automaticHeadphoneDetection },
                    set: { model.settings.automaticHeadphoneDetection = $0; model.refreshDevices() }
                ))
                Text("Matches the output device's name against the models AuraEQ knows. "
                     + "Core Audio does not expose a model identifier for a Bluetooth audio "
                     + "device, so a renamed headphone will not be recognised — set it by "
                     + "hand under Devices.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Remember a preset per device", isOn: Binding(
                    get: { model.settings.usePerDeviceProfiles },
                    set: { model.settings.usePerDeviceProfiles = $0; model.persist() }
                ))
                Toggle("Bypass when the output is not a recognised headphone", isOn: Binding(
                    get: { model.settings.bypassOnUnknownDevice },
                    set: { model.settings.bypassOnUnknownDevice = $0; model.persist() }
                ))
            }

            Section("Audio") {
                Toggle("Restore the previous preset at launch", isOn: Binding(
                    get: { model.settings.restorePreviousPreset },
                    set: { model.settings.restorePreviousPreset = $0; model.persist() }
                ))
                Toggle("Automatic preamp", isOn: Binding(
                    get: { model.settings.automaticPreamp },
                    set: { model.settings.automaticPreamp = $0; model.applyConfiguration() }
                ))
                Toggle("Bluetooth multipoint compatibility", isOn: Binding(
                    get: { model.settings.bluetoothMultipointCompatibility },
                    set: { model.settings.bluetoothMultipointCompatibility = $0; model.applyIdlePolicy() }
                ))
                .help("When nothing is playing on the Mac, AuraEQ lets go of Bluetooth headphones, "
                      + "so a multipoint headset can switch to your phone. It picks up again as "
                      + "soon as the Mac plays audio.")
                if model.settings.bluetoothMultipointCompatibility {
                    Picker("Release the headphones after", selection: Binding(
                        get: { model.settings.releaseOutputAfterSeconds },
                        set: { model.settings.releaseOutputAfterSeconds = $0; model.applyIdlePolicy() }
                    )) {
                        Text("1 second of silence").tag(1.0)
                        Text("2 seconds").tag(2.0)
                        Text("5 seconds").tag(5.0)
                        Text("15 seconds").tag(15.0)
                        Text("1 minute").tag(60.0)
                    }
                }
                Toggle("Keep presets as loud as Flat", isOn: Binding(
                    get: { model.settings.matchPresetVolume },
                    set: { model.settings.matchPresetVolume = $0; model.applyConfiguration() }
                ))
                .disabled(!model.settings.automaticPreamp)
                .help("On: a limiter catches the peaks a boost would push past full scale. "
                      + "Off: the preamp cancels the whole boost, so presets with big boosts sound quieter.")
            }

            Section("Settings file") {
                HStack {
                    Button("Export settings…") { exportSettings() }
                    Button("Import settings…") { importSettings() }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Registers the app as a login item.
    ///
    /// `SMAppService.mainApp` only works for a signed, bundled application. If the
    /// registration fails the toggle goes back rather than claiming it worked.
    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            model.settings.launchAtLogin = enabled
            model.persist()
        } catch {
            model.settings.launchAtLogin = SMAppService.mainApp.status == .enabled
            model.alertMessage = "Could not change the login item: \(error.localizedDescription)"
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "AuraEQ Settings.json"
        if panel.runModal() == .OK, let url = panel.url { model.exportSettings(to: url) }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { model.importSettings(from: url) }
    }
}

struct DeviceSettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Current output") {
                LabeledContent("Device", value: model.deviceState.displayName)
                LabeledContent("Connection",
                               value: model.deviceState.device?.transport.displayName ?? "—")
                LabeledContent("Sample rate", value: model.deviceState.device
                    .map { String(format: "%.0f Hz", $0.nominalSampleRate) } ?? "—")

                Picker("Headphone model", selection: Binding(
                    get: { model.deviceState.recognisedModelKey ?? "" },
                    set: { model.setModelOverride($0.isEmpty ? nil : $0) }
                )) {
                    Text("Not a recognised headphone").tag("")
                    ForEach(HeadphoneMatcher.rules, id: \.modelKey) { rule in
                        Text(rule.modelName).tag(rule.modelKey)
                    }
                }
                if model.deviceState.modelWasSetManually {
                    Text("Set by hand for this device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Remembered devices") {
                if model.settings.deviceProfiles.isEmpty {
                    Text("None yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(model.settings.deviceProfiles.values)
                        .sorted { $0.deviceName < $1.deviceName }, id: \.deviceUID) { profile in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(profile.deviceName)
                                Text(presetName(profile.presetID))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Forget") {
                                model.settings.deviceProfiles.removeValue(forKey: profile.deviceUID)
                                model.persist()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("All output devices") {
                ForEach(model.availableDevices) { device in
                    HStack {
                        Text(device.name)
                        Spacer()
                        Text(device.transport.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshDevices() }
    }

    private func presetName(_ id: UUID?) -> String {
        guard let id, let preset = model.library.preset(id: id) else { return "No preset remembered" }
        return preset.name
    }
}

/// Shows what the engine is actually doing. Every row is a reading; anything the
/// HAL did not report shows as "unknown" rather than as a plausible number.
struct DiagnosticsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Engine") {
                LabeledContent("State", value: stateText)
                LabeledContent("Device", value: model.diagnostics?.outputDeviceName ?? "—")
                LabeledContent("Tap sample rate", value: model.diagnostics?.tapSampleRate
                    .map { String(format: "%.0f Hz", $0) } ?? "unknown")
                LabeledContent("Tap channels", value: model.diagnostics?.tapChannelCount
                    .map(String.init) ?? "unknown")
                LabeledContent("Buffer size", value: model.diagnostics?.aggregateBufferFrames
                    .map { "\($0) frames" } ?? "unknown")
                LabeledContent("Reported output latency",
                               value: model.diagnostics?.reportedLatencyMilliseconds
                    .map { String(format: "%.2f ms", $0) } ?? "unknown")
            }

            Section("Counters") {
                LabeledContent("Frames rendered",
                               value: model.diagnostics.map { "\($0.renderedFrames)" } ?? "—")
                LabeledContent("Blocks dropped",
                               value: model.diagnostics.map { "\($0.droppedBlocks)" } ?? "—")
                LabeledContent("Clipping events",
                               value: model.diagnostics.map { "\($0.clipEvents)" } ?? "—")
                LabeledContent("Audio seen through the tap",
                               value: (model.diagnostics?.hasReceivedAudio ?? false) ? "yes" : "no")
            }

            Section("Audio capture permission") {
                LabeledContent("Confirmed",
                               value: model.settings.audioCapturePermissionConfirmed ? "yes" : "no")
                Button(model.captureCheckInProgress ? "Checking…" : "Run the audio check") {
                    model.runCaptureCheck()
                }
                .disabled(model.captureCheckInProgress)
                if let result = model.captureCheckResult {
                    Text(describe(result))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                HStack {
                    Button("Restart the audio engine") { model.stopEngine(); model.startEngine() }
                    Button("Refresh") { model.refreshDiagnostics() }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshDiagnostics() }
    }

    private var stateText: String {
        switch model.engineState {
        case .stopped: return "Stopped"
        case .starting: return "Starting"
        case .running: return model.engineActivity == .waitingForAudio
            ? "Running, waiting for audio (output released)" : "Running"
        case .bypassed: return "Bypassed"
        case .failed(let reason): return "Failed: \(reason)"
        }
    }

    private func describe(_ result: AudioEngine.CaptureCheck) -> String {
        switch result {
        case .audioCaptured:
            return "Audio arrived through the tap. Capture works."
        case .workingButNothingPlaying:
            return "The audio callback ran, so capture works, but nothing audible was "
                + "playing during the check."
        case .blockedByPermission:
            return "The audio callback never ran. AuraEQ does not have the System Audio "
                + "Recording permission. Grant it in System Settings > Privacy & Security, "
                + "then run the check again."
        case .couldNotStart(let failure):
            return failure.localizedDescription
        }
    }
}

/// Shown instead of the equaliser until capture has been confirmed.
///
/// AuraEQ deliberately will not engage while the permission is unknown: a muting
/// tap without the permission produces a silent Mac with no visible cause.
struct PermissionView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.badge.exclamationmark")
                    .font(.system(size: 26))
                    .foregroundStyle(.tint)
                Text("AuraEQ needs permission to process system audio")
                    .font(.title3.weight(.semibold))
            }

            Text("To equalise what your applications play, macOS has to let AuraEQ read "
                 + "the system audio stream. The permission is called **System Audio "
                 + "Recording**, and it lives in System Settings under Privacy & Security.")
                .fixedSize(horizontal: false, vertical: true)

            Text("AuraEQ never writes audio anywhere. It reads each buffer, filters it, "
                 + "and hands it straight back to your output device.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(alignment: .leading, spacing: 9) {
                Text("Steps").font(.headline)
                step(1, "Play something audible — a track, a video, anything.")
                step(2, "Press Run the audio check below. Your audio keeps playing normally; "
                     + "the check uses a tap that does not mute anything.")
                step(3, "If macOS asks for permission, allow it, then run the check again.")
            }

            if let result = model.captureCheckResult {
                InfoBanner(text: message(for: result),
                           symbol: isGood(result) ? "checkmark.circle" : "exclamationmark.triangle")
            }

            HStack {
                Button(model.captureCheckInProgress ? "Checking…" : "Run the audio check") {
                    model.runCaptureCheck()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.captureCheckInProgress)

                Button("Open Privacy & Security") {
                    if let url = URL(string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }

            Spacer()
        }
        .frame(maxWidth: 560, alignment: .leading)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }

    private func isGood(_ result: AudioEngine.CaptureCheck) -> Bool {
        switch result {
        case .audioCaptured: return true
        case .workingButNothingPlaying, .blockedByPermission, .couldNotStart: return false
        }
    }

    private func message(for result: AudioEngine.CaptureCheck) -> String {
        switch result {
        case .audioCaptured:
            return "Audio arrived through the tap. AuraEQ is ready."
        case .workingButNothingPlaying:
            return "The audio callback ran, but nothing audible was playing, so AuraEQ could "
                + "not confirm it end to end. AuraEQ only switches on once it has seen real "
                + "audio arrive: play something and run the check again."
        case .blockedByPermission:
            return "The audio callback never ran, which is what a missing System Audio "
                + "Recording permission looks like: macOS reports no error, it simply never "
                + "schedules any audio. Grant the permission in System Settings, then run "
                + "the check again."
        case .couldNotStart(let failure):
            return failure.localizedDescription
        }
    }
}
