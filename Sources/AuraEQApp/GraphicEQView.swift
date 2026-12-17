import SwiftUI
import AppKit
import AuraEQDSP
import AuraEQCore

/// The ten-band graphic equaliser.
struct GraphicEQView: View {
    let gains: [Double]
    let isEnabled: Bool
    var onChange: (Int, Double) -> Void
    @Binding var highlightedBand: Int?

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(GraphicEQBands.centreFrequencies.enumerated()), id: \.offset) { index, frequency in
                BandSlider(
                    frequency: frequency,
                    gain: index < gains.count ? gains[index] : 0,
                    isEnabled: isEnabled,
                    isHighlighted: highlightedBand == index,
                    onChange: { onChange(index, $0) },
                    onActiveChange: { active in highlightedBand = active ? index : nil }
                )
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// One vertical band control.
///
/// Drag to move (Option for a tenth of the speed), arrow keys for 0.5 dB steps
/// (Option + arrow for 0.1 dB), Delete or a double-click to reset to 0 dB, and a
/// click on the value to type an exact number.
struct BandSlider: View {
    let frequency: Double
    let gain: Double
    let isEnabled: Bool
    var isHighlighted = false
    var onChange: (Double) -> Void
    var onActiveChange: (Bool) -> Void

    @FocusState private var isFocused: Bool
    @StateObject private var dragStart = Box<Double?>(nil)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let trackHeight: CGFloat = 156
    private let range = GraphicEQBands.gainRange

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            NumericField(
                value: gain, range: range, format: "%+.1f", width: 36,
                accessibilityName: "\(frequencyLabel) hertz gain", onCommit: onChange)
                .disabled(!isEnabled)

            track
                .frame(width: 30, height: Self.trackHeight)
                .focusable(isEnabled)
                .focused($isFocused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow, .delete, .deleteForward],
                            phases: [.down, .repeat]) { press in
                    guard isEnabled else { return .ignored }
                    switch press.key {
                    case .delete, .deleteForward:
                        onChange(0)
                    default:
                        let fine = press.modifiers.contains(.option)
                        let step = fine ? GainAdjustment.fineStep : GainAdjustment.coarseStep
                        onChange(GainAdjustment.adjusted(gain, by: press.key == .upArrow ? step : -step, in: range))
                    }
                    return .handled
                }
                .onChange(of: isFocused) { _, focused in onActiveChange(focused) }

            Text(frequencyLabel)
                .font(Theme.Typeface.micro.monospacedDigit())
                .foregroundStyle(isHighlighted ? Theme.accent : Theme.textSecondary)
        }
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(frequencyLabel) hertz band")
        .accessibilityValue(String(format: "%+.1f decibels", gain))
        .accessibilityHint("Adjustable. Double-click resets to zero.")
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            let step = direction == .increment ? GainAdjustment.coarseStep : -GainAdjustment.coarseStep
            onChange(GainAdjustment.adjusted(gain, by: step, in: range))
        }
        .help("\(frequencyLabel) Hz: drag, or use the arrow keys. Option for fine steps. Double-click to reset.")
    }

    private var frequencyLabel: String { ResponseScale.frequencyLabel(frequency) }

    private var fraction: CGFloat {
        CGFloat((gain - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    private var track: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let midX = geometry.size.width / 2
            let thumbY = height * (1 - fraction)
            let zeroY = height / 2
            ZStack(alignment: .topLeading) {
                // Rail
                Capsule()
                    .fill(Theme.wellBackground)
                    .overlay(Capsule().strokeBorder(Theme.border))
                    .frame(width: 6, height: height)
                    .position(x: midX, y: height / 2)
                // Tick marks at ±12, ±6, 0
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { tick in
                    Rectangle()
                        .fill(Theme.textTertiary.opacity(tick == 0.5 ? 0.7 : 0.35))
                        .frame(width: tick == 0.5 ? 14 : 8, height: 1)
                        .position(x: midX, y: height * tick)
                }
                // Fill from 0 dB to the value
                Capsule()
                    .fill(Theme.accentGradient)
                    .frame(width: 4, height: max(0, abs(thumbY - zeroY)))
                    .position(x: midX, y: (thumbY + zeroY) / 2)
                    .opacity(abs(gain) < 0.05 ? 0 : 1)
                // Thumb
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.panelBackground)
                    .overlay(RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(isFocused || isHighlighted ? Theme.accent : Theme.border,
                                      lineWidth: isFocused || isHighlighted ? 2 : 1))
                    .overlay(Rectangle().fill(Theme.accent).frame(width: 12, height: 1.5))
                    .frame(width: 24, height: 12)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .position(x: midX, y: thumbY)
            }
            .animation(dragStart.value == nil ? Motion.standard(reduceMotion) : nil, value: gain)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        guard isEnabled else { return }
                        if dragStart.value == nil {
                            dragStart.value = gain
                            isFocused = true
                            onActiveChange(true)
                        }
                        onChange(GainAdjustment.dragged(
                            from: dragStart.value ?? gain,
                            deltaY: value.translation.height,
                            height: height,
                            fine: NSEvent.modifierFlags.contains(.option),
                            in: range))
                    }
                    .onEnded { _ in
                        dragStart.value = nil
                        if !isFocused { onActiveChange(false) }
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { if isEnabled { onChange(0) } })
            .simultaneousGesture(TapGesture(count: 1).onEnded { if isEnabled { isFocused = true } })
        }
    }
}

