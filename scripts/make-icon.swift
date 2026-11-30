// Renders Resources/AppIcon.icns: the brand gradient squircle with the waveform from the logo.
// Usage: swift scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)

    // macOS icon grid: 824 pt body centred on a 1024 canvas, continuous corners, soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    NSColor.white.setFill(); shape.fill()
    ctx.restoreGState()

    ctx.saveGState()
    shape.addClip()
    let top = NSColor(srgbRed: 0x5E / 255, green: 0x9B / 255, blue: 0xFF / 255, alpha: 1)
    let bottom = NSColor(srgbRed: 0x2F / 255, green: 0x6B / 255, blue: 0xF2 / 255, alpha: 1)
    NSGradient(starting: bottom, ending: top)!.draw(in: body, angle: 90)
    // Subtle top highlight.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
        .draw(in: CGRect(x: 100, y: 512, width: 824, height: 412), angle: -90)
    ctx.restoreGState()

    // Waveform (same proportions as the README logo).
    let bars: [CGFloat] = [14, 26, 40, 58, 40, 26, 48, 30, 16]
    let unit: CGFloat = 5.4, w: CGFloat = 7 * unit, gap: CGFloat = 5 * unit
    let total = CGFloat(bars.count) * w + CGFloat(bars.count - 1) * gap
    var x = 512 - total / 2
    NSColor.white.setFill()
    for h in bars {
        let height = h * unit
        NSBezierPath(roundedRect: CGRect(x: x, y: 512 - height / 2, width: w, height: height), xRadius: w / 2, yRadius: w / 2).fill()
        x += w + gap
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: set)
try! fm.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
try? render(1024).write(to: URL(fileURLWithPath: "assets/openwhisper_icon.png"))
print(p.terminationStatus == 0 ? "Resources/AppIcon.icns" : "iconutil failed")
