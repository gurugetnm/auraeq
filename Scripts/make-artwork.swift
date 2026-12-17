// Render AuraEQ's README banner, GitHub social preview and release card.
//
// Same palette and wave geometry as the app icon (Scripts/make-icon.swift) and
// `AuraWave` in Sources/AuraEQApp/DesignSystem.swift. Run make-icon.swift first:
// the artwork draws the icon from Resources/AppIcon.icns.
//
// Usage: swift Scripts/make-artwork.swift   (writes docs/assets/*.png)
import AppKit
import CoreGraphics
import CoreText

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let assets = root.appendingPathComponent("docs/assets")
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
let version = (try? String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8))?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.0.0"

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

var iconRect = NSRect(x: 0, y: 0, width: 1024, height: 1024)
guard let icon = NSImage(contentsOf: root.appendingPathComponent("Resources/AppIcon.icns")),
      let iconImage = icon.cgImage(forProposedRect: &iconRect, context: nil, hints: nil) else {
    fatalError("run Scripts/make-icon.swift first")
}

/// A canvas in points, y down, rendered at `scale` pixels per point.
func canvas(width: Int, height: Int, scale: CGFloat, draw: (CGContext) -> Void) -> Data {
    let ctx = CGContext(data: nil, width: Int(CGFloat(width) * scale), height: Int(CGFloat(height) * scale),
                        bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.translateBy(x: 0, y: CGFloat(height) * scale)
    ctx.scaleBy(x: scale, y: -scale)
    draw(ctx)
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

func background(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat) {
    let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let graphite = CGGradient(colorsSpace: space,
                              colors: [color(0x1C1C25), color(0x131318), color(0x0D0D11)] as CFArray,
                              locations: [0, 0.6, 1])!
    ctx.drawLinearGradient(graphite, start: CGPoint(x: rect.minX, y: rect.minY),
                           end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
    // Violet and indigo auras.
    for (center, hex, r, a) in [(CGPoint(x: rect.minX + rect.width * 0.22, y: rect.midY), UInt32(0x7C3AED), rect.height * 0.95, CGFloat(0.34)),
                                (CGPoint(x: rect.minX + rect.width * 0.85, y: rect.maxY), UInt32(0x4F46E5), rect.height * 0.9, CGFloat(0.22))] {
        let aura = CGGradient(colorsSpace: space, colors: [color(hex, a), color(hex, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(aura, startCenter: center, startRadius: 0, endCenter: center, endRadius: r, options: [])
    }
    // A faint frequency grid, like the app's response graph.
    ctx.setStrokeColor(color(0xFFFFFF, 0.045))
    ctx.setLineWidth(1)
    let step = rect.height / 8
    var y = rect.minY + step
    while y < rect.maxY { ctx.move(to: CGPoint(x: rect.minX, y: y)); ctx.addLine(to: CGPoint(x: rect.maxX, y: y)); y += step }
    for decade in [20.0, 100, 1_000, 10_000] {
        for multiple in 1...9 {
            let f = decade * Double(multiple)
            guard f >= 20, f <= 20_000 else { continue }
            let x = rect.minX + rect.width * CGFloat(log10(f / 20) / 3)
            ctx.move(to: CGPoint(x: x, y: rect.minY)); ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
    }
    ctx.strokePath()
    ctx.restoreGState()
    // Hairline border.
    ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setStrokeColor(color(0xFFFFFF, 0.08))
    ctx.setLineWidth(1)
    ctx.strokePath()
}

/// A smooth response-curve flourish across the canvas, violet into indigo.
func curve(_ ctx: CGContext, _ rect: CGRect, baseline: CGFloat, amplitude: CGFloat, width: CGFloat, alpha: CGFloat, phase: Double) {
    let path = CGMutablePath()
    let count = 240
    for index in 0..<count {
        let t = Double(index) / Double(count - 1)
        let shape = 0.9 * exp(-pow((t - 0.12) / 0.07, 2)) - 0.45 * exp(-pow((t - 0.45) / 0.12, 2))
            + 0.35 * exp(-pow((t - 0.78) / 0.06, 2)) + 0.12 * sin(2 * .pi * (2 * t + phase))
        let point = CGPoint(x: rect.minX + rect.width * CGFloat(t), y: baseline - amplitude * CGFloat(shape))
        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    let stroked = path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: width * 6, color: color(0x8B5CF6, 0.5 * alpha))
    ctx.addPath(stroked)
    ctx.setFillColor(color(0x8B5CF6, alpha))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(stroked)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(0xA78BFA, alpha), color(0x8B5CF6, alpha), color(0x6366F1, alpha)] as CFArray, locations: nil)!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: 0), end: CGPoint(x: rect.maxX, y: 0), options: [])
    ctx.restoreGState()
}

func text(_ ctx: CGContext, _ string: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight,
          color hex: UInt32, alpha: CGFloat = 1, tracking: CGFloat = 0) -> CGFloat {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attributed = NSAttributedString(string: string, attributes: [
        .font: font, .foregroundColor: NSColor(cgColor: color(hex, alpha))!, .kern: tracking,
    ])
    let line = CTLineCreateWithAttributedString(attributed)
    ctx.saveGState()
    // CoreText draws y up; flip locally around the baseline.
    ctx.textMatrix = .identity
    ctx.translateBy(x: point.x, y: point.y)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()
    return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
}

func drawIcon(_ ctx: CGContext, _ rect: CGRect) {
    ctx.saveGState()
    ctx.translateBy(x: rect.minX, y: rect.maxY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(iconImage, in: CGRect(origin: .zero, size: rect.size))
    ctx.restoreGState()
}

func write(_ data: Data, _ name: String) throws {
    try data.write(to: assets.appendingPathComponent(name))
    print("wrote docs/assets/\(name)")
}

// README banner: 1280 × 440 pt at 2×.
try write(canvas(width: 1280, height: 440, scale: 2) { ctx in
    let rect = CGRect(x: 0, y: 0, width: 1280, height: 440)
    background(ctx, rect, radius: 28)
    curve(ctx, rect, baseline: 330, amplitude: 70, width: 2.5, alpha: 0.30, phase: 0.1)
    curve(ctx, rect, baseline: 342, amplitude: 52, width: 1.5, alpha: 0.18, phase: 0.35)
    drawIcon(ctx, CGRect(x: 96, y: 92, width: 256, height: 256))
    _ = text(ctx, "AuraEQ", at: CGPoint(x: 392, y: 212), size: 104, weight: .bold, color: 0xF5F5F7, tracking: -2)
    _ = text(ctx, "Your Sound. Your Rules.", at: CGPoint(x: 398, y: 272), size: 40, weight: .medium, color: 0xC4B5FD)
    _ = text(ctx, "A native, system-wide equalizer for macOS", at: CGPoint(x: 398, y: 318), size: 24, weight: .regular,
             color: 0xA1A1AA)
    _ = text(ctx, "by Thevindu Guruge", at: CGPoint(x: 1072, y: 404), size: 18, weight: .medium, color: 0x8E8E9A)
}, "banner.png")

// GitHub social preview: 1280 × 640 px (GitHub's recommended size).
try write(canvas(width: 1280, height: 640, scale: 1) { ctx in
    let rect = CGRect(x: 0, y: 0, width: 1280, height: 640)
    background(ctx, rect, radius: 0)
    curve(ctx, rect, baseline: 500, amplitude: 90, width: 3, alpha: 0.32, phase: 0.1)
    drawIcon(ctx, CGRect(x: 120, y: 170, width: 300, height: 300))
    _ = text(ctx, "AuraEQ", at: CGPoint(x: 470, y: 308), size: 120, weight: .bold, color: 0xF5F5F7, tracking: -2)
    _ = text(ctx, "Your Sound. Your Rules.", at: CGPoint(x: 476, y: 376), size: 44, weight: .medium, color: 0xC4B5FD)
    _ = text(ctx, "System-wide equalizer for macOS  ·  Swift  ·  Core Audio", at: CGPoint(x: 478, y: 428),
             size: 26, weight: .regular, color: 0xA1A1AA)
    _ = text(ctx, "by Thevindu Guruge", at: CGPoint(x: 1050, y: 600), size: 20, weight: .medium, color: 0x8E8E9A)
}, "social-preview.png")

// Release card: 1600 × 840 pt at 1×, for release notes.
try write(canvas(width: 1600, height: 840, scale: 1) { ctx in
    let rect = CGRect(x: 0, y: 0, width: 1600, height: 840)
    background(ctx, rect, radius: 36)
    curve(ctx, rect, baseline: 660, amplitude: 110, width: 3, alpha: 0.32, phase: 0.1)
    drawIcon(ctx, CGRect(x: 640, y: 110, width: 320, height: 320))
    let title = "AuraEQ v\(version)"
    let width = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 96, weight: .bold), .kern: -2]).size().width
    _ = text(ctx, title, at: CGPoint(x: 800 - width / 2, y: 548), size: 96, weight: .bold, color: 0xF5F5F7, tracking: -2)
    let subtitle = "First Public Beta"
    let subWidth = NSAttributedString(string: subtitle, attributes: [.font: NSFont.systemFont(ofSize: 44, weight: .medium)]).size().width
    _ = text(ctx, subtitle, at: CGPoint(x: 800 - subWidth / 2, y: 614), size: 44, weight: .medium, color: 0xC4B5FD)
    let byline = "by Thevindu Guruge"
    let bylineWidth = NSAttributedString(string: byline, attributes: [.font: NSFont.systemFont(ofSize: 24, weight: .medium)]).size().width
    _ = text(ctx, byline, at: CGPoint(x: 800 - bylineWidth / 2, y: 780), size: 24, weight: .medium, color: 0x8E8E9A)
}, "release-card.png")