// MARK: - Parametric editor

/// The parametric filter list. Rows edit the selected preset's own filters only.
struct ParametricEditorView: View {
    let filters: [FilterSpec]
    let isEnabled: Bool
    @Binding var selectedFilterID: UUID?
    var onChange: ([FilterSpec]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text(filters.isEmpty ? "No filters" : "\(filters.count) of \(RealtimeEQKernel.maxSections - GraphicEQBands.count) filters")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button {
                    let filter = FilterSpec(type: .peaking, frequency: 1_000, gainDB: 0, q: 1)
                    onChange(filters + [filter])
                    selectedFilterID = filter.id
                } label: {
                    Label("Add Filter", systemImage: "plus")
                }
                .controlSize(.small)
                .disabled(!isEnabled || filters.count >= RealtimeEQKernel.maxSections - GraphicEQBands.count)
                .help("Add a peaking filter at 1 kHz")
            }

            if filters.isEmpty {
                Text("Parametric filters sit on top of the ten bands and place a peak, shelf or cut at any "
                     + "frequency. Imported AutoEQ profiles land here. Drag a point on the graph to move a filter.")
                    .font(Theme.Typeface.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, Theme.Spacing.s)
            } else {
                HStack(spacing: Theme.Spacing.s) {
                    Text("").frame(width: 18)
                    Text("Type").frame(width: 104, alignment: .leading)
                    Text("Frequency").frame(width: 92, alignment: .trailing)
                    Text("Gain").frame(width: 80, alignment: .trailing)
                    Text("Q").frame(width: 60, alignment: .trailing)
                    Spacer()
                }
                .font(Theme.Typeface.micro)
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, Theme.Spacing.s)

                VStack(spacing: 4) {
                    ForEach(filters) { filter in
                        FilterRow(
                            filter: filter,
                            isEnabled: isEnabled,
                            isSelected: filter.id == selectedFilterID,
                            onSelect: { selectedFilterID = filter.id },
                            onChange: { updated in
                                onChange(filters.map { $0.id == updated.id ? updated : $0 })
                            },
                            onDelete: {
                                onChange(filters.filter { $0.id != filter.id })
                                if selectedFilterID == filter.id { selectedFilterID = nil }
                            }
                        )
                    }
                }
            }
        }
    }
}

