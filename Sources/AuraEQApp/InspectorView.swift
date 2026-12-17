import SwiftUI
import AuraEQDSP
import AuraEQCore
import AuraEQAudio

/// The right-hand column: everything about the current sound that is not the
/// band editor. Every control calls into `AppModel`, which drives the engine.
struct InspectorView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel

    var body: some View {
        let unlocked = model.engineStatus.isEqualizerUnlocked
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                PresetSection(model: model)
                if let correction = model.activeCorrection {
                    CorrectionSection(model: model, correction: correction)
                }
                PreampSection(model: model)
                CompareSection(model: model)
                LevelsSection(model: model)
            }
            .padding(Theme.Spacing.l)
            .disabled(!unlocked)
        }
        .background(Theme.windowBackground)
        .overlay(alignment: .top) {
            if !unlocked {
                Notice(text: "Available once the audio check has passed.", kind: .info, symbol: "lock")
                    .padding(Theme.Spacing.m)
            }
        }
    }
}

/// A titled group in the inspector.
struct InspectorSection<Content: View, Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder accessory: () -> Accessory = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack {
                Eyebrow(title)
                Spacer()
                accessory
            }
            content
        }
        .padding(Theme.Spacing.m + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).strokeBorder(Theme.border))
    }
}

// MARK: - Preset

struct PresetSection: View {
    @ObservedObject var model: AppModel
    @StateObject private var saving = Box(false)
    @StateObject private var name = Box("")

    var body: some View {
        let preset = model.selectedPreset
        InspectorSection("Preset") {
            ProvenanceBadge(provenance: preset.provenance)
        } content: {
            PresetPicker(model: model)

            if !preset.notes.isEmpty {
                Text(preset.notes)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(preset.notes)
            }

            HStack(spacing: Theme.Spacing.s) {
                Button("Save As…") {
                    name.value = model.library.uniqueName(basedOn: preset.name)
                    saving.value = true
                }
                .help("Save these settings as a new preset of your own")
                Button("Reset") { model.revertSelectedPreset() }
                    .disabled(model.selectedPresetSource == nil)
                    .help(model.selectedPresetSource.map { "Put back the values of “\($0.name)”" }
                          ?? "Only an edited copy of another preset can be reset")
                Spacer()
            }
            .controlSize(.small)
        }
        .sheet(isPresented: Binding(get: { saving.value }, set: { saving.value = $0 })) {
            NameSheet(title: "Save Preset", actionTitle: "Save", text: name) {
                model.saveSelectedPresetAs(name: $0)
            } onClose: {
                saving.value = false
            }
        }
    }
}

/// Preset menu grouped by kind. Offers only presets that apply to the current
/// output, as before the redesign.
struct PresetPicker: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Picker("Preset", selection: Binding(
            get: { model.selectedPreset.id },
            set: { model.select(presetID: $0) }
        )) {
            ForEach(PresetProvenance.allCases, id: \.self) { provenance in
                let presets = model.offeredPresets.filter { $0.provenance == provenance }
                if !presets.isEmpty {
                    Section(sectionTitle(provenance)) {
                        ForEach(presets) { Text($0.name).tag($0.id) }
                    }
                }
            }
            if !model.offeredPresets.contains(where: { $0.id == model.selectedPreset.id }) {
                Text(model.selectedPreset.name).tag(model.selectedPreset.id)
            }
        }
        .labelsHidden()
        .accessibilityLabel("Preset")
    }

    private func sectionTitle(_ provenance: PresetProvenance) -> String {
        switch provenance {
        case .measurementBased: return "Measurement-based"
        case .subjective: return "Listening presets"
        case .user: return "Your presets"
        }
    }
}

