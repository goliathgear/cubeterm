import AppKit
import QuartzCore
import XCTest
@testable import CubeTerm

@MainActor
final class CubeWindowTests: XCTestCase {
    func testRearEdgesRecedeAndAllThreeFacesShareTheirCorners() throws {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 750)
        let pose = CubePose()
        let projection = CubeProjection(bounds: bounds, orientation: pose.rotation, labels: pose)
        let front = try XCTUnwrap(projection.faces[.front])
        let top = try XCTUnwrap(projection.faces[.top])
        let right = try XCTUnwrap(projection.faces[.right])
        let h = projection.side / 2
        let corner = front.point(x: h, y: h)
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        XCTAssertLessThan(distance(corner, top.point(x: h, y: -h)), 0.001)
        XCTAssertLessThan(distance(corner, right.point(x: -h, y: h)), 0.001)
        XCTAssertLessThan(distance(top.point(x: h, y: h), right.point(x: h, y: h)), 0.001)
        let nearWidth = distance(front.point(x: -h, y: h), corner)
        let farWidth = distance(top.point(x: -h, y: h), top.point(x: h, y: h))
        let farHeight = distance(right.point(x: h, y: -h), right.point(x: h, y: h))
        XCTAssertEqual(nearWidth, projection.side, accuracy: 0.001)
        XCTAssertEqual(farWidth / nearWidth, 0.80, accuracy: 0.001)
        XCTAssertEqual(farHeight, farWidth, accuracy: 0.001)
    }

    func testNativeFaceLayersFollowTheSilhouetteAtRestAndDuringDiagonalDrag() throws {
        _ = NSApplication.shared
        let bounds = CGRect(x: 0, y: 0, width: 740, height: 700)
        let window = CubeWindow(cubeSize: bounds.size)
        let workspace = WorkspaceView(frame: bounds)
        window.contentView = workspace
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        window.displayIfNeeded()
        XCTAssertFalse(window.styleMask.contains(.titled))
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor.alphaComponent, 0)
        XCTAssertNil(workspace.projection.face(at: CGPoint(x: 1, y: 1)))
        XCTAssertNil(workspace.hitTest(CGPoint(x: 1, y: 1)))
        XCTAssertFalse(workspace.beginDrag(at: CGPoint(x: 1, y: 1)))
        let root = try XCTUnwrap(workspace.layer)

        func verifyMountedFaces() throws {
            let projection = workspace.projection
            for (face, panel) in workspace.panels {
                let plane = try XCTUnwrap(projection.faces[face])
                XCTAssertEqual(panel.isHidden, !plane.visible)
                guard plane.visible else { continue }
                if face == workspace.pose.front {
                    XCTAssertTrue(try XCTUnwrap(panel.session).isDescendant(of: panel.card))
                } else {
                    XCTAssertNil(panel.session)
                }
                let card = try XCTUnwrap(panel.card.layer)
                // Check what Core Animation actually projects, including AppKit's backing-layer anchor.
                for fraction in [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.1, y: 0.8), CGPoint(x: 0.8, y: 0.1)] {
                    let local = CGPoint(x: fraction.x * card.bounds.width, y: fraction.y * card.bounds.height)
                    let actual = card.convert(local, to: root)
                    let x = (fraction.x - 0.5) * projection.side, y = (fraction.y - 0.5) * projection.side
                    let expected = plane.point(x: x, y: y)
                    XCTAssertEqual(actual.x, expected.x, accuracy: 1, "\(face) x")
                    XCTAssertEqual(actual.y, expected.y, accuracy: 1, "\(face) y")
                    XCTAssertEqual(projection.face(at: expected), face)
                }
            }
        }

        XCTAssertEqual(Set(workspace.panels.filter { !$0.value.isHidden }.map(\.key)), [.front, .right, .top])
        try verifyMountedFaces()
        let side = try XCTUnwrap(workspace.projection.faces[.right]).center
        XCTAssertTrue(workspace.beginDrag(at: side))
        workspace.drag(to: CGPoint(x: side.x - 132, y: side.y - 94))
        XCTAssertTrue(workspace.moved)
        let front = try XCTUnwrap(workspace.projection.faces[.front])
        XCTAssertGreaterThan(abs(front.xAxis.y) + abs(front.yAxis.x), 0.05)
        try verifyMountedFaces()
        workspace.endDrag(cancel: true)
        workspace.prepareForTyping()
        XCTAssertEqual(workspace.pose, CubePose())
        try verifyMountedFaces()
    }
}
