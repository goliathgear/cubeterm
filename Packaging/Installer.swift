// Render the Finder background at 1x and 2x. The preview also shows where Finder puts live icons.
import AppKit

let canvas = NSRect(x: 0, y: 0, width: 680, height: 410)
let center = canvas.midX
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let appIcon = NSImage(contentsOfFile: "dist/CubeTerm.app/Contents/Resources/CubeTerm.icns")!
let applications = NSWorkspace.shared.icon(forFile: "/Applications")

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func glow(_ rgb: Int, _ strength: CGFloat, at point: NSPoint, radius: CGFloat) {
    NSGradient(colors: [color(rgb, strength), color(rgb, strength * 0.38), color(rgb, 0)])!
        .draw(fromCenter: point, radius: 0, toCenter: point, radius: radius, options: [])
}

func line(_ points: [NSPoint], _ ink: NSColor, _ width: CGFloat) {
    let path = NSBezierPath()
    path.move(to: points[0])
    for p in points.dropFirst() { path.line(to: p) }
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.lineWidth = width
    ink.setStroke()
    path.stroke()
}

func label(_ value: String, x: CGFloat = center, y: CGFloat, size: CGFloat,
           weight: NSFont.Weight, ink: NSColor, tracking: CGFloat = 0) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .kern: tracking]
    let bounds = value.size(withAttributes: attrs)
    value.draw(at: NSPoint(x: x - bounds.width / 2, y: y - bounds.height / 2), withAttributes: attrs)
}

func background() {
    NSGradient(colors: [color(0x050b0b), color(0x0b1b19), color(0x061211)])!.draw(in: canvas, angle: 90)
    glow(0x027f54, 0.23, at: NSPoint(x: center, y: 450), radius: 380)
    // Isometric etched contours continue past the window edges.
    for side: CGFloat in [-1, 1] {
        let edge = center + side * 340
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: edge - side * x, y: y)
        }
        glow(0x00d484, 0.12, at: point(145, 215), radius: 195)
        for n in 0..<11 {
            let d = CGFloat(n) * 11
            let ink = color(0x54e9ad, n == 3 || n == 7 ? 0.17 : 0.065)
            line([point(-5, 249 + d), point(103 - d * 0.42, 311 + d * 0.76),
                  point(103 - d * 0.42, 353 + d * 0.76), point(235 - d * 1.54, 429 + d * 0.12)], ink, 0.9)
            line([point(-5, 158 - d), point(79 - d * 0.43, 109 - d * 0.75),
                  point(79 - d * 0.43, 70 - d * 0.75), point(239 - d * 1.55, -22 - d * 0.10)], ink, 0.9)
        }
    }
    label("CubeTerm", y: 349, size: 37, weight: .semibold, ink: color(0xedfff7), tracking: -1.15)
    label("Drag CubeTerm to Applications to install.", y: 312, size: 16, weight: .regular, ink: color(0xb4d7ca))
    let y: CGFloat = 207
    glow(0x0feb8a, 0.095, at: NSPoint(x: center, y: y), radius: 85)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x17ee9a, 0.55)
    shadow.shadowBlurRadius = 12
    shadow.set()
    let tip = NSPoint(x: center + 31, y: y)
    let mint = color(0x77f9bc)
    line([NSPoint(x: center - 31, y: y), tip], mint, 4)
    line([NSPoint(x: center + 16, y: y + 15), tip, NSPoint(x: center + 16, y: y - 15)], mint, 4)
    NSGraphicsContext.restoreGraphicsState()
    label("Apple silicon   ·   macOS 14 or later", y: 46, size: 13, weight: .medium, ink: color(0x96bcaf))
    for x: CGFloat in [145, 468] {
        line([NSPoint(x: x, y: 46), NSPoint(x: x + 67, y: 46)], color(0x72caab, 0.25), 1)
    }
}

func render(scale: Int, preview: Bool, filename: String) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 680 * scale, pixelsHigh: 410 * scale,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = canvas.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    background()
    if preview {
        for (x, icon, text) in [(176.0, appIcon, "CubeTerm"), (504.0, applications, "Applications")] {
            icon.draw(in: NSRect(x: x - 62, y: 145, width: 124, height: 124))
            label(text, x: x, y: 130, size: 14, weight: .medium, ink: .white)
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    let data = bitmap.representation(using: preview ? .png : .tiff, properties: [:])!
    try data.write(to: output.appendingPathComponent(filename))
}

_ = NSApplication.shared
try render(scale: 1, preview: false, filename: "background.tiff")
try render(scale: 2, preview: false, filename: "background@2x.tiff")
try render(scale: 2, preview: true, filename: "preview.png")
