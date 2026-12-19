import AppKit

/// Only the front can be wide. Keep the square window's position even when
/// expanding against the edge of a display forces the window off center.
@MainActor
final class WideMode {
    enum Edge { case left, right }
    struct Drag {
        let edge: Edge
        let start: CGFloat
        let frame: CGRect
        let screen: CGRect
        let extra: CGFloat
        let centerOffset: CGFloat

        func resized(to x: CGFloat) -> CGRect {
            var result = frame
            let minimum = frame.width - extra
            let change = (x - start).rounded()
            switch edge {
            case .left:
                result.size.width = max(minimum, min(frame.maxX - screen.minX, frame.width - change))
                result.origin.x = frame.maxX - result.width
            case .right:
                result.size.width = max(minimum, min(screen.maxX - frame.minX, frame.width + change))
            }
            return result
        }
    }

    private let defaults: UserDefaults
    private(set) var extra: CGFloat = 0
    private var centerOffset: CGFloat = 0

    init(defaults: UserDefaults) { self.defaults = defaults }

    func toggle(_ face: Face, side: CGFloat) {
        let key = "faceWidth.\(face.rawValue)"
        if extra == 0 && defaults.double(forKey: key) <= side { defaults.removeObject(forKey: key) }
        defaults.set(extra == 0, forKey: "wideMode.\(face.rawValue)")
    }

    /// Store the custom face width in points, independent of the cube height.
    /// A face without a custom width uses all available horizontal space.
    func preferredExtra(for face: Face, side: CGFloat, window: NSWindow?) -> CGFloat {
        guard defaults.bool(forKey: "wideMode.\(face.rawValue)"),
              let window, let screen = window.screen else { return 0 }
        let available = max(0, screen.visibleFrame.width - (window.frame.width - extra))
        let width = defaults.double(forKey: "faceWidth.\(face.rawValue)")
        return width > 0 ? min(available, max(0, (width - side).rounded())) : available
    }

    func saveDrag(for face: Face, width: CGFloat) {
        defaults.set(extra > 0, forKey: "wideMode.\(face.rawValue)")
        if extra > 0 { defaults.set(width, forKey: "faceWidth.\(face.rawValue)") }
    }

    func setExtra(_ value: CGFloat, in window: NSWindow) {
        let frame = window.frame
        let available = (window.screen ?? NSScreen.main)?.visibleFrame ?? frame
        let base = frame.width - extra
        let width = max(base, min(available.width, base + value.rounded()))
        let center = frame.midX + centerOffset
        let x = max(available.minX, min(available.maxX - width, round(center - width / 2)))
        extra = width - base
        centerOffset = extra > 0 ? center - (x + width / 2) : 0
        window.setFrame(CGRect(x: x, y: frame.minY, width: width, height: frame.height), display: false)
    }

    func beginDrag(edge: Edge, x: CGFloat, in window: NSWindow) -> Drag? {
        guard let screen = window.screen else { return nil }
        return Drag(edge: edge, start: x, frame: window.frame, screen: screen.visibleFrame,
                    extra: extra, centerOffset: centerOffset)
    }

    func update(_ drag: Drag, to x: CGFloat, in window: NSWindow) {
        let frame = drag.resized(to: x)
        extra = frame.width - (drag.frame.width - drag.extra)
        centerOffset = 0
        window.setFrame(frame, display: false)
    }

    func cancel(_ drag: Drag, in window: NSWindow) {
        extra = drag.extra
        centerOffset = drag.centerOffset
        window.setFrame(drag.frame, display: false)
    }
}

extension CubeProjection {
    var header: CGRect {
        CGRect(x: frontFrame.minX, y: frontFrame.maxY - 38, width: frontFrame.width, height: 38)
    }

    // Stay inside the 14-point terminal padding. Also accept the far right
    // silhouette, where users naturally reach for the outside of the box.
    var widthHandles: [(WideMode.Edge, CGRect)] {
        let front = frontFrame.insetBy(dx: 0, dy: 24)
        let right = outline.boundingBoxOfPath.maxX
        let height = side * 0.62
        return [
            (.left, CGRect(x: front.minX, y: front.minY, width: 12, height: front.height)),
            (.right, CGRect(x: front.maxX - 12, y: front.minY, width: 12, height: front.height)),
            (.right, CGRect(x: right - 12, y: front.midY - height / 2 + side * 0.256, width: 12, height: height))
        ]
    }
}
