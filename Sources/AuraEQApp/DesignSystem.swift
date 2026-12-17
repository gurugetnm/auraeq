import SwiftUI
import AppKit
import AuraEQCore

// AuraEQ's design tokens: colour, type, spacing, radii and shadows in one place.
//
// Colours are dynamic `NSColor`s that resolve per appearance, because this project
// builds without Xcode and so without `actool`: there is no asset catalog to hold
// named colours. See docs/ARCHITECTURE.md, ADR 8.

enum Theme {

    // MARK: Colour

    /// Resolve to `dark` under a dark appearance and `light` otherwise.
    static func dynamic(dark: UInt32, light: UInt32) -> Color {
        Color(nsColor: dynamicNSColor(dark: dark, light: light))
    }

    static func dynamicNSColor(dark: UInt32, light: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        }
    }

    static let windowBackground = dynamic(dark: 0x101014, light: 0xF4F4F7)
    static let sidebarBackground = dynamic(dark: 0x15151C, light: 0xECECF1)
    static let panelBackground = dynamic(dark: 0x1C1C25, light: 0xFFFFFF)
    /// A recessed surface inside a panel: graph plots, slider tracks, fields.
    static let wellBackground = dynamic(dark: 0x15151D, light: 0xF1F1F5)
    static let border = dynamic(dark: 0x2C2C38, light: 0xDCDCE4)
    static let gridLine = dynamic(dark: 0x262632, light: 0xE6E6EC)

    /// Violet. Slightly deeper in light mode so text in it stays above 4.5:1.
    static let accent = dynamic(dark: 0x8B5CF6, light: 0x7C3AED)
    static let accentSecondary = dynamic(dark: 0x6366F1, light: 0x4F46E5)
    static let accentNS = dynamicNSColor(dark: 0x8B5CF6, light: 0x7C3AED)
    static let accentSecondaryNS = dynamicNSColor(dark: 0x6366F1, light: 0x4F46E5)
    static let accentSoft = dynamic(dark: 0x2A2240, light: 0xEFE9FE)

    static let textPrimary = dynamic(dark: 0xF5F5F7, light: 0x16161D)
    static let textSecondary = dynamic(dark: 0xA1A1AA, light: 0x5C5C6A)
    static let textTertiary = dynamic(dark: 0x6E6E7A, light: 0x8E8E9A)

    /// Reserved for status that needs attention. Amber 700 in light mode for contrast.
    static let warning = dynamic(dark: 0xF59E0B, light: 0xB45309)
    static let error = dynamic(dark: 0xEF4444, light: 0xDC2626)
    static let warningNS = dynamicNSColor(dark: 0xF59E0B, light: 0xB45309)
    static let errorNS = dynamicNSColor(dark: 0xEF4444, light: 0xDC2626)

    /// The violet-to-indigo gradient, used only on the response curve and on
    /// selected high-value controls.
    static let accentGradient = LinearGradient(
        colors: [accent, accentSecondary], startPoint: .leading, endPoint: .trailing)

    // MARK: Type (SF Pro, the system font)

    enum Typeface {
        static let pageTitle = Font.system(size: 22, weight: .semibold)
        static let sectionTitle = Font.system(size: 13, weight: .semibold)
        static let body = Font.system(size: 13)
        static let callout = Font.system(size: 12)
        static let caption = Font.system(size: 11)
        static let micro = Font.system(size: 10, weight: .medium)
        static let eyebrow = Font.system(size: 10.5, weight: .semibold)
        static let value = Font.system(size: 11, weight: .medium).monospacedDigit()
        static let largeValue = Font.system(size: 15, weight: .semibold).monospacedDigit()
    }

    // MARK: Spacing, 4-point grid

    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 10
        static let large: CGFloat = 14
    }

    enum Shadow {
        /// Panels lift a little in light mode; dark mode relies on borders.
        static let panelColor = dynamic(dark: 0x000000, light: 0x1B1B2A).opacity(0.06)
        static let panelRadius: CGFloat = 6
        static let panelY: CGFloat = 1
    }

    enum Layout {
        static let sidebarWidth: CGFloat = 210
        static let inspectorWidth: CGFloat = 290
        static let minimumContentWidth: CGFloat = 540
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
    }
}

// MARK: - Motion

