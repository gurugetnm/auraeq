import SwiftUI
import AppKit
import AuraEQDSP
import AuraEQCore

/// A draggable point on the response graph. It stands for one of the selected
/// preset's own bands or filters, identified by band index or `FilterSpec.id`,
/// never by position in the composed chain (which may have the correction layer
/// prepended to it).
struct GraphHandle: Identifiable, Equatable {
    enum Target: Hashable {
        case band(Int)
        case filter(UUID)
    }

    var target: Target
    var frequency: Double
    var gainDB: Double
    var label: String
    var movesHorizontally: Bool
    var movesVertically: Bool
    var isActive: Bool

    var id: Target { target }
}

/// The frequency-response graph.
///
/// The curve is computed by `FrequencyResponse` from the configuration the engine
/// is running, preamp included, so it cannot disagree with what is applied. It
/// is sampled at 512 log-spaced points, about 170 a decade, which resolves even a
/// Q 24 notch.
struct ResponseGraphView: View {
    let configuration: EQConfiguration
    let sampleRate: Double
    var handles: [GraphHandle] = []
    var isInteractive = true
    var highlightedTarget: GraphHandle.Target?
    /// Changes when the curve should animate to its new shape (a preset switch),
    /// and stays the same during a drag so the curve follows the pointer exactly.
    var animationKey: AnyHashable = 0
    var onDrag: (GraphHandle.Target, Double, Double) -> Void = { _, _, _ in }
    var onSelect: (GraphHandle.Target?) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var drag = Box<DragStart?>(nil)

    struct DragStart {
        var target: GraphHandle.Target
        var point: CGPoint
    }

    static let pointCount = 512
    static let decibelRange = 15.0
    private static let leftInset: CGFloat = 34
    private static let bottomInset: CGFloat = 22
    private static let frequencies = FrequencyResponse.logSpacedFrequencies(
        from: ResponseScale.minimumFrequency, to: ResponseScale.maximumFrequency, count: pointCount)

