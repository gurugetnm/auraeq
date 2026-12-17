import SwiftUI
import UniformTypeIdentifiers
import AuraEQDSP
import AuraEQCore
import AuraEQAudio

struct MainWindowView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            DeviceHeaderView(model: model)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)

            Divider()

            if model.captureBlocked || !model.settings.audioCapturePermissionConfirmed {
                PermissionView(model: model)
                    .padding(20)
            } else {
                content
            }
        }
        .frame(minWidth: 700, minHeight: 700)
        .background(.background)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PresetBarView(model: model)

                ResponseGraphView(
                    configuration: model.composedConfiguration,
                    sampleRate: model.tapSampleRate ?? 48_000,
                    highlightedFrequency: model.highlightedFrequency
                )
                .frame(height: 180)

                if let reason = model.deviceDecisionReason {
                    InfoBanner(text: reason, symbol: "headphones")
                }

                if let note = model.correctionSuppressionNote {
                    InfoBanner(text: note, symbol: "info.circle")
                }

                GraphicEQView(
                    gains: model.selectedPreset.configuration.graphicGainsDB,
                    isEnabled: model.settings.eqEnabled,
                    onChange: { index, value in model.setGraphicGain(bandIndex: index, to: value) },
                    highlightedFrequency: Binding(
                        get: { model.highlightedFrequency },
                        set: { model.highlightedFrequency = $0 }
                    )
                )

                Divider()

                HStack(alignment: .top, spacing: 24) {
                    PreampView(model: model)
                        .frame(width: 230)
                    MetersView(model: model)
                        .frame(width: 180)
                    Spacer()
                }

                Divider()

                ParametricEditorView(
                    filters: model.selectedPreset.configuration.parametricFilters,
                    isEnabled: model.settings.eqEnabled,
                    sampleRate: model.tapSampleRate ?? 48_000,
                    onChange: { model.updateParametricFilters($0) }
                )

                if let correction = model.activeCorrection {
                    Divider()
                    CorrectionView(model: model, correction: correction)
                }
            }
            .padding(20)
        }
    }
}

// MARK: - Header

