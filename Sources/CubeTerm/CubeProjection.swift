import AppKit
import QuartzCore
import simd

typealias Axis = SIMD3<Double>

extension Face {
    var normal: Axis {
        switch self {
        case .front: return [0, 0, 1]
        case .back: return [0, 0, -1]
        case .right: return [1, 0, 0]
        case .left: return [-1, 0, 0]
        case .top: return [0, 1, 0]
        case .bottom: return [0, -1, 0]
        }
    }
}

extension CubePose {
    var rotation: simd_quatd {
        simd_quatd(simd_double3x3(rows: [right.normal, up.normal, front.normal]))
    }

    private static let orientations: [Self] = {
        var pending = [Self()]
        var seen = Set<Self>()
        var result = [Self]()
        while let pose = pending.popLast() {
            guard seen.insert(pose).inserted else { continue }
            result.append(pose)
            pending += Turn.allCases.map { pose.turned($0) }
        }
        return result
    }()

    static func nearest(to rotation: simd_quatd) -> Self {
        orientations.max {
            abs(simd_dot($0.rotation.vector, rotation.vector)) < abs(simd_dot($1.rotation.vector, rotation.vector))
        }!
    }

    // Local horizontal and vertical axes for upright terminal text at the start of a turn.
    func axes(for face: Face) -> (Axis, Axis) {
        if face == front { return (right.normal, up.normal) }
        if face == front.opposite { return (-right.normal, up.normal) }
        if face == right { return (-front.normal, up.normal) }
        if face == right.opposite { return (front.normal, up.normal) }
        return (right.normal, face == up ? -front.normal : front.normal)
    }
}

struct ProjectedFace {
    let size: CGSize
    var center: CGPoint
    var xAxis: CGPoint
    var yAxis: CGPoint
    var depthX: CGFloat
    var depthY: CGFloat
    let normal: Axis
    let materialAngle: CGFloat
    var determinant: CGFloat { xAxis.x * yAxis.y - yAxis.x * xAxis.y }
    var visible: Bool { determinant > 0.0001 }

    func point(x: CGFloat, y: CGFloat) -> CGPoint {
        let w = 1 + depthX * x + depthY * y
        return CGPoint(x: center.x + (xAxis.x * x + yAxis.x * y) / w,
                       y: center.y + (xAxis.y * x + yAxis.y * y) / w)
    }

    func contains(_ point: CGPoint) -> Bool {
        guard visible else { return false }
        let dx = point.x - center.x, dy = point.y - center.y
        let a = xAxis.x - dx * depthX, b = yAxis.x - dx * depthY
        let c = xAxis.y - dy * depthX, d = yAxis.y - dy * depthY
        let det = a * d - b * c
        guard det > 0 else { return false }
        let x = (dx * d - dy * b) / det, y = (dy * a - dx * c) / det
        return abs(x) <= size.width / 2 + 0.00001 && abs(y) <= size.height / 2 + 0.00001
    }

    func transform(modelCenter: CGPoint, anchor: CGPoint) -> CATransform3D {
        var plane = CATransform3DIdentity
        plane.m11 = xAxis.x
        plane.m12 = xAxis.y
        plane.m14 = depthX
        plane.m21 = yAxis.x
        plane.m22 = yAxis.y
        plane.m24 = depthY
        let fromCard = CATransform3DMakeTranslation(anchor.x - modelCenter.x, anchor.y - modelCenter.y, 0)
        let toWindow = CATransform3DMakeTranslation(center.x - anchor.x, center.y - anchor.y, 0)
        return CATransform3DConcat(CATransform3DConcat(fromCard, plane), toWindow)
    }
}

/// A pinhole camera looking along -Z, offset to expose the right and top faces.
/// The image plane passes through the settled front face so its text stays at native scale.
struct CubeProjection {
    private static let distance = 4.0
    private static let offset = SIMD2<Double>(0.39, 0.32)
    private static let corners: [Axis] = [-0.5, 0.5].flatMap { (x: Double) in
        [-0.5, 0.5].flatMap { (y: Double) in [-0.5, 0.5].map { Axis(x, y, $0) } }
    }

    private static func project(_ v: Axis, offset: SIMD2<Double> = offset) -> SIMD2<Double> {
        let depth = 0.5 - v.z
        return (SIMD2(v.x, v.y) + offset * depth) / (1 + depth / distance)
    }

