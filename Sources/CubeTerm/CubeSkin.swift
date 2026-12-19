import AppKit

enum CubeSkin: String, CaseIterable {
    case obsidian, puzzle, dice, photo

    static let key = "cubeSkin"

    static func load(from defaults: UserDefaults) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .obsidian
    }

    var title: String {
        switch self {
        case .obsidian: return "Obsidian"
        case .puzzle: return "Puzzle Cube"
        case .dice: return "Dice"
        case .photo: return "Photo Cube"
        }
    }

    var glow: NSColor {
        switch self {
        case .obsidian: return NSColor(srgbRed: 0.01, green: 0.95, blue: 0.34, alpha: 1)
        case .puzzle: return NSColor(srgbRed: 0.23, green: 0.57, blue: 1, alpha: 1)
        case .dice: return NSColor(srgbRed: 0.84, green: 0.90, blue: 1, alpha: 1)
        case .photo: return NSColor(srgbRed: 1, green: 0.14, blue: 0.66, alpha: 1)
        }
    }

    // Rasterize once when the surface changes. Rotation only transforms the resulting layer.
    @MainActor
    func texture(for face: Face, pixels: Int = 1152) -> CGImage? {
        if self == .photo { return CubePhoto.samples[face]?.image ?? FaceMaterial.magenta }
        if self == .obsidian { return FaceMaterial.image }
        guard let surface = SkinSurface(pixels: pixels) else { return nil }
        switch self {
        case .puzzle: surface.puzzle(face.tiles)
        case .dice: surface.die(face.pips)
        case .obsidian, .photo: break
        }
        return surface.context.makeImage()
    }

    // The resin can grow to fill a rectangle. The individual pips stay round.
    static let dieBody: CGImage? = {
        guard let surface = SkinSurface(pixels: 1152) else { return nil }
        surface.die([])
        return surface.context.makeImage()
    }()

    static let singlePip: CGImage? = {
        guard let surface = SkinSurface(pixels: 900, transparent: true) else { return nil }
        surface.pip(x: 450, y: 450)
        return surface.context.makeImage()?.cropping(to: CGRect(x: 365, y: 365, width: 170, height: 170))
    }()
}

enum Tile: Int, CaseIterable {
    case red = 0xf12537, blue = 0x1766f2, green = 0x06bf79
    case orange = 0xff7014, white = 0xedf4ff, yellow = 0xffd328
}

extension Face {
    // A single fixed scramble, in each physical face's original orientation.
    var tiles: [Tile] {
        switch self {
        case .front: return [.white, .green, .yellow, .red, .blue, .red, .white, .orange, .green]
        case .right: return [.red, .white, .green, .blue, .red, .orange, .yellow, .white, .orange]
        case .back: return [.orange, .yellow, .yellow, .blue, .green, .white, .blue, .orange, .red]
        case .left: return [.orange, .blue, .blue, .green, .orange, .white, .blue, .green, .red]
        case .top: return [.green, .red, .white, .yellow, .white, .orange, .orange, .yellow, .blue]
        case .bottom: return [.green, .green, .red, .red, .yellow, .blue, .white, .yellow, .yellow]
        }
    }

    // Indices in a three-by-three grid. Opposite sides add up to seven.
    var pips: [Int] {
        switch self {
        case .left: return [4]
        case .back: return [0, 8]
        case .top: return [0, 4, 8]
        case .bottom: return [0, 2, 6, 8]
        case .front: return [0, 2, 4, 6, 8]
        case .right: return [0, 2, 3, 5, 6, 8]
        }
    }
}

/// Draw in fixed material coordinates so the full-size surface and picker use identical artwork.
private struct SkinSurface {
    let context: CGContext
    private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private let bounds = CGRect(x: 0, y: 0, width: 900, height: 900)

