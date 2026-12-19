import AppKit

/// The custom skin and photo tiles fill the cell, beyond AppKit's radio indicator and title.
@MainActor
final class SelectionTileCell: NSButtonCell {
    override func hitTest(for event: NSEvent, in cellFrame: NSRect, of controlView: NSView) -> NSCell.HitResult {
        let point = controlView.convert(event.locationInWindow, from: nil)
        guard controlView.isMousePoint(point, in: cellFrame) else { return [] }
        return isEnabled ? [.contentArea, .trackableArea] : .contentArea
    }
}

/// A native radio button with a miniature cube drawn from the actual face textures.
@MainActor
final class SkinButton: NSButton {
    let skin: CubeSkin
    private let swatch: NSImage

    init(skin: CubeSkin, frame: NSRect) {
        self.skin = skin
        swatch = Self.thumbnail(skin)
        super.init(frame: frame)
        cell = SelectionTileCell(textCell: skin.title)
        setButtonType(.radio)
        isBordered = false
        identifier = NSUserInterfaceItemIdentifier("skin.\(skin.rawValue)")
        setAccessibilityLabel("\(skin.title) skin")
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on
        let accent = NSColor(srgbRed: 0.39, green: 0.91, blue: 0.69, alpha: 1)
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
        (selected ? accent.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.26)).setFill()
        shape.fill()
        (selected ? accent : NSColor.white.withAlphaComponent(isHighlighted ? 0.55 : 0.15)).setStroke()
        shape.lineWidth = selected ? 2 : 1
        shape.stroke()
        swatch.draw(in: NSRect(x: 6, y: bounds.midY - 18, width: 36, height: 36), from: .zero,
                    operation: .sourceOver, fraction: isHighlighted ? 0.7 : 1, respectFlipped: true, hints: nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: selected ? accent : NSColor.labelColor
        ]
        let height = title.size(withAttributes: attributes).height
        title.draw(at: CGPoint(x: 45, y: round(bounds.midY - height / 2)), withAttributes: attributes)
    }

    private static func thumbnail(_ skin: CubeSkin) -> NSImage {
        let planes: [(Face, CGAffineTransform, CGFloat)] = [
            (.front, CGAffineTransform(a: 20, b: -10, c: 0, d: 20, tx: 2, ty: 13), 1),
            (.right, CGAffineTransform(a: 20, b: 10, c: 0, d: 20, tx: 22, ty: 3), 0.65),
            (.top, CGAffineTransform(a: 20, b: -10, c: 20, d: 10, tx: 2, ty: 33), 0.9)
        ]
        let images = planes.map { (skin.texture(for: $0.0, pixels: 128), $0.1, $0.2) }
        return NSImage(size: NSSize(width: 44, height: 44), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            for (image, transform, brightness) in images {
                guard let image else { continue }
                context.saveGState()
                context.concatenate(transform)
                context.interpolationQuality = .high
                let face = CGRect(x: 0, y: 0, width: 1, height: 1)
                context.draw(image, in: face)
                context.setFillColor(CGColor(gray: 0, alpha: 1 - brightness))
                context.fill(face)
                context.restoreGState()
            }
            return true
        }
    }
}