struct DeviceHeaderView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: deviceSymbol)
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.deviceState.displayName)
                    .font(.headline)
                HStack(spacing: 6) {
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let key = model.deviceState.recognisedModelKey,
                       let name = HeadphoneMatcher.modelName(forModelKey: key) {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label(name, systemImage: "checkmark.seal")
                            .font(.caption)
                            .foregroundStyle(.tint)
                    }
                }
            }

            Spacer()

            ClippingLamp(meters: model.meters)

            Toggle("", isOn: Binding(
                get: { model.settings.eqEnabled },
                set: { model.setEQEnabled($0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(!model.engineState.isActive)
            .help(model.engineState.isActive
                  ? "Turn the equaliser on or off"
                  : "The audio engine is not running")
        }
    }

    private var deviceSymbol: String {
        switch model.deviceState.device?.transport {
        case .bluetooth: return "headphones"
        case .usb: return "headphones"
        case .builtIn: return "speaker.wave.2"
        case .airPlay: return "airplayaudio"
        case .displayPort: return "display"
        case .none: return "speaker.slash"
        default: return "speaker.wave.2"
        }
    }

    /// Describes what the engine is actually doing. Never a connection state
    /// inferred from anything other than the current output device.
    private var statusText: String {
        switch model.engineState {
        case .running:
            let transport = model.deviceState.device?.transport.displayName ?? ""
            let rate = model.tapSampleRate
            let rateText = rate.map { String(format: "%.1f kHz", $0 / 1_000) } ?? ""
            let doing = model.engineActivity == .waitingForAudio
                ? "ready, headphones released until audio plays" : "equalising"
            return [transport, rateText, doing].filter { !$0.isEmpty }.joined(separator: " · ")
        case .bypassed:
            return "Bypassed — audio is passing through unchanged"
        case .starting:
            return "Starting…"
        case .stopped:
            return "Audio engine stopped"
        case .failed(let reason):
            return reason
        }
    }
}

// MARK: - Preset bar

struct PresetBarView: View {
    @ObservedObject var model: AppModel
    @StateObject private var sheet = SheetState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("Preset", selection: Binding(
                    get: { model.selectedPreset.id },
                    set: { model.select(presetID: $0) }
                )) {
                    Section("Measurement-based") {
                        ForEach(model.offeredPresets.filter { $0.provenance == .measurementBased }) {
                            Text($0.name).tag($0.id)
                        }
                    }
                    Section("Listening presets") {
                        ForEach(model.offeredPresets.filter { $0.provenance == .subjective }) {
                            Text($0.name).tag($0.id)
                        }
                    }
                    Section("Your presets") {
                        ForEach(model.offeredPresets.filter { $0.provenance == .user }) {
                            Text($0.name).tag($0.id)
                        }
                    }
                }
                .frame(maxWidth: 280)

                Button("Duplicate") { model.duplicateSelectedPreset() }
                Button("Rename") {
                    sheet.renameText = model.selectedPreset.name
                    sheet.isRenaming = true
                }
                .disabled(model.selectedPreset.isBuiltIn)
                Button("Delete") { model.deleteSelectedPreset() }
                    .disabled(model.selectedPreset.isBuiltIn)

                Spacer()

                Menu("Import / Export") {
                    Button("Import AutoEQ or REW profile…") { importAutoEQ() }
                    Button("Import AuraEQ preset…") { importPreset() }
                    Divider()
                    Button("Export preset as AuraEQ file…") { exportPreset(asText: false) }
                    Button("Export preset as AutoEQ text…") { exportPreset(asText: true) }
                }
                .frame(width: 150)
            }
            .controlSize(.small)

            HStack(alignment: .top, spacing: 6) {
                Label(model.selectedPreset.provenance.displayName,
                      systemImage: model.selectedPreset.provenance == .measurementBased
                        ? "ruler" : "ear")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(model.selectedPreset.provenance == .measurementBased
                                     ? Color.accentColor : .secondary)
                    .fixedSize()
                Text(model.selectedPreset.notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: Binding(
            get: { sheet.isRenaming },
            set: { sheet.isRenaming = $0 }
        )) {
            RenameSheet(sheet: sheet) { newName in
                model.renameSelectedPreset(to: newName)
            }
        }
    }

    private func importAutoEQ() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Choose an AutoEQ or REW profile (ParametricEQ, FixedBandEQ or GraphicEQ)."
        if panel.runModal() == .OK, let url = panel.url {
            model.importAutoEQProfile(from: url)
        }
    }

    private func importPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            model.importPresetFile(from: url)
        }
    }

    private func exportPreset(asText: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = asText ? [.plainText] : [.json]
        panel.nameFieldStringValue = model.selectedPreset.name + (asText ? ".txt" : ".json")
        if panel.runModal() == .OK, let url = panel.url {
            model.exportSelectedPreset(to: url)
        }
    }
}

final class SheetState: ObservableObject {
    @Published var isRenaming = false
    @Published var renameText = ""
}