/// Animations that respect Reduce Motion: nil when the user asked for less motion.
enum Motion {
    static func standard(_ reduce: Bool) -> Animation? {
        reduce ? nil : .snappy(duration: 0.22)
    }
    static func curve(_ reduce: Bool) -> Animation? {
        reduce ? nil : .smooth(duration: 0.32)
    }
}

// MARK: - Components

/// A raised content surface with a hairline border.
struct Panel<Content: View>: View {
    var padding: CGFloat = Theme.Spacing.l
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.large))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.large)
                    .strokeBorder(Theme.border, lineWidth: 1))
            .shadow(color: Theme.Shadow.panelColor, radius: Theme.Shadow.panelRadius,
                    y: Theme.Shadow.panelY)
    }
}

/// Small uppercase label above a group of controls.
struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(Theme.Typeface.eyebrow)
            .tracking(0.6)
            .foregroundStyle(Theme.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A coloured dot for status. Violet when active, neutral otherwise; amber and
/// red only for conditions that need attention.
struct StatusDot: View {
    let tone: EngineStatus.Tone
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(color.opacity(0.35), lineWidth: tone == .active ? 3 : 0)
                .frame(width: size + 5, height: size + 5))
            .accessibilityHidden(true)
    }

    var color: Color {
        switch tone {
        case .active: return Theme.accent
        case .neutral: return Theme.textTertiary
        case .warning: return Theme.warning
        case .error: return Theme.error
        }
    }
}

/// A compact label in a tinted capsule.
struct Badge: View {
    let text: String
    var symbol: String?
    var color: Color = Theme.textSecondary
    var filled = false

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)) }
            Text(text).font(Theme.Typeface.micro)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(color)
        .background(color.opacity(filled ? 0.16 : 0.10), in: Capsule())
        .fixedSize()
    }
}

/// The provenance of a preset, shown the same way everywhere. Measurement-based,
/// by-ear and the user's own must never look alike.
struct ProvenanceBadge: View {
    let provenance: PresetProvenance

    var body: some View {
        Badge(text: label, symbol: symbol, color: color)
            .help(provenance.explanation)
            .accessibilityLabel(provenance.displayName)
    }

    private var label: String {
        switch provenance {
        case .measurementBased: return "Measured"
        case .subjective: return "By ear"
        case .user: return "Custom"
        }
    }

    private var symbol: String {
        switch provenance {
        case .measurementBased: return "ruler"
        case .subjective: return "ear"
        case .user: return "person"
        }
    }

    private var color: Color {
        switch provenance {
        case .measurementBased: return Theme.accentSecondary
        case .subjective: return Theme.textSecondary
        case .user: return Theme.accent
        }
    }
}

/// A one-line notice inside a page.
struct Notice: View {
    enum Kind { case info, warning, error }
    let text: String
    var kind: Kind = .info
    var symbol: String?
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Image(systemName: symbol ?? defaultSymbol)
                .foregroundStyle(color)
                .font(.system(size: 12, weight: .semibold))
                .padding(.top, 1)
            Text(text)
                .font(Theme.Typeface.callout)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.textSecondary)
                .help("Dismiss")
                .accessibilityLabel("Dismiss notice")
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s + 1)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium)
            .strokeBorder(color.opacity(0.22), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch kind {
        case .info: return Theme.accent
        case .warning: return Theme.warning
        case .error: return Theme.error
        }
    }

    private var defaultSymbol: String {
        switch kind {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        }
    }
}

/// A label/value row for facts (never for controls).
struct FactRow: View {
    let label: String
    let value: String
    var mono = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(Theme.Typeface.callout)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: Theme.Spacing.m)
            Text(value)
                .font(mono ? Theme.Typeface.value : Theme.Typeface.callout)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Brand

/// AuraEQ's mark: two interleaved waves under a tapering envelope, violet over
/// indigo. The same geometry is drawn by `Scripts/make-icon.swift` for the app
/// icon and by `MenuBarIcon` for the template menu bar image.
enum AuraWave {
    /// Points of one wave in a unit square (y down), `phase` in cycles.
    static func points(phase: Double, amplitude: Double, count: Int = 96) -> [CGPoint] {
        (0..<count).map { index in
            let x = Double(index) / Double(count - 1)
            let envelope = pow(sin(Double.pi * x), 1.4)
            let y = 0.5 - amplitude * envelope * sin(2 * Double.pi * (1.5 * x + phase))
            return CGPoint(x: x, y: y)
        }
    }