    private static func extent(_ rotation: simd_quatd) -> CGRect {
        let points = corners.map { project(rotation.act($0)) }
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    private static let restingExtent = extent(CubePose().rotation)
    let haloMargin: CGFloat
    let side: CGFloat
    let frontFrame: CGRect
    let faces: [Face: ProjectedFace]
    let outline: CGPath
    let rimEdges: [RimEdge]

    init(bounds: CGRect, orientation: simd_quatd, labels: CubePose, extraWidth: CGFloat = 0) {
        let baseWidth = bounds.width - extraWidth
        haloMargin = min(40, floor(min(baseWidth, bounds.height) * 0.046))
        let width = max(1, baseWidth - 2 * haloMargin)
        let height = max(1, bounds.height - 2 * haloMargin)
        let rest = Self.restingExtent
        let side = max(1, floor(min(width / rest.width, height / rest.height)))
        self.side = side
        let wide = side + extraWidth
        let front = CGRect(x: round(bounds.midX - extraWidth / 2 - (rest.midX + 0.5) * side),
                           y: round(bounds.midY - (rest.midY + 0.5) * side), width: wide, height: side)
        frontFrame = front
        let extent = Self.extent(orientation)
        let scale = min(side, width / extent.width, height / extent.height)
        let origin = CGPoint(x: front.midX + side * rest.midX - scale * extent.midX,
                             y: front.midY + side * rest.midY - scale * extent.midY)

        // The box widens only at rest. Shift the camera with its right edge so the
        // receding side keeps the same depth, even on an ultrawide display.
        let offset = Self.offset + SIMD2(extraWidth / (2 * side * Self.distance), 0)

        faces = Dictionary(uniqueKeysWithValues: Face.allCases.map { face in
            let normal = orientation.act(face.normal)
            let lateral = face == labels.right || face == labels.right.opposite
            let size = CGSize(width: lateral ? side : wide, height: side)
            let center = normal * (lateral ? wide / side : 1) * 0.5
            let uv = Self.project(center, offset: offset)
            let w = 1 + (0.5 - center.z) / Self.distance
            func tangent(_ axis: Axis) -> (CGPoint, Double) {
                let v = orientation.act(axis)
                let derivative = (SIMD2(v.x, v.y) - offset * v.z + uv * (v.z / Self.distance)) / w
                return (CGPoint(x: derivative.x * scale / side, y: derivative.y * scale / side),
                        -v.z / (Self.distance * w * side))
            }
            let (x, y) = labels.axes(for: face)
            // Keep the engraving fixed to the cube when text turns upright on release.
            let grain = CubePose().axes(for: face).0
            let angle = atan2(simd_dot(grain, y), simd_dot(grain, x))
            let (dx, wx) = tangent(x), (dy, wy) = tangent(y)
            return (face, ProjectedFace(size: size, center: CGPoint(x: origin.x + uv.x * scale, y: origin.y + uv.y * scale),
                                        xAxis: dx, yAxis: dy, depthX: wx, depthY: wy,
                                        normal: normal, materialAngle: angle))
        })
        (outline, rimEdges) = Self.roundedRim(faces, labels: labels, radius: min(26, scale * 0.034))
    }

    func face(at point: CGPoint) -> Face? {
        guard outline.contains(point) else { return nil }
        return Face.allCases.first { faces[$0]!.contains(point) }
    }

    // A rim edge has one visible face and one hidden neighbor. Trace clockwise
    // so the left-hand perpendicular always points out into the halo.
    struct RimEdge {
        let start, end: CGPoint
        let id: Int
    }

    // Clip the entire solid once. Rounding six separate cards cuts holes where they meet.
    private static func roundedRim(_ faces: [Face: ProjectedFace], labels: CubePose,
                                   radius: CGFloat) -> (CGPath, [RimEdge]) {
        let visible = Set(Face.allCases.filter { faces[$0]!.visible }.map(\.normal))
        // Chain edges by their original 3D corners, even when two project almost on top of each other.
        var links: [Axis: (next: Axis, vertex: CGPoint, edge: RimEdge)] = [:]
        for (index, face) in Face.allCases.enumerated() where visible.contains(face.normal) {
            let plane = faces[face]!
            let w = plane.size.width / 2, h = plane.size.height / 2
            let (x, y) = labels.axes(for: face)
            let keys = [face.normal - x - y, face.normal - x + y, face.normal + x + y, face.normal + x - y]
            let corners = [plane.point(x: -w, y: -h), plane.point(x: -w, y: h),
                           plane.point(x: w, y: h), plane.point(x: w, y: -h)]
            for (i, neighbor) in [-x, y, x, -y].enumerated() where !visible.contains(neighbor) {
                let j = (i + 1) % 4
                let a = corners[i], b = corners[j]
                // Leave lightning contacts on the straight section, including on foreshortened edges.
                let dx = b.x - a.x, dy = b.y - a.y
                let trim = min(0.25, radius / max(1, hypot(dx, dy)))
                let start = CGPoint(x: a.x + trim * dx, y: a.y + trim * dy)
                let end = CGPoint(x: b.x - trim * dx, y: b.y - trim * dy)
                links[keys[i]] = (keys[j], a, RimEdge(start: start, end: end, id: index * 4 + i))
            }
        }
        let path = CGMutablePath()
        var edges: [RimEdge] = []
        if let first = links.values.min(by: { $0.edge.id < $1.edge.id }) {
            path.move(to: first.edge.start)
            var current = first
            for _ in 0..<links.count {
                edges.append(current.edge)
                path.addLine(to: current.edge.end)
                current = links[current.next]!
                path.addQuadCurve(to: current.edge.start, control: current.vertex)
            }
            path.closeSubpath()
        }
        return (path, edges)
    }
}
