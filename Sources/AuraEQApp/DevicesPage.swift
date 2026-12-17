import SwiftUI
import AuraEQCore
import AuraEQAudio

/// Output devices as Core Audio reports them, and the profile AuraEQ keeps for
/// each. Only the default output is "in use"; nothing here is inferred about
/// hardware Core Audio does not describe (battery, codec, firmware).
struct DevicesPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                PageHeader(title: "Audio Devices",
                           subtitle: "AuraEQ follows the macOS default output and remembers a preset for each device.") {
                    Button {
                        model.refreshDevices()
                        model.refreshDiagnostics()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Read the device list from Core Audio again")
                }

                currentDevice
                switching
                outputs
                remembered
            }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.l)
        }
        .onAppear {
            model.refreshDevices()
            model.refreshDiagnostics()
        }
    }

    // MARK: Current

    private var currentDevice: some View {
        Panel {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                HStack(spacing: Theme.Spacing.m) {
                    Image(systemName: model.deviceState.device?.transport.symbolName ?? "speaker.slash")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 44)
                        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
                    VStack(alignment: .leading, spacing: 3) {
                        Eyebrow("Current output")
                        Text(model.deviceState.displayName)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Spacer()
                    EngineStatusLabel(status: model.engineStatus, showDetail: true)
                        .frame(maxWidth: 240, alignment: .leading)
                }

                if let device = model.deviceState.device {
                    Grid(alignment: .leading, horizontalSpacing: Theme.Spacing.xl, verticalSpacing: Theme.Spacing.s) {
                        GridRow {
                            fact("Connection", device.transport.displayName)
                            fact("Device sample rate", String(format: "%.1f kHz", device.nominalSampleRate / 1_000))
                            fact("Channels", "\(device.outputChannelCount)")
                        }
                        GridRow {
                            fact("Tap sample rate", model.tapSampleRate.map { String(format: "%.1f kHz", $0 / 1_000) } ?? "Not running")
                            fact("Buffer", model.diagnostics?.aggregateBufferFrames.map { "\($0) frames" } ?? "Unknown")
                            fact("Engine activity", activityText)
                        }
                    }

                    Divider()

                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.l) {
                        Text("Headphone model")
                            .font(Theme.Typeface.callout)
                            .foregroundStyle(Theme.textSecondary)
                        Picker("Headphone model", selection: Binding(
                            get: { model.deviceState.recognisedModelKey ?? "" },
                            set: { model.setModelOverride($0.isEmpty ? nil : $0) }
                        )) {
                            Text("Not a recognised headphone").tag("")
                            ForEach(HeadphoneMatcher.rules, id: \.modelKey) { rule in
                                Text(rule.modelName).tag(rule.modelKey)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 260)
                        .help("Matched from the device name. Set it by hand if the headphone was renamed.")
                        Text(model.deviceState.modelWasSetManually ? "Set by hand"
                             : (model.deviceState.recognisedModelKey != nil ? "Matched by name" : ""))
                            .font(Theme.Typeface.caption)
                            .foregroundStyle(Theme.textTertiary)
                        Spacer()
                    }

                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.l) {
                        Text("Profile preset")
                            .font(Theme.Typeface.callout)
                            .foregroundStyle(Theme.textSecondary)
                        profilePicker(uid: device.uid, name: device.name)
                            .frame(maxWidth: 260)
                        Spacer()
                    }
                }

                if let reason = model.deviceDecisionReason {
                    Notice(text: reason, symbol: "arrow.triangle.branch")
                }
                if let notice = model.outputNotice {
                    Notice(text: notice, kind: notice.contains("disconnected") ? .warning : .info,
                           symbol: "headphones", onDismiss: { model.outputNotice = nil })
                }
            }
        }
    }

    private var activityText: String {
        switch model.engineActivity {
        case .idle: return "Idle"
        case .waitingForAudio: return "Released until audio plays"
        case .processing: return "Processing"
        case .suspending: return "Releasing output"
        case .resuming: return "Resuming"
        case .recovering: return "Recovering"
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .font(Theme.Typeface.callout.weight(.medium).monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Switching

    private var switching: some View {
        Panel {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Eyebrow("Automatic switching")
                Toggle("Switch to each device's profile automatically", isOn: Binding(
                    get: { model.settings.usePerDeviceProfiles },
                    set: { model.settings.usePerDeviceProfiles = $0; model.persist() }
                ))
                Toggle("Detect headphones by name", isOn: Binding(
                    get: { model.settings.automaticHeadphoneDetection },
                    set: { model.settings.automaticHeadphoneDetection = $0; model.refreshDevices() }
                ))
                Toggle("Bypass when the output is not a recognised headphone", isOn: Binding(
                    get: { model.settings.bypassOnUnknownDevice },
                    set: { model.settings.bypassOnUnknownDevice = $0; model.persist() }
                ))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    // MARK: All outputs

    private var outputs: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Available outputs")
                .font(Theme.Typeface.sectionTitle)
                .foregroundStyle(Theme.textPrimary)
            VStack(spacing: 0) {
                ForEach(Array(model.availableDevices.enumerated()), id: \.element.id) { index, device in
                    if index > 0 { Divider().padding(.leading, 52) }
                    deviceRow(device)
                }
                if model.availableDevices.isEmpty {
                    Text("Core Audio lists no output devices.")
                        .font(Theme.Typeface.callout)
                        .foregroundStyle(Theme.textTertiary)
                        .padding(Theme.Spacing.l)
                }
            }
            .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.large))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large).strokeBorder(Theme.border))
        }
    }

    private func deviceRow(_ device: AudioDeviceDescriptor) -> some View {
        let inUse = device.uid == model.deviceState.device?.uid
        return HStack(spacing: Theme.Spacing.m) {
            Image(systemName: device.transport.symbolName)
                .font(.system(size: 14))
                .foregroundStyle(inUse ? Theme.accent : Theme.textSecondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(Theme.Typeface.callout.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("\(device.transport.displayName) · \(String(format: "%.1f kHz", device.nominalSampleRate / 1_000)) · \(device.outputChannelCount) ch")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if inUse {
                Badge(text: "In use", symbol: "circle.fill", color: Theme.accent)
            } else {
                Badge(text: "Available", color: Theme.textSecondary)
            }
            profilePicker(uid: device.uid, name: device.name)
                .frame(width: 190)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.m)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(device.name), \(device.transport.displayName), \(inUse ? "in use" : "available")")
    }

    /// The preset AuraEQ switches to when this device becomes the output.
    private func profilePicker(uid: String, name: String) -> some View {
        Picker("Profile", selection: Binding<UUID?>(
            get: { model.settings.deviceProfiles[uid]?.presetID },
            set: { model.setProfilePreset(deviceUID: uid, deviceName: name, presetID: $0) }
        )) {
            Text("No profile").tag(UUID?.none)
            Divider()
            ForEach(model.library.allPresets) { preset in
                Text(preset.name).tag(Optional(preset.id))
            }
        }
        .labelsHidden()
        .controlSize(.small)
        .help("The preset AuraEQ selects when \(name) becomes the output")
        .accessibilityLabel("Profile preset for \(name)")
    }

    // MARK: Remembered

    private var remembered: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Previous device settings")
                .font(Theme.Typeface.sectionTitle)
                .foregroundStyle(Theme.textPrimary)
            let profiles = model.settings.deviceProfiles.values.sorted { $0.deviceName < $1.deviceName }
            if profiles.isEmpty {
                Text("None yet. AuraEQ remembers the preset you use on each device.")
                    .font(Theme.Typeface.callout)
                    .foregroundStyle(Theme.textTertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(profiles.enumerated()), id: \.element.deviceUID) { index, profile in
                        if index > 0 { Divider().padding(.leading, Theme.Spacing.l) }
                        HStack(spacing: Theme.Spacing.m) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.deviceName)
                                    .font(Theme.Typeface.callout.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(profileSummary(profile))
                                    .font(Theme.Typeface.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            if !model.availableDevices.contains(where: { $0.uid == profile.deviceUID }) {
                                Badge(text: "Not connected", color: Theme.textTertiary)
                            }
                            Button("Forget") { model.forgetProfile(deviceUID: profile.deviceUID) }
                                .controlSize(.small)
                                .help("Remove what AuraEQ remembers for this device")
                        }
                        .padding(.horizontal, Theme.Spacing.l)
                        .padding(.vertical, Theme.Spacing.m)
                    }
                }
                .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.large))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large).strokeBorder(Theme.border))
            }
        }
    }

    private func profileSummary(_ profile: DeviceProfile) -> String {
        var parts: [String] = []
        if let id = profile.presetID, let preset = model.library.preset(id: id) {
            parts.append(preset.name)
        } else {
            parts.append("No preset remembered")
        }
        if profile.applyHeadphoneCorrection {
            parts.append(String(format: "correction %.0f%%", profile.correctionStrength * 100))
        }
        if let key = profile.modelKeyOverride, let name = HeadphoneMatcher.modelName(forModelKey: key) {
            parts.append("model set to \(name)")
        }
        return parts.joined(separator: " · ")
    }
}