    static func path(in rect: CGRect, phase: Double, amplitude: Double) -> Path {
        var path = Path()
        for (index, point) in points(phase: phase, amplitude: amplitude).enumerated() {
            let mapped = CGPoint(x: rect.minX + point.x * rect.width,
                                 y: rect.minY + point.y * rect.height)
            if index == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        return path
    }
}

struct AuraWaveMark: View {
    var size: CGFloat = 22

    var body: some View {
        Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize).insetBy(dx: canvasSize.width * 0.06,
                                                                       dy: canvasSize.height * 0.1)
            let width = max(1.4, canvasSize.width * 0.085)
            context.stroke(AuraWave.path(in: rect, phase: 0.18, amplitude: 0.30),
                           with: .color(Theme.accentSecondary.opacity(0.85)),
                           style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            context.stroke(AuraWave.path(in: rect, phase: 0, amplitude: 0.42),
                           with: .color(Theme.accent),
                           style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct Wordmark: View {
    var body: some View {
        HStack(spacing: 7) {
            AuraWaveMark(size: 22)
            (Text("Aura").fontWeight(.semibold) + Text("EQ").fontWeight(.regular))
                .font(.system(size: 16))
                .tracking(-0.2)
                .foregroundStyle(Theme.textPrimary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("AuraEQ")
    }
}

/// The monochrome template image for the menu bar, from the same geometry as
/// the app icon. Drawn dimmer when AuraEQ is not equalising.
enum MenuBarIcon {
    static func image(active: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size, flipped: true) { rect in
            let alpha: CGFloat = active ? 1 : 0.45
            let inset = rect.insetBy(dx: 1, dy: 1.5)
            for (phase, amplitude, width, a) in [(0.18, 0.30, 1.3, 0.55), (0.0, 0.44, 1.6, 1.0)] {
                let path = NSBezierPath()
                for (index, point) in AuraWave.points(phase: phase, amplitude: amplitude, count: 48).enumerated() {
                    let mapped = NSPoint(x: inset.minX + point.x * inset.width,
                                         y: inset.minY + point.y * inset.height)
                    if index == 0 { path.move(to: mapped) } else { path.line(to: mapped) }
                }
                path.lineWidth = width
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                NSColor.black.withAlphaComponent(alpha * a).setStroke()
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = active ? "AuraEQ, equalizing" : "AuraEQ, not equalizing"
        return image
    }
}

// MARK: - Engine status presentation

extension AppModel {
    var engineStatus: EngineStatus {
        let condition: EngineCondition
        switch engineState {
        case .stopped: condition = .stopped
        case .starting: condition = .starting
        case .running: condition = .running
        case .bypassed: condition = .bypassed
        case .failed(let reason): condition = .failed(reason)
        }
        return EngineStatus.resolve(.init(
            captureConfirmed: settings.audioCapturePermissionConfirmed,
            captureBlocked: captureBlocked,
            captureCheckInProgress: captureCheckInProgress,
            hasOutputDevice: deviceState.device != nil,
            engine: condition,
            activity: EngineActivityCondition(rawValue: engineActivity.rawValue) ?? .idle))
    }
}

/// Status dot plus title, used in the toolbar, sidebar and popover.
struct EngineStatusLabel: View {
    let status: EngineStatus
    var showDetail = false

    var body: some View {
        HStack(spacing: 7) {
            StatusDot(tone: status.tone)
            VStack(alignment: .leading, spacing: 1) {
                Text(status.title)
                    .font(Theme.Typeface.callout.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                if showDetail {
                    Text(status.detail)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Audio engine: \(status.title). \(status.detail)")
    }
}

extension DeviceTransport {
    var symbolName: String {
        switch self {
        case .bluetooth: return "headphones"
        case .usb: return "cable.connector"
        case .builtIn: return "laptopcomputer"
        case .airPlay: return "airplayaudio"
        case .displayPort: return "display"
        case .virtual: return "waveform"
        case .aggregate: return "square.stack.3d.up"
        case .other: return "hifispeaker"
        }
    }
}

// MARK: - Local state holders
//
// `@State` is a macro whose plugin ships only with Xcode, so views that need a
// scrap of local state hold one of these instead (docs/ARCHITECTURE.md, ADR 6).

final class Box<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}
