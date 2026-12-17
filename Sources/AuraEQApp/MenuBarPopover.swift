import SwiftUI
import AppKit
import AuraEQDSP
import AuraEQCore

/// The menu bar popover: enough to run AuraEQ day to day without the window.
struct MenuBarPopover: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let status = model.engineStatus
        VStack(alignment: .leading, spacing: 0) {
            header(status)
            Divider()
            if status.isEqualizerUnlocked {
                presets
                Divider()
                preamp
                Divider()
            } else {
                locked(status)
                Divider()
            }
            footer
        }
        .frame(width: 310)
        .background(Theme.windowBackground)
        .tint(Theme.accent)
    }

    // MARK: Header

    private func header(_ status: EngineStatus) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack {
                Wordmark()
                Spacer()
                Toggle("Equalizer", isOn: Binding(
                    get: { model.settings.eqEnabled },
                    set: { model.setEQEnabled($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!model.engineState.isActive || !status.isEqualizerUnlocked)
                .help("Turn the equalizer on or off. Off passes audio through unchanged.")
                .accessibilityLabel("Equalizer")
            }
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: model.deviceState.device?.transport.symbolName ?? "speaker.slash")
                    .foregroundStyle(Theme.accent)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.deviceState.displayName)
                        .font(Theme.Typeface.callout.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(model.deviceState.device?.transport.displayName ?? "No output")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                EngineStatusLabel(status: status)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(Theme.Spacing.l)
    }

    // MARK: Presets

    private var presets: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Eyebrow("Preset")
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.m)
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(model.offeredPresets) { preset in
                        PresetRow(preset: preset, isSelected: preset.id == model.selectedPreset.id) {
                            model.select(presetID: preset.id)
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.s)
            }
            // A ScrollView in a menu bar window has no ideal height and collapses,
            // so size it to its rows, up to about seven of them.
            .frame(height: min(CGFloat(model.offeredPresets.count) * 29, 7 * 29))
            .padding(.bottom, Theme.Spacing.s)
        }
    }

    // MARK: Preamp and bypass

    private var preamp: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Eyebrow("Preamp")
                Spacer()
                Toggle("Auto", isOn: Binding(
                    get: { model.settings.automaticPreamp },
                    set: { model.settings.automaticPreamp = $0; model.applyConfiguration() }))
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("Set the preamp automatically")
            }
            LabeledSlider(
                title: model.settings.automaticPreamp ? "Auto" : "Manual",
                value: Binding(get: { model.settings.automaticPreamp ? model.effectivePreampDB : model.manualPreampDB },
                               set: { model.manualPreampDB = $0; model.applyConfiguration() }),
                range: EQConfiguration.preampRange,
                step: 0.5,
                display: String(format: "%+.1f dB", model.effectivePreampDB))
            .disabled(model.settings.automaticPreamp)
            HoldToBypassButton(model: model)
        }
        .padding(Theme.Spacing.l)
    }

    private func locked(_ status: EngineStatus) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(status.title)
                .font(Theme.Typeface.callout.weight(.semibold))
            Text("AuraEQ only equalizes once it has confirmed it can hear system audio. Finish the audio check in the window.")
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Set Up AuraEQ…") { openMain() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(Theme.Spacing.l)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Button("Open AuraEQ") { openMain() }
                .keyboardShortcut("o")
            Spacer()
            Button("Quit AuraEQ") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .font(Theme.Typeface.callout)
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.m)
    }

    private func openMain() {
        openWindow(id: "main")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

private struct PresetRow: View {
    let preset: Preset
    let isSelected: Bool
    var action: () -> Void
    @StateObject private var hovering = Box(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)
                Text(preset.name)
                    .font(Theme.Typeface.callout)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                ProvenanceBadge(provenance: preset.provenance)
            }
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 5)
            .background(isSelected ? Theme.accentSoft : (hovering.value ? Theme.panelBackground : .clear),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
        .accessibilityLabel("\(preset.name), \(preset.provenance.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
