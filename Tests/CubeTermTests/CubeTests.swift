import XCTest
@testable import CubeTerm

final class CubeTests: XCTestCase {
    func testAllOrientationsAndInverseTurns() {
        var pending = [CubePose()]
        var visited = Set<CubePose>()
        while let pose = pending.popLast() {
            guard visited.insert(pose).inserted else { continue }
            XCTAssertEqual(pose.turned(.left).turned(.right), pose)
            XCTAssertEqual(pose.turned(.up).turned(.down), pose)
            XCTAssertEqual(pose.facing(pose.front), pose)
            XCTAssertEqual(pose.facing(pose.front.opposite), pose.turned(.right).turned(.right))
            for turn in Turn.allCases {
                XCTAssertEqual((0..<4).reduce(pose) { p, _ in p.turned(turn) }, pose)
                XCTAssertEqual(pose.facing(pose.turned(turn).front), pose.turned(turn))
                pending.append(pose.turned(turn))
            }
        }
        XCTAssertEqual(visited.count, 24)
        XCTAssertEqual(Set(visited.map(\.front)), Set(Face.allCases))
    }
}
