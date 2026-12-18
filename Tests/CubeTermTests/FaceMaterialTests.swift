import AppKit
import XCTest
@testable import CubeTerm

@MainActor
final class FaceMaterialTests: XCTestCase {
    func testReadingShadeTracksOutputAndClearingTheScreen() throws {
        _ = NSApplication.shared
        let texture = try XCTUnwrap(FaceMaterial.image)
        XCTAssertEqual(texture.width, texture.height)
        let session = ShellSession(face: .front, frame: CGRect(x: 0, y: 0, width: 580, height: 540))
        XCTAssertEqual(session.backgroundOpacity, 0)
        XCTAssertFalse(session.translucentCellBackgrounds)
        XCTAssertEqual(session.textCoverage, 0)
        let rows = Int(session.getWindowSize().ws_row)
        XCTAssertGreaterThan(rows, 10)
        session.feed(text: "prompt")
        XCTAssertEqual(session.textCoverage, 1 / CGFloat(rows), accuracy: 0.001)
        session.feed(text: "\u{1B}[\(rows);1Hlast line\u{1B}[H")
        XCTAssertEqual(session.textCoverage, 1)
        session.feed(text: "\u{1B}[2J\u{1B}[H")
        XCTAssertEqual(session.textCoverage, 0)
    }

    func testEngravingStaysFixedWhenShellTextTurnsUpright() throws {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 750)
        var pending = [CubePose()]
        var visited = Set<CubePose>()
        while let pose = pending.popLast() {
            guard visited.insert(pose).inserted else { continue }
            for turn in Turn.allCases {
                let destination = pose.turned(turn)
                pending.append(destination)
                let before = CubeProjection(bounds: bounds, orientation: destination.rotation, labels: pose)
                let after = CubeProjection(bounds: bounds, orientation: destination.rotation, labels: destination)
                for face in Face.allCases {
                    let old = try XCTUnwrap(before.faces[face])
                    let new = try XCTUnwrap(after.faces[face])
                    guard new.visible else { continue }
                    func sample(_ plane: ProjectedFace) -> CGPoint {
                        plane.point(x: 100 * cos(plane.materialAngle), y: 100 * sin(plane.materialAngle))
                    }
                    XCTAssertEqual(sample(old).x, sample(new).x, accuracy: 0.001)
                    XCTAssertEqual(sample(old).y, sample(new).y, accuracy: 0.001)
                }
            }
        }
        XCTAssertEqual(visited.count, 24)
    }
}
