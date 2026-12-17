// Render AuraEQ's app icon at every size macOS asks for, and pack it as .icns.
//
// Drawn in code because this machine has no Xcode, so no actool and no asset
// catalog (docs/ARCHITECTURE.md, ADR 8). The waveform geometry matches
// `AuraWave` in Sources/AuraEQApp/DesignSystem.swift.
//
// Usage: swift Scripts/make-icon.swift   (writes Resources/AppIcon.icns)
import AppKit
import CoreGraphics

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AuraEQ.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func wavePoints(phase: Double, amplitude: Double, count: Int = 160) -> [CGPoint] {
    (0..<count).map { index in
        let x = Double(index) / Double(count - 1)
        let envelope = pow(sin(Double.pi * x), 1.4)
        let y = 0.5 - amplitude * envelope * sin(2 * Double.pi * (1.5 * x + phase))
        return CGPoint(x: x, y: y)
    }
}

func render(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    // Work in a 1024 canvas, y down.
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: size / 1024, y: -size / 1024)

    // macOS icon grid: an 824 pt body centred in 1024, with room for the shadow.
    let body = CGRect(x: 100, y: 92, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x18181F))
    ctx.fillPath()
    ctx.restoreGState()

    // Graphite body: a quiet vertical gradient.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let graphite = CGGradient(colorsSpace: space,
                              colors: [color(0x2B2B35), color(0x1A1A22), color(0x121218)] as CFArray,
                              locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(graphite, start: CGPoint(x: 512, y: body.minY),
                           end: CGPoint(x: 512, y: body.maxY), options: [])
    // A soft violet aura behind the wave, low in the icon.
    let aura = CGGradient(colorsSpace: space,
                          colors: [color(0x7C3AED, 0.30), color(0x6366F1, 0.10), color(0x6366F1, 0)] as CFArray,
                          locations: [0, 0.5, 1])!
    ctx.drawRadialGradient(aura, startCenter: CGPoint(x: 512, y: 540), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 540), endRadius: 400, options: [])
    ctx.restoreGState()

    // Hairline highlight on the top edge, for depth.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184, cornerHeight: 184, transform: nil))
    ctx.setLineWidth(3)
    let edge = CGGradient(colorsSpace: space,
                          colors: [color(0xFFFFFF, 0.18), color(0xFFFFFF, 0.02)] as CFArray, locations: [0, 0.4])!
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(edge, start: CGPoint(x: 512, y: body.minY), end: CGPoint(x: 512, y: body.maxY), options: [])
    ctx.restoreGState()

    // The waveform. Strokes thicken at small sizes so the mark survives at 16 px.
    let waveRect = CGRect(x: 210, y: 300, width: 604, height: 480)
    let scaleUp: CGFloat = pixels <= 32 ? 1.9 : (pixels <= 64 ? 1.35 : 1)
    func strokeWave(phase: Double, amplitude: Double, width: CGFloat, colors: [CGColor], glow: CGFloat) {
        let path = CGMutablePath()
        for (index, point) in wavePoints(phase: phase, amplitude: amplitude).enumerated() {
            let mapped = CGPoint(x: waveRect.minX + point.x * waveRect.width,
                                 y: waveRect.minY + point.y * waveRect.height)
            if index == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        let stroked = path.copy(strokingWithWidth: width * scaleUp, lineCap: .round, lineJoin: .round, miterLimit: 4)
        // Glow
        if glow > 0 && pixels >= 64 {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: glow, color: colors[0].copy(alpha: 0.55))
            ctx.addPath(stroked)
            ctx.setFillColor(colors[0])
            ctx.fillPath()
            ctx.restoreGState()
        }
        // Body with a sculpted gradient across the stroke.
        ctx.saveGState()
        ctx.addPath(stroked)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: waveRect.minX, y: waveRect.minY),
                               end: CGPoint(x: waveRect.maxX, y: waveRect.maxY), options: [])
        // Top light on the stroke for a sculptural feel.
        let sheen = CGGradient(colorsSpace: space,
                               colors: [color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)] as CFArray, locations: [0, 0.6])!
        ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: waveRect.minY),
                               end: CGPoint(x: 0, y: waveRect.midY + 40), options: [])
        ctx.restoreGState()
    }
    strokeWave(phase: 0.18, amplitude: 0.30, width: 34,
               colors: [color(0x4F46E5), color(0x6366F1), color(0x818CF8)], glow: 0)
    strokeWave(phase: 0, amplitude: 0.42, width: 50,
               colors: [color(0xA78BFA), color(0x8B5CF6), color(0x6D28D9)], glow: 36)

    let image = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: image)
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64),
    ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512),
    ("512x512", 512), ("512x512@2x", 1024),
]
for (name, pixels) in sizes {
    try render(pixels: pixels).write(to: iconset.appendingPathComponent("icon_\(name).png"))
}
let preview = root.appendingPathComponent("docs/images/app-icon.png")
try FileManager.default.createDirectory(at: preview.deletingLastPathComponent(), withIntermediateDirectories: true)
try render(pixels: 512).write(to: preview)

let output = root.appendingPathComponent("Resources/AppIcon.icns")
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else { fatalError("iconutil failed") }
print("wrote \(output.path) and \(preview.path)")
