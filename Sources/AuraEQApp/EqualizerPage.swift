import SwiftUI
import AuraEQDSP
import AuraEQCore
import AuraEQAudio

/// The main workspace. Replaced by a status screen until audio capture has been
/// confirmed, or when there is nothing for the equaliser to act on.
struct EqualizerPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel

    var body: some View {
        let status = model.engineStatus
        let shown = model.previewStatusOverride ?? status.kind
        if let screen = StatusScreenKind(shown) {
            ScrollView {
                StatusScreen(model: model, kind: screen)
                    .padding(Theme.Spacing.xxl)
                    .frame(maxWidth: .infinity)
            }
        } else {
            EqualizerWorkspace(model: model, navigation: navigation, status: status)
        }
    }
}

struct EqualizerWorkspace: View {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel
    let status: EngineStatus

    @StateObject private var highlightedBand = Box<Int?>(nil)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var preset: Preset { model.selectedPreset }
    private var editable: Bool { status.isEqualizerUnlocked && model.settings.eqEnabled }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header
                notices
                graphPanel
                editorPanel
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.l)
        }
    }

    // MARK: Header

    private var header: some View {
        PageHeader(title: "Equalizer", subtitle: nil) {
            HStack(spacing: Theme.Spacing.l) {
                EngineStatusLabel(status: status, showDetail: true)
                    .frame(maxWidth: 230, alignment: .leading)
                Divider().frame(height: 26)
                Toggle(isOn: Binding(
                    get: { model.settings.eqEnabled },
                    set: { model.setEQEnabled($0) }
                )) {
                    Text(model.settings.eqEnabled ? "On" : "Off")
                        .font(Theme.Typeface.callout.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 24, alignment: .trailing)
                }
                .toggleStyle(.switch)
                .disabled(!model.engineState.isActive)
                .help(model.engineState.isActive
                      ? "Turn the equalizer on or off (⌘E). Off passes audio through unchanged."
                      : "The audio engine is not running.")
                .accessibilityLabel("Equalizer")
                .accessibilityValue(model.settings.eqEnabled ? "On" : "Off")
            }
        }
    }

    // MARK: Notices

    @ViewBuilder
    private var notices: some View {
        if status.kind == .recovering {
            HStack(spacing: Theme.Spacing.s) {
                ProgressView().controlSize(.small)
                Text("Reconnecting to \(model.deviceState.displayName). Audio plays normally meanwhile.")
                    .font(Theme.Typeface.callout)
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        }
        if let notice = model.outputNotice {
            Notice(text: notice, kind: notice.contains("disconnected") ? .warning : .info,
                   symbol: notice.contains("disconnected") ? "headphones" : "hifispeaker",
                   onDismiss: { model.outputNotice = nil })
        }
        if let note = model.correctionSuppressionNote {
            Notice(text: note, symbol: "info.circle")
        }
        if model.temporaryBypass {
            Notice(text: "Bypassed while you hold the button. Release to hear the equalizer again.",
                   symbol: "speaker.wave.2")
        }
    }

    // MARK: Graph

    private var graphPanel: some View {
        Panel(padding: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                    Text(preset.name)
                        .font(Theme.Typeface.sectionTitle)
                        .foregroundStyle(Theme.textPrimary)
                    ProvenanceBadge(provenance: preset.provenance)
                    if model.appliesCorrection, model.correctionSuppressionNote == nil,
                       let correction = model.activeCorrection {
                        Badge(text: "+ \(correction.modelName) correction", symbol: "ruler",
                              color: Theme.accentSecondary)
                    }
                    Spacer()
                    Text(preampSummary)
                        .font(Theme.Typeface.value)
                        .foregroundStyle(Theme.textSecondary)
                        .help("Preamp applied to the curve shown. The graph includes it.")
                }
                ResponseGraphView(
                    configuration: model.composedConfiguration,
                    sampleRate: model.tapSampleRate ?? 48_000,
                    handles: handles,
                    isInteractive: editable,
                    highlightedTarget: highlightedTarget,
                    animationKey: preset.id,
                    onDrag: handleDrag,
                    onSelect: { target in
                        if case .filter(let id) = target { navigation.selectedFilterID = id }
                        if case .band(let index) = target { highlightedBand.value = index }
                        if target == nil { highlightedBand.value = nil; navigation.selectedFilterID = nil }
                    }
                )
                .frame(minHeight: 240, idealHeight: 290, maxHeight: 340)
                Text(graphCaption)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var preampSummary: String {
        let mode = !model.settings.automaticPreamp ? "Manual"
            : (model.settings.matchPresetVolume ? "Volume-matched" : "Auto")
        return "Preamp \(String(format: "%+.1f dB", model.effectivePreampDB)) · \(mode)"
    }

    private var graphCaption: String {
        var parts = ["The curve is the response AuraEQ is running, preamp included."]
        if navigation.editorMode == .graphic, !preset.configuration.parametricFilters.isEmpty {
            parts.append("It also includes \(preset.configuration.parametricFilters.count) parametric filter(s); switch to Parametric to edit them.")
        } else if navigation.editorMode == .parametric,
                  preset.configuration.graphicGainsDB.contains(where: { abs($0) > 0.001 }) {
            parts.append("It also includes the ten graphic bands; switch to Graphic to edit them.")
        }
        return parts.joined(separator: " ")
    }

    private var highlightedTarget: GraphHandle.Target? {
        switch navigation.editorMode {
        case .graphic: return highlightedBand.value.map { .band($0) }
        case .parametric: return navigation.selectedFilterID.map { .filter($0) }
        }
    }

    /// Handles for the preset's own bands or filters, never the correction layer.
    private var handles: [GraphHandle] {
        switch navigation.editorMode {
        case .graphic:
            return preset.configuration.graphicGainsDB.enumerated().map { index, gain in
                let frequency = GraphicEQBands.centreFrequencies[index]
                return GraphHandle(target: .band(index), frequency: frequency, gainDB: gain,
                                   label: "\(ResponseScale.frequencyLabel(frequency)) hertz band",
                                   movesHorizontally: false, movesVertically: true,
                                   isActive: abs(gain) > 0.001)
            }
        case .parametric:
            return preset.configuration.parametricFilters.map { filter in
                GraphHandle(target: .filter(filter.id), frequency: filter.frequency,
                            gainDB: filter.type.usesGain ? filter.gainDB : 0,
                            label: "\(filter.type.displayName) filter",
                            movesHorizontally: true, movesVertically: filter.type.usesGain,
                            isActive: filter.isEnabled)
            }
        }
    }

    private func handleDrag(_ target: GraphHandle.Target, frequency: Double, gain: Double) {
        switch target {
        case .band(let index):
            highlightedBand.value = index
            model.setGraphicGain(bandIndex: index, to: GainAdjustment.clampedAndRounded(gain))
        case .filter(let id):
            navigation.selectedFilterID = id
            let filters = model.selectedPreset.configuration.parametricFilters.map { filter -> FilterSpec in
                guard filter.id == id else { return filter }
                var copy = filter
                copy.frequency = frequency
                if filter.type.usesGain {
                    copy.gainDB = GainAdjustment.clampedAndRounded(gain, in: FilterSpec.gainRange)
                }
                return copy
            }
            model.updateParametricFilters(filters)
        }
    }

    // MARK: Editors

    private var editorPanel: some View {
        Panel(padding: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                HStack(spacing: Theme.Spacing.m) {
                    Picker("Editor", selection: Binding(
                        get: { navigation.editorMode },
                        set: { mode in withAnimation(Motion.standard(reduceMotion)) { navigation.editorMode = mode } }
                    )) {
                        ForEach(NavigationModel.EditorMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                    .help("Choose which layer to edit. Both layers always apply.")

                    Spacer()

                    switch navigation.editorMode {
                    case .graphic:
                        Button("Reset Bands", systemImage: "arrow.counterclockwise") { model.resetGraphicBands() }
                            .disabled(!editable || !preset.configuration.graphicGainsDB.contains { $0 != 0 })
                            .help("Set all ten bands to 0 dB (⌥⌘R)")
                    case .parametric:
                        Button("Clear Filters", systemImage: "trash") { model.clearParametricFilters() }
                            .disabled(!editable || preset.configuration.parametricFilters.isEmpty)
                            .help("Remove every parametric filter from this preset")
                    }
                }
                .controlSize(.small)

                if preset.isBuiltIn || preset.provenance == .measurementBased {
                    Text("“\(preset.name)” is \(preset.isBuiltIn ? "built in" : "measurement-based"), so your first change creates an editable copy and leaves the original untouched.")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.textTertiary)
                }

                switch navigation.editorMode {
                case .graphic:
                    GraphicEQView(
                        gains: preset.configuration.graphicGainsDB,
                        isEnabled: editable,
                        onChange: { model.setGraphicGain(bandIndex: $0, to: $1) },
                        highlightedBand: Binding(get: { highlightedBand.value },
                                                 set: { highlightedBand.value = $0 }))
                    .transition(.opacity)
                case .parametric:
                    ParametricEditorView(
                        filters: preset.configuration.parametricFilters,
                        isEnabled: editable,
                        selectedFilterID: Binding(get: { navigation.selectedFilterID },
                                                  set: { navigation.selectedFilterID = $0 }),
                        onChange: { model.updateParametricFilters($0) })
                    .transition(.opacity)
                }

                if !model.settings.eqEnabled && status.isEqualizerUnlocked {
                    Text("The equalizer is off. Turn it on to edit.")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }
}
