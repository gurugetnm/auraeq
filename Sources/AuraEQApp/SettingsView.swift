import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers
import AuraEQCore
import AuraEQAudio

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, audio, appearance, devices, advanced, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .audio: return "Audio"
        case .appearance: return "Appearance"
        case .devices: return "Devices"
        case .advanced: return "Advanced"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .audio: return "waveform"
        case .appearance: return "circle.lefthalf.filled"
        case .devices: return "headphones"
        case .advanced: return "wrench.and.screwdriver"
        case .about: return "info.circle"
        }
    }
}

/// The Settings window (⌘,).
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel

    var body: some View {
        TabView(selection: Binding(get: { navigation.settingsTab }, set: { navigation.settingsTab = $0 })) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsTabContent(model: model, tab: tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .frame(width: 560, height: 480)
        .tint(Theme.accent)
    }
}

/// The same settings, inside the main window.
struct SettingsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                PageHeader(title: "Settings", subtitle: nil) { EmptyView() }
                Picker("Section", selection: Binding(get: { navigation.settingsTab },
                                                     set: { navigation.settingsTab = $0 })) {
                    ForEach(SettingsTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 560)
            }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.top, Theme.Spacing.l)

            SettingsTabContent(model: model, tab: navigation.settingsTab)
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.s)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct SettingsTabContent: View {
    @ObservedObject var model: AppModel
    let tab: SettingsTab

    var body: some View {
        Group {
            switch tab {
            case .general: GeneralSettings(model: model)
            case .audio: AudioSettings(model: model)
            case .appearance: AppearanceSettings(model: model)
            case .devices: DeviceSettings(model: model)
            case .advanced: AdvancedSettings(model: model)
            case .about: AboutSettings()
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.settings.launchAtLogin },
                    set: { setLaunchAtLogin($0) }))
                Toggle("Show the main window at launch", isOn: Binding(
                    get: { model.settings.showMainWindowAtLaunch },
                    set: { model.settings.showMainWindowAtLaunch = $0; model.persist() }))
                Toggle("Restore the previous preset at launch", isOn: Binding(
                    get: { model.settings.restorePreviousPreset },
                    set: { model.settings.restorePreviousPreset = $0; model.persist() }))
            } footer: {
                Text("AuraEQ keeps equalizing from the menu bar when its window is closed.")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Section("Presets") {
                LabeledContent("Your presets", value: "\(model.library.userPresets.count)")
                LabeledContent("Built-in presets", value: "\(model.library.builtInPresets.count)")
                Button("Manage Presets…") {
                    NavigationModel.shared.page = .presets
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }

    /// `SMAppService.mainApp` works only for a signed, bundled application. If
    /// registration fails the toggle goes back rather than claiming it worked.
    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            model.settings.launchAtLogin = enabled
            model.persist()
        } catch {
            model.settings.launchAtLogin = SMAppService.mainApp.status == .enabled
            model.alertMessage = "Could not change the login item: \(error.localizedDescription)"
        }
    }
}

// MARK: - Audio

struct AudioSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Preamp") {
                Toggle("Automatic preamp", isOn: Binding(
                    get: { model.settings.automaticPreamp },
                    set: { model.settings.automaticPreamp = $0; model.applyConfiguration() }))
                Toggle("Keep presets as loud as Flat", isOn: Binding(
                    get: { model.settings.matchPresetVolume },
                    set: { model.settings.matchPresetVolume = $0; model.applyConfiguration() }))
                .disabled(!model.settings.automaticPreamp)
                .help("On: a limiter catches the peaks a boost would push past full scale. "
                      + "Off: the preamp cancels the whole boost, so presets with big boosts sound quieter.")
            }

            Section {
                Toggle("Bluetooth multipoint compatibility", isOn: Binding(
                    get: { model.settings.bluetoothMultipointCompatibility },
                    set: { model.settings.bluetoothMultipointCompatibility = $0; model.applyIdlePolicy() }))
                if model.settings.bluetoothMultipointCompatibility {
                    Picker("Release the headphones after", selection: Binding(
                        get: { model.settings.releaseOutputAfterSeconds },
                        set: { model.settings.releaseOutputAfterSeconds = $0; model.applyIdlePolicy() })) {
                        Text("1 second of silence").tag(1.0)
                        Text("2 seconds").tag(2.0)
                        Text("5 seconds").tag(5.0)
                        Text("15 seconds").tag(15.0)
                        Text("1 minute").tag(60.0)
                    }
                }
            } header: {
                Text("Bluetooth")
            } footer: {
                Text("When the Mac is silent, AuraEQ lets go of Bluetooth headphones so a multipoint headset "
                     + "can switch to your phone. It picks up again as soon as the Mac plays audio.")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Section("Audio capture permission") {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        StatusDot(tone: model.settings.audioCapturePermissionConfirmed && !model.captureBlocked
                                  ? .active : .warning)
                        Text(permissionText)
                    }
                }
                Button(model.captureCheckInProgress ? "Checking…" : "Run Audio Check") { model.runCaptureCheck() }
                    .disabled(model.captureCheckInProgress)
                Text("macOS offers no way to read this permission directly. AuraEQ reports what it observed: "
                     + "whether audio has reached it through the tap.")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var permissionText: String {
        if model.captureBlocked { return "Audio plays but does not reach AuraEQ" }
        return model.settings.audioCapturePermissionConfirmed ? "Confirmed: audio reached AuraEQ" : "Not confirmed yet"
    }
}

// MARK: - Appearance