    var body: some View {
        let curve = FrequencyResponse.curveDB(
            configuration: configuration, frequencies: Self.frequencies, sampleRate: sampleRate)
        GeometryReader { geometry in
            let plot = CGRect(x: Self.leftInset, y: 8,
                              width: max(1, geometry.size.width - Self.leftInset - 10),
                              height: max(1, geometry.size.height - Self.bottomInset - 8))
            let scale = ResponseScale(width: plot.width, height: plot.height,
                                      decibelRange: Self.decibelRange)
            ZStack(alignment: .topLeading) {
                grid(plot: plot, scale: scale)

                Group {
                    CurveShape(values: CurveValues(curve), decibelRange: Self.decibelRange, filled: true)
                        .fill(LinearGradient(
                            colors: [Theme.accent.opacity(configuration.isEnabled ? 0.22 : 0.06),
                                     Theme.accentSecondary.opacity(0.0)],
                            startPoint: .top, endPoint: .bottom))
                    CurveShape(values: CurveValues(curve), decibelRange: Self.decibelRange, filled: false)
                        .stroke(configuration.isEnabled
                                ? AnyShapeStyle(Theme.accentGradient)
                                : AnyShapeStyle(Theme.textTertiary),
                                style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                }
                .frame(width: plot.width, height: plot.height)
                .offset(x: plot.minX, y: plot.minY)
                .animation(Motion.curve(reduceMotion), value: animationKey)
                .allowsHitTesting(false)

                if let highlighted = handles.first(where: { $0.target == highlightedTarget }) {
                    let x = plot.minX + scale.x(forFrequency: highlighted.frequency)
                    Path { path in
                        path.move(to: CGPoint(x: x, y: plot.minY))
                        path.addLine(to: CGPoint(x: x, y: plot.maxY))
                    }
                    .stroke(Theme.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .allowsHitTesting(false)
                }

                ForEach(handles) { handle in
                    handleView(handle, plot: plot, scale: scale)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onSelect(nil) }
        }
        .background(Theme.wellBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).strokeBorder(Theme.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Frequency response")
        .accessibilityValue(accessibilitySummary)
    }

    // MARK: Grid

    private func grid(plot: CGRect, scale: ResponseScale) -> some View {
        Canvas { context, _ in
            for frequency in ResponseScale.gridFrequencies {
                let x = plot.minX + scale.x(forFrequency: frequency)
                var path = Path()
                path.move(to: CGPoint(x: x, y: plot.minY))
                path.addLine(to: CGPoint(x: x, y: plot.maxY))
                context.stroke(path, with: .color(Theme.gridLine), lineWidth: 1)
                context.draw(
                    Text(ResponseScale.frequencyLabel(frequency) + (frequency == 20 ? " Hz" : ""))
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.textTertiary),
                    at: CGPoint(x: x, y: plot.maxY + 12),
                    anchor: frequency == ResponseScale.minimumFrequency ? .leading
                        : (frequency == ResponseScale.maximumFrequency ? .trailing : .center))
            }
            for decibels in scale.gridDecibels {
                let y = plot.minY + scale.y(forDecibels: decibels)
                var path = Path()
                path.move(to: CGPoint(x: plot.minX, y: y))
                path.addLine(to: CGPoint(x: plot.maxX, y: y))
                let isZero = decibels == 0
                context.stroke(path, with: .color(isZero ? Theme.textTertiary.opacity(0.6) : Theme.gridLine),
                               lineWidth: 1)
                context.draw(
                    Text(decibels == 0 ? "0 dB" : String(format: "%+.0f", decibels))
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.textTertiary),
                    at: CGPoint(x: plot.minX - 6, y: y), anchor: .trailing)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Handles

    private func handleView(_ handle: GraphHandle, plot: CGRect, scale: ResponseScale) -> some View {
        let center = CGPoint(x: plot.minX + scale.x(forFrequency: handle.frequency),
                             y: plot.minY + scale.y(forDecibels: handle.gainDB))
        let isHighlighted = handle.target == highlightedTarget
        let isDragging = drag.value?.target == handle.target
        return ZStack {
            Circle()
                .fill(isHighlighted ? Theme.accent : Theme.panelBackground)
                .frame(width: 13, height: 13)
                .overlay(Circle().strokeBorder(handle.isActive ? Theme.accent : Theme.textTertiary,
                                               lineWidth: 2))
                .overlay(Circle().stroke(Theme.accent.opacity(isHighlighted ? 0.28 : 0), lineWidth: 6)
                    .frame(width: 19, height: 19))
            if isDragging || isHighlighted {
                Text(readout(handle))
                    .font(Theme.Typeface.value)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border))
                    .fixedSize()
                    .offset(y: center.y - plot.minY < 34 ? 24 : -24)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: 26, height: 26)
        .contentShape(Circle())
        .position(center)
        .opacity(isInteractive ? 1 : 0.4)
        .help("\(handle.label): drag to adjust. Hold Option for fine control.")
        .onHover { inside in
            guard isInteractive else { return }
            if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    guard isInteractive else { return }
                    if drag.value?.target != handle.target {
                        drag.value = DragStart(target: handle.target, point: center)
                        onSelect(handle.target)
                    }
                    guard let start = drag.value?.point else { return }
                    let fine = NSEvent.modifierFlags.contains(.option)
                    let factor: CGFloat = fine ? 0.1 : 1
                    let point = CGPoint(x: start.x + value.translation.width * factor,
                                        y: start.y + value.translation.height * factor)
                    let frequency = handle.movesHorizontally
                        ? Self.roundedFrequency(scale.frequency(forX: point.x - plot.minX))
                        : handle.frequency
                    let gain = handle.movesVertically
                        ? GainAdjustment.clampedAndRounded(
                            scale.decibels(forY: point.y - plot.minY),
                            in: -Self.decibelRange...Self.decibelRange)
                        : handle.gainDB
                    onDrag(handle.target, frequency, gain)
                }
                .onEnded { _ in drag.value = nil },
            including: isInteractive ? .all : .none
        )
        .accessibilityElement()
        .accessibilityLabel(handle.label)
        .accessibilityValue(readout(handle))
        .accessibilityAdjustableAction { direction in
            guard isInteractive, handle.movesVertically else { return }
            let step = direction == .increment ? GainAdjustment.coarseStep : -GainAdjustment.coarseStep
            onDrag(handle.target, handle.frequency,
                   GainAdjustment.adjusted(handle.gainDB, by: step, in: -Self.decibelRange...Self.decibelRange))
        }
    }

    private func readout(_ handle: GraphHandle) -> String {
        let frequency = ResponseScale.frequencyLabel(handle.frequency) + " Hz"
        guard handle.movesVertically else { return frequency }
        return frequency + "  " + String(format: "%+.1f dB", handle.gainDB)
    }

    /// Three significant figures: 1 Hz steps below 1 kHz, 10 Hz to 10 kHz, 100 above.
    static func roundedFrequency(_ frequency: Double) -> Double {
        let step: Double = frequency < 1_000 ? 1 : (frequency < 10_000 ? 10 : 100)
        let rounded = (frequency / step).rounded() * step
        return min(max(rounded, FilterSpec.frequencyRange.lowerBound), FilterSpec.frequencyRange.upperBound)
    }

    private var accessibilitySummary: String {
        let probes = [60.0, 250.0, 1_000.0, 4_000.0, 12_000.0]
        let curve = FrequencyResponse.curveDB(
            configuration: configuration, frequencies: probes, sampleRate: sampleRate)
        return zip(probes, curve)
            .map { "\(ResponseScale.frequencyLabel($0.0)) hertz \(String(format: "%+.1f", $0.1)) decibels" }
            .joined(separator: ", ")
    }

    static func frequencyLabel(_ frequency: Double) -> String {
        ResponseScale.frequencyLabel(frequency)
    }
}

// MARK: - Animatable curve

/// The sampled curve as an animatable vector, so a preset switch morphs the
/// curve from the old response to the new one point by point.
struct CurveValues: VectorArithmetic {
    var values: [Double]

    init(_ values: [Double]) { self.values = values }

    static var zero: CurveValues { CurveValues([]) }

    static func + (lhs: CurveValues, rhs: CurveValues) -> CurveValues {
        combine(lhs, rhs, +)
    }

    static func - (lhs: CurveValues, rhs: CurveValues) -> CurveValues {
        combine(lhs, rhs, -)
    }

    private static func combine(_ lhs: CurveValues, _ rhs: CurveValues,
                                _ op: (Double, Double) -> Double) -> CurveValues {
        if lhs.values.isEmpty { return CurveValues(rhs.values.map { op(0, $0) }) }
        if rhs.values.isEmpty { return lhs }
        guard lhs.values.count == rhs.values.count else { return rhs }
        return CurveValues(zip(lhs.values, rhs.values).map(op))
    }

    mutating func scale(by rhs: Double) {
        values = values.map { $0 * rhs }
    }

    var magnitudeSquared: Double {
        values.reduce(0) { $0 + $1 * $1 }
    }
}

struct CurveShape: Shape {
    var values: CurveValues
    let decibelRange: Double
    let filled: Bool

    var animatableData: CurveValues {
        get { values }
        set { values = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let points = values.values
        guard points.count > 1 else { return Path() }
        let scale = ResponseScale(width: rect.width, height: rect.height, decibelRange: decibelRange)
        let step = rect.width / CGFloat(points.count - 1)
        var path = Path()
        let zero = scale.y(forDecibels: 0)
        if filled { path.move(to: CGPoint(x: 0, y: zero)) }
        for (index, value) in points.enumerated() {
            let point = CGPoint(x: CGFloat(index) * step, y: scale.y(forDecibels: value))
            if index == 0 && !filled { path.move(to: point) } else { path.addLine(to: point) }
        }
        if filled {
            path.addLine(to: CGPoint(x: rect.width, y: zero))
            path.closeSubpath()
        }
        return path
    }
}

/// A small, non-interactive response preview for preset cards.
struct MiniResponseView: View {
    let configuration: EQConfiguration
    var sampleRate: Double = 48_000

    private static let frequencies = FrequencyResponse.logSpacedFrequencies(
        from: ResponseScale.minimumFrequency, to: ResponseScale.maximumFrequency, count: 96)

    var body: some View {
        // The preset's own response without preamp, so a preview shows its shape.
        var shape = configuration
        shape.preampMode = .manual
        shape.manualPreampDB = 0
        shape.isEnabled = true
        let curve = FrequencyResponse.curveDB(
            configuration: shape, frequencies: Self.frequencies, sampleRate: sampleRate)
        return ZStack {
            GeometryReader { geometry in
                Path { path in
                    let y = geometry.size.height / 2
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                }
                .stroke(Theme.textTertiary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            CurveShape(values: CurveValues(curve), decibelRange: 12, filled: true)
                .fill(Theme.accent.opacity(0.12))
            CurveShape(values: CurveValues(curve), decibelRange: 12, filled: false)
                .stroke(Theme.accentGradient, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}