    init?(pixels: Int, transparent: Bool = false) {
        let alpha: CGImageAlphaInfo = transparent ? .premultipliedLast : .noneSkipLast
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: rgb, bitmapInfo: alpha.rawValue)
        else { return nil }
        self.context = context
        context.scaleBy(x: CGFloat(pixels) / 900, y: CGFloat(pixels) / 900)
    }

    private func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private func gradient(_ colors: [CGColor]) -> CGGradient {
        CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
    }

    private func surface(_ rect: CGRect, radius: CGFloat, colors: [CGColor], diagonal: Bool = false) {
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        let start = CGPoint(x: diagonal ? rect.minX : rect.midX, y: rect.maxY)
        let end = CGPoint(x: diagonal ? rect.maxX : rect.midX, y: rect.minY)
        context.drawLinearGradient(gradient(colors), start: start, end: end, options: [])
        context.restoreGState()
    }

    private func light(at center: CGPoint, radius: CGFloat, color: CGColor) {
        let fade = gradient([color, color.copy(alpha: 0)!])
        context.drawRadialGradient(fade, startCenter: center, startRadius: 0, endCenter: center,
                                   endRadius: radius, options: [])
    }

    func puzzle(_ tiles: [Tile]) {
        context.setFillColor(color(0x030407))
        context.fill(bounds)
        for (i, tile) in tiles.enumerated() {
            let cell = CGRect(x: (i % 3) * 300, y: (2 - i / 3) * 300, width: 300, height: 300)
            let plastic = cell.insetBy(dx: 3, dy: 3)
            surface(plastic, radius: 29, colors: [color(0x616875), color(0x191c24), color(0x07080a)], diagonal: true)
            surface(plastic.insetBy(dx: 3, dy: 3), radius: 26,
                    colors: [color(0x20232a), color(0x0c0d12), color(0x18191c)])
            let sticker = cell.insetBy(dx: 15, dy: 15)
            let ink = color(tile.rawValue)
            surface(sticker, radius: 21, colors: [ink, ink])
            // The thin raised lip catches light just above a satin, slightly curved center.
            surface(sticker, radius: 21, colors: [color(0xffffff, 0.72), color(0xffffff, 0.08),
                                                  color(0x030817, 0.52)], diagonal: true)
            surface(sticker.insetBy(dx: 3, dy: 3), radius: 18, colors: [ink, ink])
            surface(sticker.insetBy(dx: 3, dy: 3), radius: 18,
                    colors: [color(0xffffff, 0.19), color(0xffffff, 0.015),
                             color(0x101532, 0.05), color(0x090e25, 0.28)], diagonal: true)
        }
    }

    func die(_ pips: [Int]) {
        // Polished white resin with a soft bevel and recessed black pips.
        context.setFillColor(color(0x777e89))
        context.fill(bounds)
        surface(bounds, radius: 28, colors: [color(0xffffff), color(0xe2e6ed), color(0x9ca4b0),
                                            color(0xfafcff)], diagonal: true)
        let body = bounds.insetBy(dx: 5, dy: 5)
        surface(body, radius: 24, colors: [color(0xf6f6f4), color(0xffffff), color(0xf5f6f8),
                                          color(0xd3d8e0)], diagonal: true)
        context.addPath(CGPath(roundedRect: body, cornerWidth: 24, cornerHeight: 24, transform: nil))
        context.clip()
        light(at: CGPoint(x: 665, y: 45), radius: 530, color: color(0xfffdf6, 0.50))
        for index in pips {
            let x = CGFloat(index % 3 - 1) * 261 + 450
            let y = CGFloat(1 - index / 3) * 261 + 450
            pip(x: x, y: y)
        }
    }

    func pip(x: CGFloat, y: CGFloat) {
        let rim = CGRect(x: x - 85, y: y - 85, width: 170, height: 170)
        surface(rim, radius: 85, colors: [color(0x555c65), color(0xbfc4cc), color(0xffffff)])
        let inlay = rim.insetBy(dx: 6, dy: 6)
        surface(inlay, radius: 79, colors: [color(0x000000), color(0x040507),
                                           color(0x11141a), color(0x252830)], diagonal: true)
        light(at: CGPoint(x: x + 20, y: y - 32), radius: 54, color: color(0xe4ebff, 0.08))
    }
}
