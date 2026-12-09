import SwiftUI
import Combine
import AuraEQDSP

/// The ten-band graphic equaliser.
struct GraphicEQView: View {
    let gains: [Double]
    let isEnabled: Bool
    var onChange: (Int, Double) -> Void
    @Binding var highlightedFrequency: Double?

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(GraphicEQBands.centreFrequencies.enumerated()), id: \.offset) { index, frequency in
                BandSlider(
                    frequency: frequency,
                    gain: index < gains.count ? gains[index] : 0,
                    isEnabled: isEnabled,
                    onChange: { onChange(index, $0) },
                    onActiveChange: { active in
                        highlightedFrequency = active ? frequency : nil
                    }
                )
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct BandSlider: View {
    let frequency: Double
    let gain: Double
    let isEnabled: Bool
    var onChange: (Double) -> Void
    var onActiveChange: (Bool) -> Void

    var body: some View {
        VStack(spacing: 6) {
            Text(String(format: "%+.1f", gain))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(abs(gain) < 0.05 ? .secondary : .primary)
                .frame(height: 12)

            Slider(
                value: Binding(get: { gain }, set: { onChange($0) }),
                in: GraphicEQBands.gainRange,
                step: 0.5,
                onEditingChanged: onActiveChange
            )
            // A vertical slider is what a graphic EQ looks like, and AppKit's
            // slider is horizontal, so it is rotated. The frame has to be swapped
            // to match or the hit area ends up in the wrong place.
            .rotationEffect(.degrees(-90))
            .frame(width: 150, height: 150)
            .frame(width: 28, height: 150)
            .controlSize(.small)
            .disabled(!isEnabled)

            Text(ResponseGraphView.frequencyLabel(frequency))
                .font(.system(size: 10, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ResponseGraphView.frequencyLabel(frequency)) hertz band")
        .accessibilityValue(String(format: "%+.1f decibels", gain))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.5 : -0.5
            let next = min(max(gain + step, GraphicEQBands.gainRange.lowerBound),
                           GraphicEQBands.gainRange.upperBound)
            onChange(next)
        }
    }
}

/// The parametric filter editor.
struct ParametricEditorView: View {
    let filters: [FilterSpec]
    let isEnabled: Bool
    let sampleRate: Double
    var onChange: ([FilterSpec]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Parametric filters")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(filters.isEmpty ? "None" : "\(filters.count) of \(RealtimeEQKernel.maxSections)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    var updated = filters
                    updated.append(FilterSpec(type: .peaking, frequency: 1_000, gainDB: 0, q: 1))
                    onChange(updated)
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .controlSize(.small)
                .disabled(filters.count >= RealtimeEQKernel.maxSections)
            }

            if filters.isEmpty {
                Text("Parametric filters sit on top of the ten bands and let you place a "
                     + "peak or shelf at any frequency. Imported AutoEQ corrections appear here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(filters.enumerated()), id: \.element.id) { index, filter in
                            FilterRow(
                                filter: filter,
                                isEnabled: isEnabled,
                                onChange: { updated in
                                    var all = filters
                                    all[index] = updated
                                    onChange(all)
                                },
                                onDelete: {
                                    var all = filters
                                    all.remove(at: index)
                                    onChange(all)
                                }
                            )
                        }
                    }
                }
                .frame(maxHeight: 190)
            }
        }
    }
}

private struct FilterRow: View {
    let filter: FilterSpec
    let isEnabled: Bool
    var onChange: (FilterSpec) -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { filter.isEnabled },
                set: { var copy = filter; copy.isEnabled = $0; onChange(copy) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help("Bypass this filter")

            Picker("", selection: Binding(
                get: { filter.type },
                set: { var copy = filter; copy.type = $0; onChange(copy) }
            )) {
                ForEach(FilterType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .labelsHidden()
            .frame(width: 100)

            NumericField(
                label: "Hz",
                value: filter.frequency,
                range: FilterSpec.frequencyRange,
                format: "%.0f",
                width: 56
            ) { var copy = filter; copy.frequency = $0; onChange(copy) }

            NumericField(
                label: "dB",
                value: filter.gainDB,
                range: FilterSpec.gainRange,
                format: "%+.1f",
                width: 50
            ) { var copy = filter; copy.gainDB = $0; onChange(copy) }
            .disabled(!filter.type.usesGain)
            .opacity(filter.type.usesGain ? 1 : 0.35)

            NumericField(
                label: "Q",
                value: filter.q,
                range: FilterSpec.qRange,
                format: "%.2f",
                width: 48
            ) { var copy = filter; copy.q = $0; onChange(copy) }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove this filter")
        }
        .controlSize(.small)
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 5))
        .opacity(filter.isEnabled && isEnabled ? 1 : 0.5)
    }
}

/// A small labelled numeric field that commits on return or focus loss and clamps
/// anything out of range, so a typo cannot reach the filter designer.
private struct NumericField: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let format: String
    let width: CGFloat
    var onCommit: (Double) -> Void

    /// Holds the in-progress text. An observable object rather than `@State`,
    /// because `@State` is a macro whose plugin ships only with Xcode.
    @StateObject private var buffer = TextBuffer()
    @FocusState private var isFocused: Bool

    private var text: String {
        get { buffer.text }
        nonmutating set { buffer.text = newValue }
    }

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: Binding(get: { buffer.text }, set: { buffer.text = $0 }))
                .focused($isFocused)
                .frame(width: width)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 11, design: .monospaced))
                .onSubmit(commit)
                .onChange(of: isFocused) { _, focused in
                    if focused { text = String(format: format, value) } else { commit() }
                }
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .onAppear { text = String(format: format, value) }
        .onChange(of: value) { _, newValue in
            if !isFocused { text = String(format: format, newValue) }
        }
    }

    private func commit() {
        guard let parsed = Double(text.replacingOccurrences(of: ",", with: ".")) else {
            text = String(format: format, value)
            return
        }
        let clamped = min(max(parsed, range.lowerBound), range.upperBound)
        text = String(format: format, clamped)
        onCommit(clamped)
    }
}


/// A one-field observable box, standing in for `@State` on a String.
private final class TextBuffer: ObservableObject {
    @Published var text: String = ""
}
