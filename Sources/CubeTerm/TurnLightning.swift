import AppKit
import MediaAccessibility
import QuartzCore

/// Lives behind the face panels, in the transparent margin of the cube window.
@MainActor
final class TurnLightning {
    let layer = CALayer()
    private var bolts: [Bolt] = []
    private var lastTime: CFTimeInterval?
    private var charge = 0.0
    static var motionAllowed: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !MADimFlashingLightsEnabled()
    }

    init() {
        layer.opacity = 0
    }

    func stop() {
        layer.removeAnimation(forKey: "discharge")
        lastTime = nil
        charge = 0
    }

    func energize(_ projection: CubeProjection, angle: Double, time: CFTimeInterval, scale: CGFloat) {
        // Use angular speed, not the number of mouse or animation events.
        let elapsed = max(1.0 / 240, time - (lastTime ?? time - 1.0 / 60))
        lastTime = time
        let speed = angle / min(elapsed, 1.0 / 15)
        charge = max(charge * exp(-elapsed * 12), min(1, speed / 6))

        let edges = projection.rimEdges
        while bolts.count < edges.count {
            let bolt = Bolt()
            layer.addSublayer(bolt.mount)
            bolts.append(bolt)
        }
        for (index, bolt) in bolts.enumerated() {
            bolt.mount.isHidden = index >= edges.count
            guard index < edges.count else { continue }
            bolt.draw(on: edges[index], bounds: layer.bounds, margin: projection.haloMargin,
                      charge: charge, time: time, scale: scale)
        }

        // The model stays transparent. Core Animation finishes the decay even
        // when a drag stops mid-turn and no more mouse events are delivered.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.28 + 0.72 * charge
        fade.toValue = 0
        fade.duration = 0.23
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "discharge")
    }
}

@MainActor
private final class Bolt {
    let mount = CALayer()
    private let corona = CAShapeLayer()
    private let forks = CAShapeLayer()
    private let core = CAShapeLayer()
    private let contacts = CAShapeLayer()

    init() {
        mount.anchorPoint = .zero
        let mint = NSColor(srgbRed: 0.12, green: 1, blue: 0.68, alpha: 1)
        let white = NSColor(srgbRed: 0.89, green: 1, blue: 1, alpha: 1)
        for stroke in [corona, forks, core, contacts] {
            stroke.fillColor = nil
            stroke.lineJoin = .round
            stroke.lineCap = .round
            stroke.shadowOffset = .zero
            stroke.shadowColor = mint.cgColor
            mount.addSublayer(stroke)
        }
        corona.strokeColor = mint.withAlphaComponent(0.38).cgColor
        corona.shadowOpacity = 1
        corona.shadowRadius = 5
        forks.strokeColor = mint.cgColor
        forks.shadowOpacity = 0.9
        forks.shadowRadius = 1.5
        core.strokeColor = white.cgColor
        core.shadowOpacity = 1
        core.shadowRadius = 1.6
        contacts.fillColor = white.cgColor
        contacts.shadowOpacity = 1
        contacts.shadowRadius = 4
    }

    func draw(on edge: CubeProjection.RimEdge, bounds: CGRect, margin: CGFloat, charge: Double,
              time: CFTimeInterval, scale: CGFloat) {
        let dx = edge.end.x - edge.start.x, dy = edge.end.y - edge.start.y
        let length = hypot(dx, dy)
        guard length > 35, margin >= 6 else { mount.isHidden = true; return }
        mount.bounds = CGRect(x: 0, y: 0, width: length, height: margin)
        mount.position = edge.start
        mount.setAffineTransform(CGAffineTransform(rotationAngle: atan2(dy, dx)))
        for stroke in [corona, forks, core, contacts] {
            stroke.frame = mount.bounds
            stroke.contentsScale = scale
        }

        // Stagger the flashes. Each stroke keeps its shape as its edge moves,
        // then forks along a fresh path on the next pulse.
        let cycle = time * (5 + Double(edge.id % 3) * 0.6) + Double(edge.id) * 0.618
        let phase = cycle - floor(cycle)
        var noise = Noise(state: UInt64(cycle) &* 7919 &+ UInt64(edge.id))
        let pulse = pow(sin(.pi * phase), 0.55)
        mount.opacity = Float((0.14 + pulse * 0.86) * min(1, length / (margin * 4)))
        let span = min(length, margin * 14) * (0.22 + 0.43 * noise.unit()) * (0.72 + 0.35 * charge)
        let start = (length - span) * noise.unit()
        // On a diagonal the transparent corners give the discharge more room.
        func clearance(at distance: CGFloat) -> CGFloat {
            let x = edge.start.x + dx * distance / length, y = edge.start.y + dy * distance / length
            return min(x - bounds.minX, bounds.maxX - x, y - bounds.minY, bounds.maxY - y)
        }
        let reach = min(margin * 1.85, clearance(at: start), clearance(at: start + span))
        let lift = min(span * 0.32, reach * (0.44 + 0.30 * noise.unit()) * (0.74 + 0.26 * charge))
        let thickness = max(0.65, margin / 36) * (0.86 + 0.45 * pulse)
        let channel = CGMutablePath(), branches = CGMutablePath(), nodes = CGMutablePath()
        let a = CGPoint(x: start, y: 0), b = CGPoint(x: start + span, y: 0)
        let crest = CGPoint(x: start + span * (0.27 + 0.46 * noise.unit()), y: lift)

        func withinSpan(_ x: CGFloat) -> CGFloat { min(b.x, max(a.x, x)) }

        func segment(_ path: CGMutablePath, _ p: CGPoint, _ q: CGPoint, _ spread: CGFloat, _ depth: Int) {
            guard depth > 0 else { path.addLine(to: q); return }
            let mid = CGPoint(x: withinSpan((p.x + q.x) * 0.5 + spread * (noise.unit() - 0.5)),
                              y: min(reach * 0.84, max(1, (p.y + q.y) * 0.5 + spread * (noise.unit() * 2 - 0.9))))
            segment(path, p, mid, spread * 0.57, depth - 1)
            segment(path, mid, q, spread * 0.57, depth - 1)
        }

        channel.move(to: a)
        let depth = span > 210 ? 5 : 4
        for foot in [a, b] {
            let junction = CGPoint(x: foot.x + (crest.x - foot.x) * (0.25 + 0.42 * noise.unit()),
                                   y: lift * (0.32 + 0.52 * noise.unit()))
            let tip = CGPoint(x: withinSpan(junction.x + (foot.x - junction.x) * (0.4 + noise.unit())),
                              y: min(reach * 0.86, junction.y + lift * noise.unit()))
            branches.move(to: junction)
            segment(branches, junction, tip, lift * 0.30, 3)
            if noise.unit() > 0.35 {
                branches.move(to: crest)
                segment(branches, crest, CGPoint(x: junction.x, y: 0), lift * 0.48, 4)
            }
            let p = foot == a ? a : crest, q = foot == a ? crest : b
            segment(channel, p, junction, lift * 0.50, depth - 1)
            segment(channel, junction, q, lift * 0.55, depth - 1)
            let r = 2.4 * thickness
            nodes.addEllipse(in: CGRect(x: foot.x - r, y: -r, width: r * 2, height: r * 2))
        }
        corona.path = channel
        corona.lineWidth = 4 * thickness
        core.path = channel
        core.lineWidth = 1.1 * thickness
        forks.path = branches
        forks.lineWidth = 0.65 * thickness
        contacts.path = nodes
    }

    private struct Noise {
        var state: UInt64
        mutating func unit() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1
            return CGFloat(state >> 40) / 16777216
        }
    }
}
