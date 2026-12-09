import SwiftUI
import AuraEQDSP

/// The frequency-response curve.
///
/// Drawn from the same `FrequencyResponse` code the engine uses to compute its
/// preamp, so the curve cannot disagree with what is actually being applied. The
/// preamp is included, which is why a big boost shows the curve sitting below 0 dB
/// rather than above it — that is the honest picture of what reaches the output.
struct ResponseGraphView: View {
    let configuration: EQConfiguration
    let sampleRate: Double
    /// Highlighted band centre, while a slider is being dragged.
    var highlightedFrequency: Double?

    private static let minimumFrequency = 20.0
    private static let maximumFrequency = 20_000.0
    private static let decibelRange = 18.0

    private static let gridFrequencies: [Double] = [20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 20_000]
    private static let gridDecibels: [Double] = [-12, -6, 0, 6, 12]

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Frequency response")
        .accessibilityValue(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        let probes = [60.0, 250.0, 1_000.0, 4_000.0, 12_000.0]
        let curve = FrequencyResponse.curveDB(
            configuration: configuration, frequencies: probes, sampleRate: sampleRate)
        return zip(probes, curve)
            .map { "\(Self.frequencyLabel($0.0)): \(String(format: "%+.1f", $0.1)) dB" }
            .joined(separator: ", ")
    }

    // MARK: Drawing

    private func x(for frequency: Double, width: Double) -> Double {
        let lower = log10(Self.minimumFrequency)
        let upper = log10(Self.maximumFrequency)
        return (log10(frequency) - lower) / (upper - lower) * width
    }

    private func y(for decibels: Double, height: Double) -> Double {
        let clamped = min(max(decibels, -Self.decibelRange), Self.decibelRange)
        return height / 2 - (clamped / Self.decibelRange) * (height / 2)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let width = size.width
        let height = size.height
        guard width > 1, height > 1 else { return }

        // Grid
        for frequency in Self.gridFrequencies {
            let position = x(for: frequency, width: width)
            var path = Path()
            path.move(to: CGPoint(x: position, y: 0))
            path.addLine(to: CGPoint(x: position, y: height))
            context.stroke(path, with: .color(.secondary.opacity(0.15)), lineWidth: 1)
            context.draw(
                Text(Self.frequencyLabel(frequency))
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(.secondary),
                at: CGPoint(x: position, y: height - 7),
                anchor: frequency == Self.minimumFrequency ? .bottomLeading
                    : (frequency == Self.maximumFrequency ? .bottomTrailing : .bottom)
            )
        }
        for decibels in Self.gridDecibels {
            let position = y(for: decibels, height: height)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: position))
            path.addLine(to: CGPoint(x: width, y: position))
            let isZero = decibels == 0
            context.stroke(
                path,
                with: .color(.secondary.opacity(isZero ? 0.4 : 0.12)),
                lineWidth: isZero ? 1 : 1
            )
            if !isZero {
                context.draw(
                    Text(String(format: "%+.0f", decibels))
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(.secondary),
                    at: CGPoint(x: 4, y: position),
                    anchor: .leading
                )
            }
        }

        // The curve. One sample per horizontal point, so the drawing resolution and
        // the analysis resolution are the same and no detail is invented.
        let pointCount = max(2, Int(width))
        let frequencies = FrequencyResponse.logSpacedFrequencies(
            from: Self.minimumFrequency, to: Self.maximumFrequency, count: pointCount)
        let curve = FrequencyResponse.curveDB(
            configuration: configuration, frequencies: frequencies, sampleRate: sampleRate)

        var line = Path()
        var fill = Path()
        fill.move(to: CGPoint(x: 0, y: y(for: 0, height: height)))
        for (index, frequency) in frequencies.enumerated() {
            let point = CGPoint(x: x(for: frequency, width: width),
                                y: y(for: curve[index], height: height))
            if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
            fill.addLine(to: point)
        }
        fill.addLine(to: CGPoint(x: width, y: y(for: 0, height: height)))
        fill.closeSubpath()

        let enabled = configuration.isEnabled
        let accent: Color = enabled ? .accentColor : .secondary
        context.fill(fill, with: .linearGradient(
            Gradient(colors: [accent.opacity(enabled ? 0.22 : 0.08), accent.opacity(0.02)]),
            startPoint: .zero,
            endPoint: CGPoint(x: 0, y: height)
        ))
        context.stroke(line, with: .color(accent), lineWidth: 2)

        if let highlightedFrequency {
            let position = x(for: highlightedFrequency, width: width)
            var path = Path()
            path.move(to: CGPoint(x: position, y: 0))
            path.addLine(to: CGPoint(x: position, y: height))
            context.stroke(path, with: .color(.accentColor.opacity(0.5)), lineWidth: 1.5)
        }
    }

    static func frequencyLabel(_ frequency: Double) -> String {
        if frequency >= 1_000 {
            let kilohertz = frequency / 1_000
            return kilohertz == kilohertz.rounded()
                ? "\(Int(kilohertz))k"
                : String(format: "%.1fk", kilohertz)
        }
        return "\(Int(frequency))"
    }
}