struct NameSheet: View {
    let title: String
    let actionTitle: String
    @ObservedObject var text: Box<String>
    var onCommit: (String) -> Void
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            Text(title).font(.headline)
            TextField("Name", text: Binding(get: { text.value }, set: { text.value = $0 }))
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .onSubmit(commit)
            HStack {
                Spacer()
                Button("Cancel", action: onClose).keyboardShortcut(.cancelAction)
                Button(actionTitle, action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Theme.Spacing.xl)
        .tint(Theme.accent)
    }

    private func commit() {
        guard !text.value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        onCommit(text.value)
        onClose()
    }
}

// MARK: - Correction

struct CorrectionSection: View {
    @ObservedObject var model: AppModel
    let correction: HeadphoneCorrection
    @StateObject private var expanded = Box(false)

    var body: some View {
        InspectorSection("AutoEQ Correction") {
            Badge(text: "Measured", symbol: "ruler", color: Theme.accentSecondary)
        } content: {
            Toggle(isOn: Binding(get: { model.appliesCorrection }, set: { model.setApplyCorrection($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(correction.modelName).font(Theme.Typeface.callout.weight(.medium))
                    Text("Under the selected listening preset")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if let note = model.correctionSuppressionNote {
                Text(note)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.appliesCorrection && model.correctionSuppressionNote == nil {
                LabeledSlider(
                    title: "Strength",
                    value: Binding(get: { model.correctionStrength }, set: { model.setCorrectionStrength($0) }),
                    range: 0...1,
                    display: String(format: "%.0f%%", model.correctionStrength * 100))
            }

            DisclosureGroup(isExpanded: Binding(get: { expanded.value }, set: { expanded.value = $0 })) {
                VStack(alignment: .leading, spacing: 6) {
                    FactRow(label: "Measured by", value: correction.measurementSource)
                    FactRow(label: "Rig", value: correction.measurementRig)
                    FactRow(label: "Target", value: correction.targetCurve)
                    FactRow(label: "Licence", value: correction.licence)
                    Text(correction.derivationNote)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(correction.caveats, id: \.self) { caveat in
                        HStack(alignment: .top, spacing: 5) {
                            Text("•")
                            Text(caveat).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("Source and caveats").font(Theme.Typeface.caption.weight(.medium))
            }
        }
    }
}

// MARK: - Preamp

struct PreampSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        InspectorSection("Preamp") {
            Text(String(format: "%+.1f dB", model.effectivePreampDB))
                .font(Theme.Typeface.largeValue)
                .foregroundStyle(Theme.textPrimary)
                .contentTransition(.numericText())
                .accessibilityLabel("Preamp")
                .accessibilityValue(String(format: "%+.1f decibels", model.effectivePreampDB))
        } content: {
            Picker("Mode", selection: Binding(
                get: { !model.settings.automaticPreamp ? 0 : (model.settings.matchPresetVolume ? 1 : 2) },
                set: { mode in
                    model.settings.automaticPreamp = mode != 0
                    if mode != 0 { model.settings.matchPresetVolume = mode == 1 }
                    model.applyConfiguration()
                }
            )) {
                Text("Manual").tag(0)
                Text("Match").tag(1)
                Text("Headroom").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .help("Manual: you set it. Match: presets play about as loud as Flat and the limiter catches peaks. "
                  + "Headroom: the preamp cancels the whole boost so nothing is limited.")
            .accessibilityLabel("Preamp mode")

            LabeledSlider(
                title: "Manual",
                value: Binding(get: { model.manualPreampDB },
                               set: { model.manualPreampDB = $0; model.applyConfiguration() }),
                range: EQConfiguration.preampRange,
                step: 0.5,
                display: String(format: "%+.1f dB", model.manualPreampDB))
            .disabled(model.settings.automaticPreamp)
            .opacity(model.settings.automaticPreamp ? 0.5 : 1)

            Text(explanation)
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var explanation: String {
        let headroom = EQComposer.requiredHeadroomDB(
            for: model.composedConfiguration, sampleRate: model.tapSampleRate ?? 48_000)
        guard model.settings.eqEnabled, !model.composedConfiguration.isFlat else {
            return "Flat: no filtering, no preamp, no limiting."
        }
        if model.settings.automaticPreamp && model.settings.matchPresetVolume {
            return String(format: "Boosts up to %.1f dB. Kept about as loud as Flat; the limiter catches any peak past full scale.", headroom)
        }
        return headroom > 0.05
            ? String(format: "Boosts up to %.1f dB, so it needs that much headroom.", headroom)
            : "Only cuts, so it needs no headroom."
    }
}

/// A compact slider with a title and a value readout.
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    let display: String

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text(title)
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 52, alignment: .leading)
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step)
                } else {
                    Slider(value: $value, in: range)
                }
            }
            .controlSize(.small)
            .accessibilityLabel(title)
            .accessibilityValue(display)
            Text(display)
                .font(Theme.Typeface.value)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 58, alignment: .trailing)
        }
    }
}

// MARK: - Compare

struct CompareSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        InspectorSection("Compare") {
            EmptyView()
        } content: {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(ABComparison.Slot.allCases, id: \.self) { slot in
                    slotButton(slot)
                }
            }
            Text(model.abComparison.isComparing
                 ? "Flip between two presets (⌘'). Each slot keeps the preset you chose while it was active."
                 : "Choose B, pick another preset, then flip back to A to compare (⌘').")
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HoldToBypassButton(model: model)
        }
    }

    private func slotButton(_ slot: ABComparison.Slot) -> some View {
        let isActive = model.abComparison.active == slot
        let name = model.abComparison.presetID(in: slot).flatMap { model.library.preset(id: $0)?.name }
        return Button {
            model.activateABSlot(slot)
        } label: {
            HStack(spacing: Theme.Spacing.s) {
                Text(slot.rawValue)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isActive ? Color.white : Theme.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(isActive ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.wellBackground),
                                in: RoundedRectangle(cornerRadius: 6))
                Text(name ?? "Empty")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(name == nil ? Theme.textTertiary : Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(isActive ? Theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isActive ? Theme.accent.opacity(0.5) : Theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Slot \(slot.rawValue), \(name ?? "empty")")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Bypasses the equalizer only while pressed. Does not touch the master switch,
/// the saved settings or any device profile.
struct HoldToBypassButton: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: model.temporaryBypass ? "speaker.wave.2.fill" : "hand.tap")
            Text(model.temporaryBypass ? "Bypassed — release to restore" : "Hold to Bypass")
                .font(Theme.Typeface.callout.weight(.medium))
        }
        .foregroundStyle(model.temporaryBypass ? Theme.accent : Theme.textPrimary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(model.temporaryBypass ? Theme.accentSoft : Theme.wellBackground,
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(model.temporaryBypass ? Theme.accent.opacity(0.5) : Theme.border))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in model.setTemporaryBypass(true) }
                .onEnded { _ in model.setTemporaryBypass(false) }
        )
        .disabled(!model.settings.eqEnabled || !model.engineState.isActive)
        .opacity(model.settings.eqEnabled && model.engineState.isActive ? 1 : 0.5)
        .help("Hear the unprocessed sound while you hold. The master switch turns the equalizer off for good.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bypass")
        .accessibilityValue(model.temporaryBypass ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.setTemporaryBypass(!model.temporaryBypass) }
    }
}

// MARK: - Levels

struct LevelsSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        InspectorSection("Levels") {
            ClippingLamp(meters: model.meters)
        } content: {
            LevelMetersView(
                isActive: model.engineState.isActive,
                levels: { [model] in model.meterLevels() },
                clipCount: { [model] in model.clipEventCount() },
                onClip: { [model] in model.meters.flashClip() }
            )
            .frame(height: 78)
            .accessibilityLabel("Input and output levels")
        }
    }
}

struct ClippingLamp: View {
    @ObservedObject var meters: MeterModel

    var body: some View {
        ClippingIndicator(isClipping: meters.isClipping)
    }
}
