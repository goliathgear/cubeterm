import AppKit
import CoreImage.CIFilterBuiltins
import ImageIO
import QuartzCore

/// Obsidian shares one image. The other skins give each physical face its own artwork.
@MainActor
final class FaceMaterial: NSView {
    static let image: CGImage? = {
        guard let url = Bundle.module.url(forResource: "Obsidian", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }()

    // Reuse Obsidian's relief and highlights on every empty Photo Cube face.
    static let magenta: CGImage? = {
        guard let image else { return nil }
        let tint = CIFilter.colorMatrix()
        tint.inputImage = CIImage(cgImage: image)
        tint.rVector = CIVector(x: 0, y: 1, z: 0, w: 0)
        tint.gVector = CIVector(x: 0.8, y: 0.02, z: 0.08, w: 0)
        tint.bVector = CIVector(x: 0, y: 0.47, z: 0.53, w: 0)
        guard let result = tint.outputImage else { return nil }
        return CIContext().createCGImage(result, from: result.extent)
    }()

    private let rim = CAGradientLayer()
    private let stone = CALayer()
    private let engraving = CALayer()
    private let shade = CAGradientLayer()
    private let reflection = CAGradientLayer()
    private let readingShade = CAGradientLayer()
    private let bevels = [CAGradientLayer(), CAGradientLayer()]
    private let face: Face
    private(set) var skin: CubeSkin
    private var hasPhoto = false
    private var shadeBaseline: CGFloat?
    private(set) var texture: CGImage? {
        didSet { engraving.contents = texture }
    }

    init(face: Face, skin: CubeSkin = .obsidian) {
        self.face = face
        self.skin = skin
        super.init(frame: .zero)
        wantsLayer = true
        rim.locations = [0, 0.34, 0.64, 1]
        rim.startPoint = CGPoint(x: 0.13, y: 1)
        rim.endPoint = CGPoint(x: 0.87, y: 0)
        layer?.addSublayer(rim)
        stone.backgroundColor = ShellSession.background.cgColor
        stone.masksToBounds = true
        layer?.addSublayer(stone)
        engraving.minificationFilter = .trilinear
        stone.addSublayer(engraving)

        shade.locations = [0, 0.12, 0.42, 0.82, 1]
        shade.startPoint = CGPoint(x: 0.5, y: 1)
        shade.endPoint = CGPoint(x: 0.5, y: 0)
        stone.addSublayer(shade)
        stone.addSublayer(reflection)

        // A feathered shadow follows the last occupied row. Blank space keeps its glow.
        readingShade.startPoint = CGPoint(x: 0.5, y: 0.20)
        readingShade.endPoint = CGPoint(x: 0.5, y: 0)
        stone.addSublayer(readingShade)
        // Catch a narrow highlight just inside each edge, without filtering the terminal.
        bevels[0].startPoint = CGPoint(x: 0, y: 0.5)
        bevels[0].endPoint = CGPoint(x: 1, y: 0.5)
        for bevel in bevels {
            bevel.locations = [0, 0.005, 0.015, 0.985, 0.995, 1]
            stone.addSublayer(bevel)
        }
        applySkin(skin)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func applySkin(_ skin: CubeSkin) {
        self.skin = skin
        hasPhoto = false
        engraving.sublayers?.forEach { $0.removeFromSuperlayer() }
        texture = skin.texture(for: face)
        if skin == .dice {
            engraving.contents = CubeSkin.dieBody
            for _ in face.pips {
                let layer = CALayer()
                layer.contents = CubeSkin.singlePip
                layer.minificationFilter = .trilinear
                engraving.addSublayer(layer)
            }
        }
        let original = skin == .obsidian
        rim.colors = [NSColor(white: 0.24, alpha: 1).cgColor,
                      (original ? NSColor(srgbRed: 0.05, green: 0.12, blue: 0.10, alpha: 1) : .black).cgColor,
                      (original ? NSColor(srgbRed: 0.16, green: 0.29, blue: 0.23, alpha: 1) : .darkGray).cgColor,
                      NSColor(white: 0.028, alpha: 1).cgColor]
        let shading: [CGFloat] = original ? [0.90, 0.30, 0.02, 0.04, 0.60] : [0.84, 0.17, 0, 0, 0.12]
        shade.colors = shading.map { NSColor.black.withAlphaComponent($0).cgColor }
        let light = original ? NSColor(srgbRed: 0.56, green: 0.89, blue: 0.82, alpha: 1) : .white
        let glint = light.withAlphaComponent(original ? 0.13 : 0.18).cgColor
        let edge = NSColor.black.withAlphaComponent(skin == .dice ? 0.25 : 0.52).cgColor
        let clear = NSColor.clear.cgColor
        for bevel in bevels { bevel.colors = [edge, glint, clear, clear, glint, edge] }
        reflection.colors = [0, original ? 0.066 : 0.17, 0].map { light.withAlphaComponent($0).cgColor }
        // Ease the shadow into bright surfaces, where a linear fade has a visible edge.
        let fade: [CGFloat] = skin == .dice || skin == .photo
            ? [0.84, 0.79, 0.62, 0.39, 0.17, 0.04, 0] : [original ? 0.71 : 0.84, 0]
        readingShade.colors = fade.map { NSColor.black.withAlphaComponent($0).cgColor }
    }

    func setPhoto(_ image: CGImage?) {
        guard skin == .photo else { return }
        hasPhoto = image != nil
        texture = image ?? Self.magenta
    }

    func fit(_ rect: CGRect) {
        frame = rect
        rim.frame = bounds
        stone.frame = bounds.insetBy(dx: 1, dy: 1)
        stone.cornerRadius = min(16, bounds.height * 0.019)
        engraving.position = CGPoint(x: stone.bounds.midX, y: stone.bounds.midY)
        shade.frame = stone.bounds
        reflection.frame = stone.bounds
        for bevel in bevels { bevel.frame = stone.bounds }
        shadeText(downTo: shadeBaseline ?? stone.bounds.height * 0.85)
    }

    func shadeText(downTo baseline: CGFloat) {
        shadeBaseline = baseline
        let height = stone.bounds.height
        let rect = CGRect(x: 0, y: baseline - 0.25 * height, width: stone.bounds.width, height: 1.25 * height)
        guard rect != readingShade.frame else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(rect.minY < readingShade.frame.minY ? 0.07 : 0.28)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { CATransaction.setDisableActions(true) }
        readingShade.frame = rect
        CATransaction.commit()
    }

    func illuminate(_ plane: ProjectedFace, hasSession: Bool) {
        let n = plane.normal
        // The glow falls away smoothly on the reading face and on horizontal surfaces.
        let headOn = pow(max(0, n.z), 8)
        let horizontal = n.y * n.y
        let stoneTexture = skin == .obsidian || (skin == .photo && !hasPhoto)
        if stoneTexture {
            engraving.opacity = Float((0.88 - 0.26 * headOn) * (1 - 0.53 * horizontal))
            shade.opacity = 1
            readingShade.opacity = Float(headOn)
        } else {
            let frontLight = skin == .dice ? 0.20 : 0.10
            engraving.opacity = Float(0.78 + 0.18 * max(0, n.y) + frontLight * headOn)
            shade.opacity = hasSession ? Float(0.30 + 0.70 * headOn) : 0
            readingShade.opacity = hasSession ? Float(0.56 + 0.44 * headOn) : 0
        }
        let mirror: CGFloat = stoneTexture && [.right, .left, .bottom].contains(face) ? -1 : 1
        // Keep the texture covered when a pole turn rotates the grain 90 degrees.
        let size = stone.bounds.size
        let sideways = !hasPhoto && abs(sin(plane.materialAngle)) > 0.5
        engraving.bounds = CGRect(origin: .zero, size: sideways ? CGSize(width: size.height, height: size.width) : size)
        engraving.contentsGravity = hasPhoto || stoneTexture ? .resizeAspectFill : .resize
        if skin == .dice, let layers = engraving.sublayers {
            let diameter = min(size.width, size.height) * 170 / 900
            for (index, layer) in zip(face.pips, layers) {
                layer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
                layer.position = CGPoint(x: engraving.bounds.width * (0.5 + CGFloat(index % 3 - 1) * 0.29),
                                         y: engraving.bounds.height * (0.5 + CGFloat(1 - index / 3) * 0.29))
            }
        }
        // A photo follows the terminal's upright axes even when the same face is reached via a pole.
        engraving.setAffineTransform(hasPhoto ? .identity :
            CGAffineTransform(rotationAngle: plane.materialAngle).scaledBy(x: mirror, y: 1))
        reflection.opacity = Float(0.18 + 0.72 * horizontal + 0.20 * abs(n.x))
        let shift = 0.38 * n.x
        reflection.startPoint = CGPoint(x: -0.4 + shift, y: 1)
        reflection.endPoint = CGPoint(x: 0.9 + shift, y: 0)
    }
}

/// An explicit silhouette keeps the glow attached to the projected edges, even mid-turn.
@MainActor
final class CubeHalo: NSView {
    private let spill = CAShapeLayer()
    private let contact = CAShapeLayer()
    let lightning = TurnLightning()

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        for shadow in [spill, contact] {
            shadow.fillColor = ShellSession.background.cgColor
            layer?.addSublayer(shadow)
        }
        contact.shadowColor = NSColor.black.cgColor
        contact.shadowOpacity = 0.94
        layer?.addSublayer(lightning.layer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func applySkin(_ skin: CubeSkin) {
        lightning.stop()
        lightning.layer.isHidden = skin != .obsidian
        spill.shadowColor = skin.glow.cgColor
        spill.shadowOpacity = skin == .obsidian ? 0.60 : 0.33
    }

    func update(_ projection: CubeProjection, turnAngle: Double = 0) {
        let margin = projection.haloMargin
        spill.shadowRadius = margin * 0.36
        spill.shadowOffset = CGSize(width: 0, height: -margin * 0.17)
        contact.shadowRadius = margin * 0.12
        contact.shadowOffset = CGSize(width: 0, height: -margin * 0.04)
        for shadow in [spill, contact] {
            shadow.frame = bounds
            shadow.path = projection.outline
            shadow.shadowPath = projection.outline
        }
        if lightning.layer.frame != bounds {
            lightning.stop()
            lightning.layer.frame = bounds
        }
        if turnAngle > 0, !lightning.layer.isHidden, TurnLightning.motionAllowed {
            lightning.energize(projection, angle: turnAngle, time: CACurrentMediaTime(),
                               scale: window?.backingScaleFactor ?? 2)
        }
    }
}