struct RenameSheet: View {
    @ObservedObject var sheet: SheetState
    var onCommit: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename preset").font(.headline)
            TextField("Name", text: Binding(
                get: { sheet.renameText },
                set: { sheet.renameText = $0 }
            ))
            .frame(width: 260)
            HStack {
                Spacer()
                Button("Cancel") { sheet.isRenaming = false }
                Button("Rename") {
                    onCommit(sheet.renameText)
                    sheet.isRenaming = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

// MARK: - Preamp

struct PreampView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preamp").font(.subheadline.weight(.medium))

            Toggle("Automatic", isOn: Binding(
                get: { model.settings.automaticPreamp },
                set: { model.settings.automaticPreamp = $0; model.applyConfiguration() }
            ))
            .controlSize(.small)
            .help("Set the preamp for you. Turn off to set it by hand.")

            if model.settings.automaticPreamp {
                Picker("", selection: Binding(
                    get: { model.settings.matchPresetVolume },
                    set: { model.settings.matchPresetVolume = $0; model.applyConfiguration() }
                )) {
                    Text("Match volume").tag(true)
                    Text("Maximum headroom").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .help(model.settings.matchPresetVolume
                      ? "Presets play about as loud as Flat. A limiter catches the peaks a boost would push past full scale, so nothing clips."
                      : "The preamp cancels the whole boost, so the limiter never acts. Presets with big boosts sound quieter than Flat.")
            }

            HStack {
                Slider(
                    value: Binding(
                        get: { model.manualPreampDB },
                        set: { model.manualPreampDB = $0; model.applyConfiguration() }
                    ),
                    in: EQConfiguration.preampRange,
                    step: 0.5
                )
                .disabled(model.settings.automaticPreamp)
                Text(String(format: "%+.1f dB", model.effectivePreampDB))
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 62, alignment: .trailing)
            }
            .controlSize(.small)

            let headroom = EQComposer.requiredHeadroomDB(
                for: model.composedConfiguration,
                sampleRate: model.tapSampleRate ?? 48_000
            )
            Text(preampExplanation(headroom: headroom))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension PreampView {
    func preampExplanation(headroom: Double) -> String {
        guard model.settings.eqEnabled, !model.composedConfiguration.isFlat else {
            return "Flat: no filtering, no preamp, no limiting."
        }
        if model.settings.automaticPreamp && model.settings.matchPresetVolume {
            return String(format: "Boosts by up to %.1f dB. The preamp keeps this preset about as loud as Flat, and the limiter catches any peak that would go past full scale.", headroom)
        }
        return headroom > 0.05
            ? String(format: "This setting boosts by up to %.1f dB, so it needs that much headroom.", headroom)
            : "This setting only cuts, so it needs no headroom."
    }
}

// MARK: - Meters

struct MetersView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Levels").font(.subheadline.weight(.medium))
            LevelMetersView(
                isActive: model.engineState.isActive,
                levels: { [model] in model.meterLevels() },
                clipCount: { [model] in model.clipEventCount() },
                onClip: { [model] in model.meters.flashClip() }
            )
            .frame(height: 78)
        }
    }
}

private struct ClippingLamp: View {
    @ObservedObject var meters: MeterModel

    var body: some View {
        ClippingIndicator(isClipping: meters.isClipping)
    }
}

// MARK: - Correction layer

struct CorrectionView: View {
    @ObservedObject var model: AppModel
    let correction: HeadphoneCorrection
    @StateObject private var disclosure = DisclosureState()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { model.appliesCorrection },
                set: { model.setApplyCorrection($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apply the measured correction for \(correction.modelName)")
                    Text("Combines with the selected listening preset. Switched off "
                         + "automatically when the preset is already a correction.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)

            if model.appliesCorrection {
                HStack {
                    Text("Strength").font(.caption)
                    Slider(
                        value: Binding(
                            get: { model.correctionStrength },
                            set: { model.setCorrectionStrength($0) }
                        ),
                        in: 0...1
                    )
                    Text(String(format: "%.0f%%", model.correctionStrength * 100))
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 42, alignment: .trailing)
                }
                .controlSize(.small)
            }

            DisclosureGroup(isExpanded: Binding(
                get: { disclosure.isExpanded },
                set: { disclosure.isExpanded = $0 }
            )) {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Measured by", value: correction.measurementSource)
                    LabeledContent("Rig", value: correction.measurementRig)
                    LabeledContent("Target", value: correction.targetCurve)
                    LabeledContent("Licence", value: correction.licence)
                    Text(correction.derivationNote)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text("Before you trust it:").font(.caption.weight(.medium))
                    ForEach(correction.caveats, id: \.self) { caveat in
                        HStack(alignment: .top, spacing: 5) {
                            Text("•")
                            Text(caveat).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("Where these numbers come from").font(.caption.weight(.medium))
            }
        }
    }
}

final class DisclosureState: ObservableObject {
    @Published var isExpanded = false
}

// MARK: - Shared

struct InfoBanner: View {
    let text: String
    let symbol: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
    }
}
