import SwiftUI
import AuraEQDSP

/// A peak and RMS meter.
///
/// Shows only what the audio thread measured. When the engine is not running the
/// meter reads nothing at all rather than animating, because a moving meter with
/// no audio behind it is a lie about the state of the system.
struct LevelMeterView: View {
    let level: LevelReading
    let isActive: Bool
    var label: String

    /// −60 dBFS at the bottom, 0 at the top.
    private static let floorDB = -60.0

    private func position(_ decibels: Double) -> Double {
        guard decibels > Self.floorDB else { return 0 }
        return min(1, (decibels - Self.floorDB) / -Self.floorDB)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(.quaternary.opacity(0.5))
                    if isActive {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.tint)
                            .frame(width: geometry.size.width * position(level.rmsDB))
                        // Peak as a thin line, so peak and average are not confused.
                        RoundedRectangle(cornerRadius: 1)
                            .fill(level.peakDB > -0.2 ? Color.orange : Color.primary.opacity(0.55))
                            .frame(width: 2)
                            .offset(x: max(0, geometry.size.width * position(level.peakDB) - 2))
                    }
                }
            }
            .frame(height: 6)
            Text(isActive ? String(format: "%.1f dBFS peak", level.peakDB) : "—")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
                .animation(nil, value: level.peakDB)
        }
    }
}

/// Lights only when the engine measured a sample that would have exceeded full
/// scale. Entering the soft-clip knee is not clipping and does not light it.
struct ClippingIndicator: View {
    let isClipping: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isClipping ? Color.red : Color.secondary.opacity(0.3))
                .frame(width: 7, height: 7)
            Text("Clip")
                .font(.caption2)
                .foregroundStyle(isClipping ? .primary : .secondary)
        }
        .help(isClipping
              ? "A sample exceeded full scale. Lower the preamp, or turn the automatic preamp on."
              : "No sample has exceeded full scale.")
    }
}