struct AppearanceSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                HStack(spacing: Theme.Spacing.l) {
                    ForEach(AppearancePreference.allCases, id: \.self) { option in
                        AppearanceOption(option: option, isSelected: model.settings.appearance == option) {
                            model.setAppearance(option)
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, Theme.Spacing.s)
            } header: {
                Text("Appearance")
            } footer: {
                Text("System follows the light or dark setting in System Settings › Appearance.")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

private struct AppearanceOption: View {
    let option: AppearancePreference
    let isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: Theme.Spacing.s) {
                swatch
                    .frame(width: 92, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isSelected ? Theme.accent : Theme.border, lineWidth: isSelected ? 2 : 1))
                Text(option.displayName)
                    .font(Theme.Typeface.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.displayName)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var swatch: some View {
        switch option {
        case .light: preview(background: Color(nsColor: NSColor(hex: 0xF4F4F7)), panel: .white)
        case .dark: preview(background: Color(nsColor: NSColor(hex: 0x101014)),
                            panel: Color(nsColor: NSColor(hex: 0x1C1C25)))
        case .system:
            HStack(spacing: 0) {
                preview(background: Color(nsColor: NSColor(hex: 0xF4F4F7)), panel: .white)
                preview(background: Color(nsColor: NSColor(hex: 0x101014)),
                        panel: Color(nsColor: NSColor(hex: 0x1C1C25)))
            }
        }
    }

    private func preview(background: Color, panel: Color) -> some View {
        ZStack {
            background
            RoundedRectangle(cornerRadius: 4).fill(panel).padding(8)
            Capsule().fill(Color(nsColor: NSColor(hex: 0x8B5CF6))).frame(width: 30, height: 3)
        }
    }
}

// MARK: - Devices

struct DeviceSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Switch to each device's profile automatically", isOn: Binding(
                    get: { model.settings.usePerDeviceProfiles },
                    set: { model.settings.usePerDeviceProfiles = $0; model.persist() }))
                Toggle("Detect headphones by name", isOn: Binding(
                    get: { model.settings.automaticHeadphoneDetection },
                    set: { model.settings.automaticHeadphoneDetection = $0; model.refreshDevices() }))
                Toggle("Bypass when the output is not a recognised headphone", isOn: Binding(
                    get: { model.settings.bypassOnUnknownDevice },
                    set: { model.settings.bypassOnUnknownDevice = $0; model.persist() }))
            } footer: {
                Text("Core Audio exposes no model identifier for Bluetooth audio, so a renamed headphone is "
                     + "not recognised. Set its model by hand on the Audio Devices page.")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Section("Remembered devices") {
                LabeledContent("Profiles", value: "\(model.settings.deviceProfiles.count)")
                Button("Open Audio Devices…") {
                    NavigationModel.shared.page = .devices
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }
}

// MARK: - Advanced

struct AdvancedSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Audio engine") {
                LabeledContent("State", value: model.engineStatus.title)
                LabeledContent("Device", value: model.diagnostics?.outputDeviceName ?? "—")
                LabeledContent("Tap sample rate", value: model.diagnostics?.tapSampleRate
                    .map { String(format: "%.0f Hz", $0) } ?? "unknown")
                LabeledContent("Tap channels", value: model.diagnostics?.tapChannelCount.map(String.init) ?? "unknown")
                LabeledContent("Buffer size", value: model.diagnostics?.aggregateBufferFrames
                    .map { "\($0) frames" } ?? "unknown")
                LabeledContent("Reported output latency", value: model.diagnostics?.reportedLatencyMilliseconds
                    .map { String(format: "%.2f ms", $0) } ?? "unknown")
            }
            Section("Counters") {
                LabeledContent("Frames rendered", value: model.diagnostics.map { "\($0.renderedFrames)" } ?? "—")
                LabeledContent("Blocks dropped", value: model.diagnostics.map { "\($0.droppedBlocks)" } ?? "—")
                LabeledContent("Clipping events", value: model.diagnostics.map { "\($0.clipEvents)" } ?? "—")
                LabeledContent("Blocks limited", value: model.diagnostics.map { "\($0.limitedBlocks)" } ?? "—")
                LabeledContent("Audio seen through the tap",
                               value: (model.diagnostics?.hasReceivedAudio ?? false) ? "yes" : "no")
                HStack {
                    Button("Refresh") { model.refreshDiagnostics() }
                    Button("Restart Audio Engine") { model.stopEngine(); model.startEngine() }
                }
            }
            Section("Settings file") {
                HStack {
                    Button("Export Settings…") { exportSettings() }
                    Button("Import Settings…") { importSettings() }
                }
            }
        }
        .onAppear { model.refreshDiagnostics() }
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

// MARK: - About

struct AboutSettings: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: Theme.Spacing.l) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("AuraEQ").font(.system(size: 18, weight: .semibold))
                        Text("Version \(version) (\(build))")
                            .font(Theme.Typeface.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .textSelection(.enabled)
                        Text("Your Sound. Your Rules. A system-wide equalizer for macOS.")
                            .font(Theme.Typeface.callout)
                            .foregroundStyle(Theme.textSecondary)
                        Text("Developed by Thevindu Guruge")
                            .font(Theme.Typeface.callout)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .padding(.vertical, Theme.Spacing.s)
            }
            Section("Credits") {
                Text("Headphone correction data: AutoEQ by Jaakko Pasanen, from Rtings measurements. "
                     + "Filter design: Robert Bristow-Johnson's Audio EQ Cookbook. "
                     + "AuraEQ is released under the MIT licence.")
                    .font(Theme.Typeface.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
    }

    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }
}
