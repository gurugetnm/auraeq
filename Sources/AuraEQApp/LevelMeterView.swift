import SwiftUI
import AppKit
import AuraEQDSP

/// Input and output peak/RMS meters, drawn with Core Animation layers.
///
/// Not SwiftUI views on purpose. Measured on 2026-12-17 on an M5: publishing
/// meter readings through SwiftUI cost 67% of a core when they lived on the app
/// model, and still 7% once isolated in their own object, because any change in
/// an `NSHostingView` runs a layout pass over the whole window. This view moves
/// its own layers from its own timer, so a meter tick never reaches SwiftUI.
///
/// The timer runs only while the view is in a window that is at least partly
/// visible. It shows only what the audio thread measured: when the engine is not
/// running the bars are empty and the readout says so, rather than animating
/// with no audio behind them.
struct LevelMetersView: NSViewRepresentable {
    let isActive: Bool
    let levels: () -> (input: LevelReading, output: LevelReading)
    let clipCount: () -> UInt64
    let onClip: () -> Void

    func makeNSView(context: Context) -> MeterLayerView {
        let view = MeterLayerView()
        update(view)
        return view
    }

    func updateNSView(_ view: MeterLayerView, context: Context) {
        update(view)
    }

    private func update(_ view: MeterLayerView) {
        view.isActive = isActive
        view.levels = levels
        view.clipCount = clipCount
        view.onClip = onClip
    }
}

final class MeterLayerView: NSView {
    var isActive = false { didSet { if isActive != oldValue { refresh(force: true) } } }
    var levels: (() -> (input: LevelReading, output: LevelReading))?
    var clipCount: (() -> UInt64)?
    var onClip: (() -> Void)?

    private struct Row {
        let label = CATextLayer()
        let track = CALayer()
        let rms = CALayer()
        let peak = CALayer()
        let value = CATextLayer()
        var lastText = ""
    }

    private var rows = [Row(), Row()]
    private var timer: Timer?
    private var tick = 0
    private var lastClipCount: UInt64?
    private var occlusionObserver: NSObjectProtocol?

    /// −60 dBFS at the left, 0 at the right.
    private static let floorDB = -60.0
    private static let rowHeight: CGFloat = 34
    private static let rowSpacing: CGFloat = 10

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for (index, name) in ["Input", "Output"].enumerated() {
            let row = rows[index]
            row.label.string = name
            row.label.fontSize = 10
            row.value.font = NSFont.monospacedSystemFont(ofSize: 9, weight: .regular)
            row.value.fontSize = 9
            row.track.cornerRadius = 3
            row.rms.cornerRadius = 3
            row.peak.cornerRadius = 1
            for layer in [row.label, row.track, row.rms, row.peak, row.value] as [CALayer] {
                layer.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(),
                                 "backgroundColor": NSNull(), "hidden": NSNull()]
                self.layer?.addSublayer(layer)
            }
        }
        applyColours()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric,
               height: Self.rowHeight * 2 + Self.rowSpacing)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColours()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for row in rows { row.label.contentsScale = scale; row.value.contentsScale = scale }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateTimer() }
            }
        }
        viewDidChangeBackingProperties()
        updateTimer()
    }

    private func updateTimer() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        if visible, timer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(force: false) }
            }
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            refresh(force: true)
        } else if !visible, let timer {
            timer.invalidate()
            self.timer = nil
        }
    }

    /// Whether the meter is currently polling, for diagnostics.
    var isPolling: Bool { timer != nil }

    override func layout() {
        super.layout()
        refresh(force: true)
    }

    private func applyColours() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for row in rows {
                row.label.foregroundColor = NSColor.secondaryLabelColor.cgColor
                row.value.foregroundColor = NSColor.tertiaryLabelColor.cgColor
                row.track.backgroundColor = Theme.dynamicNSColor(dark: 0x15151D, light: 0xEDEDF2).cgColor
                row.rms.backgroundColor = Theme.accentNS.cgColor
            }
        }
    }

    private func position(_ decibels: Double) -> CGFloat {
        guard decibels > Self.floorDB else { return 0 }
        return CGFloat(min(1, (decibels - Self.floorDB) / -Self.floorDB))
    }

    private func refresh(force: Bool) {
        tick &+= 1
        let readings: [LevelReading]
        if isActive, let levels {
            let current = levels()
            readings = [current.input, current.output]
        } else {
            readings = [.silent, .silent]
        }
        if isActive, let clipCount {
            let count = clipCount()
            if let lastClipCount, count != lastClipCount { onClip?() }
            lastClipCount = count
        }

        let width = bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in rows.indices {
            let top = CGFloat(index) * (Self.rowHeight + Self.rowSpacing)
            let row = rows[index]
            let reading = readings[index]
            row.label.frame = CGRect(x: 0, y: top, width: width, height: 12)
            row.track.frame = CGRect(x: 0, y: top + 15, width: width, height: 6)
            row.rms.isHidden = !isActive
            row.peak.isHidden = !isActive
            row.rms.frame = CGRect(x: 0, y: top + 15, width: width * position(reading.rmsDB), height: 6)
            let peakX = max(0, width * position(reading.peakDB) - 2)
            row.peak.frame = CGRect(x: peakX, y: top + 15, width: 2, height: 6)
            // Peak tick: the secondary accent normally, amber within 0.2 dB of full
            // scale. Resolved against the view's own appearance.
            var peakColour = Theme.accentSecondaryNS.cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance {
                peakColour = (reading.peakDB > -0.2 ? Theme.warningNS : Theme.accentSecondaryNS).cgColor
            }
            row.peak.backgroundColor = peakColour
            row.value.frame = CGRect(x: 0, y: top + 23, width: width, height: 11)
            // The number changes at a readable rate, not at the bars' rate.
            if force || tick % 3 == 0 {
                let text = !isActive ? "Engine not running"
                    : (reading.peakDB <= -90 ? "Silence" : String(format: "%.1f dBFS peak", reading.peakDB))
                if text != row.lastText {
                    row.value.string = text
                    rows[index].lastText = text
                }
            }
        }
        CATransaction.commit()
    }

    deinit {
        timer?.invalidate()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
    }
}

/// Lights only when the engine measured a sample that would have exceeded full
/// scale. Entering the soft-clip knee is not clipping and does not light it.
struct ClippingIndicator: View {
    let isClipping: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isClipping ? Theme.error : Theme.textTertiary.opacity(0.4))
                .frame(width: 7, height: 7)
            Text("Clip")
                .font(Theme.Typeface.micro)
                .foregroundStyle(isClipping ? Theme.error : Theme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isClipping ? "Clipping detected" : "No clipping")
        .help(isClipping
              ? "A sample exceeded full scale. Lower the preamp, or turn the automatic preamp on."
              : "No sample has exceeded full scale.")
    }
}