private struct FilterRow: View {
    let filter: FilterSpec
    let isEnabled: Bool
    let isSelected: Bool
    var onSelect: () -> Void
    var onChange: (FilterSpec) -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Toggle("", isOn: Binding(
                get: { filter.isEnabled },
                set: { var copy = filter; copy.isEnabled = $0; onChange(copy) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .frame(width: 18)
            .help(filter.isEnabled ? "Turn this filter off" : "Turn this filter on")
            .accessibilityLabel("Filter enabled")

            Picker("", selection: Binding(
                get: { filter.type },
                set: { var copy = filter; copy.type = $0; onChange(copy) }
            )) {
                ForEach(FilterType.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .frame(width: 104)
            .accessibilityLabel("Filter type")

            NumericField(value: filter.frequency, range: FilterSpec.frequencyRange, format: "%.0f",
                         width: 58, unit: "Hz", accessibilityName: "Frequency") {
                var copy = filter; copy.frequency = $0; onChange(copy)
            }
            .frame(width: 92, alignment: .trailing)

            NumericField(value: filter.gainDB, range: FilterSpec.gainRange, format: "%+.1f",
                         width: 48, unit: "dB", accessibilityName: "Gain") {
                var copy = filter; copy.gainDB = $0; onChange(copy)
            }
            .frame(width: 80, alignment: .trailing)
            .disabled(!filter.type.usesGain)
            .opacity(filter.type.usesGain ? 1 : 0.35)

            NumericField(value: filter.q, range: FilterSpec.qRange, format: "%.2f",
                         width: 46, unit: "Q", showsUnit: false, accessibilityName: "Q") {
                var copy = filter; copy.q = $0; onChange(copy)
            }
            .frame(width: 60, alignment: .trailing)

            Spacer(minLength: 0)

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.textSecondary)
            .help("Remove this filter")
            .accessibilityLabel("Remove filter")
        }
        .controlSize(.small)
        .padding(.vertical, 5)
        .padding(.horizontal, Theme.Spacing.s)
        .background(isSelected ? Theme.accentSoft : Theme.wellBackground,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.small))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small)
            .strokeBorder(isSelected ? Theme.accent.opacity(0.5) : .clear))
        .opacity(filter.isEnabled && isEnabled ? 1 : 0.55)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .disabled(!isEnabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(filter.type.displayName) filter at \(Int(filter.frequency)) hertz")
    }
}

/// A numeric field that commits on Return or focus loss and clamps anything out
/// of range, so a typo cannot reach the filter designer.
struct NumericField: View {
    let value: Double
    let range: ClosedRange<Double>
    let format: String
    let width: CGFloat
    var unit: String?
    var showsUnit = true
    var accessibilityName: String
    var onCommit: (Double) -> Void

    @StateObject private var buffer = Box("")
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 3) {
            TextField("", text: Binding(get: { buffer.value }, set: { buffer.value = $0 }))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .font(Theme.Typeface.value)
                .foregroundStyle(Theme.textPrimary)
                .focused($isFocused)
                .frame(width: width)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(isFocused ? Theme.panelBackground : .clear,
                            in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isFocused ? Theme.accent : .clear, lineWidth: 1))
                .onSubmit(commit)
                .onChange(of: isFocused) { _, focused in
                    if focused { buffer.value = String(format: format, value) } else { commit() }
                }
                .accessibilityLabel(accessibilityName)
            if let unit, showsUnit {
                Text(unit)
                    .font(Theme.Typeface.micro)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize()
            }
        }
        .onAppear { buffer.value = String(format: format, value) }
        .onChange(of: value) { _, newValue in
            if !isFocused { buffer.value = String(format: format, newValue) }
        }
    }

    private func commit() {
        guard let parsed = Double(buffer.value.replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)) else {
            buffer.value = String(format: format, value)
            return
        }
        let clamped = min(max(parsed, range.lowerBound), range.upperBound)
        buffer.value = String(format: format, clamped)
        if abs(clamped - value) > 1e-9 { onCommit(clamped) }
    }
}
