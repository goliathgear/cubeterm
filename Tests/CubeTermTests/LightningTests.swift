import AppKit
import QuartzCore
import simd
import XCTest
@testable import CubeTerm

@MainActor
final class LightningTests: XCTestCase {
    private let frame = CGRect(x: 0, y: 0, width: 800, height: 754)

    func testRimFollowsOutsideEdgesThroughTurns() {
        for turn in Turn.allCases {
            let pose = CubePose().turned(turn)
            for step in 0...40 {
                let axis = simd_normalize(Axis(0.6, 1, 0))
                let rotation = simd_quatd(angle: .pi * Double(step) / 20, axis: axis) * pose.rotation
                let projection = CubeProjection(bounds: frame, orientation: rotation, labels: pose)
                let edges = projection.rimEdges
                XCTAssertTrue([4, 6].contains(edges.count))
                for edge in edges {
                    let dx = edge.end.x - edge.start.x, dy = edge.end.y - edge.start.y
                    let length = hypot(dx, dy)
                    let x = (edge.start.x + edge.end.x) / 2, y = (edge.start.y + edge.end.y) / 2
                    XCTAssertNil(projection.face(at: CGPoint(x: x - dy / length, y: y + dx / length)))
                    XCTAssertNotNil(projection.face(at: CGPoint(x: x + dy / length, y: y - dx / length)))
                }
            }
        }
    }

    func testOnlyMovingObsidianGeneratesArcs() throws {
        _ = NSApplication.shared
        let space = WorkspaceView(frame: frame)
        defer { space.stop() }
        space.setSkin(.obsidian, persist: false)
        let halo = try XCTUnwrap(space.subviews.compactMap { $0 as? CubeHalo }.first)
        let arcs = halo.lightning.layer
        let start = try XCTUnwrap(space.projection.faces[.front]).center
        XCTAssertTrue(space.beginDrag(at: start))
        space.drag(to: CGPoint(x: start.x + 1, y: start.y))
        XCTAssertNil(arcs.animation(forKey: "discharge"))
        space.drag(to: CGPoint(x: start.x + 135, y: start.y - 40))
        if TurnLightning.motionAllowed {
            XCTAssertNotNil(arcs.animation(forKey: "discharge"))
            XCTAssertEqual(arcs.sublayers?.filter { !$0.isHidden }.count, space.projection.rimEdges.count)
        } else {
            XCTAssertNil(arcs.animation(forKey: "discharge"))
        }
        for skin in [CubeSkin.dice, .puzzle] {
            space.setSkin(skin, persist: false)
            space.drag(to: CGPoint(x: start.x, y: skin == .dice ? 30 : 110))
            XCTAssertTrue(arcs.isHidden)
            XCTAssertNil(arcs.animation(forKey: "discharge"))
        }
        XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
    }

    func testFasterMotionBrightensTheFlashAndItDecaysToTransparent() throws {
        let pose = CubePose()
        let projection = CubeProjection(bounds: frame, orientation: pose.rotation, labels: pose)
        let arcs = TurnLightning()
        arcs.layer.frame = frame
        func flash(_ angle: Double, _ time: Double) throws -> Float {
            arcs.energize(projection, angle: angle, time: time, scale: 2)
            let fade = try XCTUnwrap(arcs.layer.animation(forKey: "discharge") as? CABasicAnimation)
            XCTAssertEqual(fade.toValue as? Int, 0)
            XCTAssertLessThan(fade.duration, 0.4)
            XCTAssertEqual(arcs.layer.opacity, 0)
            return try XCTUnwrap(fade.fromValue as? NSNumber).floatValue
        }
        let slow = try flash(0.01, 10)
        let fast = try flash(0.15, 10 + 1.0 / 60)
        XCTAssertGreaterThan(fast, slow)
        arcs.stop()
        XCTAssertNil(arcs.layer.animation(forKey: "discharge"))
    }
}
