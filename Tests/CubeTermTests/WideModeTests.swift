import AppKit
import XCTest
@testable import CubeTerm

@MainActor
final class WideModeTests: XCTestCase {
    private let size = CGSize(width: 480, height: 450)

    private func makeWindow(defaults: UserDefaults) -> (CubeWindow, WorkspaceView) {
        _ = NSApplication.shared
        let window = CubeWindow(cubeSize: size)
        let workspace = WorkspaceView(frame: CGRect(origin: .zero, size: size),
            command: ShellCommand(path: "/bin/sh", login: false), defaults: defaults)
        window.contentView = workspace
        window.center()
        window.makeKeyAndOrderFront(nil)
        workspace.start()
        return (window, workspace)
    }

    private func mouse(_ window: CubeWindow, _ type: NSEvent.EventType, screen: CGPoint,
                       clicks: Int = 1, shift: Bool = false) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: screen),
            modifierFlags: shift ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
        window.sendEvent(event)
    }

    private func settle(_ space: WorkspaceView) async throws {
        let deadline = Date().addingTimeInterval(3)
        while space.isSettling && Date() < deadline { try await Task.sleep(nanoseconds: 15_000_000) }
        XCTAssertFalse(space.isSettling)
    }

    func testDoubleClickResizesTheLiveGridAndRestoresTheWindow() async throws {
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (window, space) = makeWindow(defaults: defaults)
        defer { space.stop(); window.orderOut(nil) }
        let shell = space.current
        let pid = shell.process.shellPid
        let original = window.frame
        let grid = shell.getWindowSize()
        let font = shell.font
        func doubleClick() throws {
            let header = space.projection.header
            let point = window.convertPoint(toScreen: CGPoint(x: header.minX + 48, y: header.midY))
            try mouse(window, .leftMouseDown, screen: point, clicks: 2)
            try mouse(window, .leftMouseUp, screen: point, clicks: 2)
        }
        try doubleClick()
        try await settle(space)
        XCTAssertGreaterThan(shell.getWindowSize().ws_col, grid.ws_col)
        XCTAssertEqual(shell.getWindowSize().ws_row, grid.ws_row)
        XCTAssertEqual(shell.font, font)
        XCTAssertEqual(shell.process.shellPid, pid)
        XCTAssertTrue(window.firstResponder === shell)
        XCTAssertEqual(space.projection.frontFrame.width, shell.frame.width + 28)
        XCTAssertEqual(window.frame.width, window.screen?.visibleFrame.width)
        XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
        let point = shell.convert(CGPoint(x: shell.bounds.maxX - 32, y: 54), to: nil)
        XCTAssertTrue(space.hitTest(point) === shell)
        // Verify the shell sees the new dimensions, independent of SwiftTerm's view.
        let expected = "wide-grid=\(grid.ws_row) \(shell.getWindowSize().ws_col)"
        shell.send(txt: "printf 'wide-grid=%s\\n' \"$(stty size)\"\r")
        let deadline = Date().addingTimeInterval(3)
        while !String(decoding: shell.getBufferAsData(), as: UTF8.self).contains(expected), Date() < deadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertTrue(String(decoding: shell.getBufferAsData(), as: UTF8.self).contains(expected))
        try doubleClick()
        try await settle(space)
        XCTAssertEqual(window.frame, original)
        XCTAssertEqual(shell.getWindowSize().ws_col, grid.ws_col)
    }

    func testEdgeDragStopsAtScreenAndEscapeRestoresPriorWidth() throws {
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (window, space) = makeWindow(defaults: defaults)
        defer { space.stop(); window.orderOut(nil) }
        let display = try XCTUnwrap(window.screen).visibleFrame
        let original = window.frame
        let face = space.projection.frontFrame
        let start = window.convertPoint(toScreen: CGPoint(x: face.minX + 4, y: face.midY))
        try mouse(window, .leftMouseDown, screen: start)
        try mouse(window, .leftMouseDragged, screen: CGPoint(x: display.minX - 120, y: start.y))
        XCTAssertEqual(window.frame.minX, display.minX)
        XCTAssertEqual(window.frame.maxX, original.maxX)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.sendEvent(escape)
        try mouse(window, .leftMouseUp, screen: start)
        XCTAssertEqual(window.frame, original)
        XCTAssertEqual(space.projection.frontFrame, face)
        XCTAssertEqual(space.wideMode.extra, 0)
        XCTAssertTrue(window.firstResponder === space.current)
    }

    func testEdgeDragsAndPerFaceWidthsSurviveTurnsAndRelaunch() async throws {
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (window, space) = makeWindow(defaults: defaults)
        defer { space.stop(); window.orderOut(nil) }
        func dragEdge(left: Bool, by delta: CGFloat) throws {
            let face = space.projection.frontFrame
            let point = CGPoint(x: left ? face.minX + 6 : face.maxX - 6, y: face.midY)
            let start = window.convertPoint(toScreen: point)
            let end = CGPoint(x: start.x + delta, y: start.y)
            let original = window.frame
            try mouse(window, .leftMouseDown, screen: start)
            try mouse(window, .leftMouseDragged, screen: end)
            try mouse(window, .leftMouseUp, screen: end)
            XCTAssertEqual(left ? window.frame.maxX : window.frame.minX, left ? original.maxX : original.minX)
        }
        let front = space.current
        let columns = front.getWindowSize().ws_col
        try dragEdge(left: false, by: 140)
        XCTAssertEqual(window.frame.width, size.width + 140)
        XCTAssertGreaterThan(front.getWindowSize().ws_col, columns)
        let wideColumns = front.getWindowSize().ws_col
        space.rotate(.right)
        try await settle(space)
        XCTAssertEqual(space.pose.front, .right)
        XCTAssertEqual(window.frame.width, size.width)
        XCTAssertEqual(space.current.getWindowSize().ws_col, columns)
        XCTAssertEqual(front.getWindowSize().ws_col, wideColumns)
        try dragEdge(left: true, by: -80)
        XCTAssertEqual(window.frame.width, size.width + 80)
        space.toggleWideMode()
        space.prepareForTyping()
        XCTAssertEqual(window.frame.width, size.width)
        space.toggleWideMode()
        space.prepareForTyping()
        XCTAssertEqual(window.frame.width, size.width + 80)
        space.switchToSession(on: .front)
        try await settle(space)
        XCTAssertTrue(space.current === front)
        XCTAssertEqual(window.frame.width, size.width + 140)
        XCTAssertEqual(front.getWindowSize().ws_col, wideColumns)
        let (second, restored) = makeWindow(defaults: defaults)
        defer { restored.stop(); second.orderOut(nil) }
        XCTAssertEqual(second.frame.width, size.width + 140)
        restored.rotate(.right)
        restored.prepareForTyping()
        XCTAssertEqual(second.frame.width, size.width + 80)
        XCTAssertEqual(restored.panels.values.compactMap(\.session).count, 2)
    }

    func testWideDragUsesScreenCoordinatesAndEscapingPreservesSession() async throws {
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (window, space) = makeWindow(defaults: defaults)
        defer { space.stop(); window.orderOut(nil) }
        space.toggleWideMode()
        space.prepareForTyping()
        let wide = window.frame
        let start = window.convertPoint(toScreen: space.projection.faces[.front]!.center)
        let end = CGPoint(x: start.x - space.projection.side * 0.48, y: start.y)
        try mouse(window, .leftMouseDown, screen: start, shift: true)
        try mouse(window, .leftMouseDragged, screen: end, shift: true)
        space.endDrag(cancel: true)
        try await settle(space)
        XCTAssertEqual(window.frame, wide)
        XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
        try mouse(window, .leftMouseDown, screen: start, shift: true)
        try mouse(window, .leftMouseDragged, screen: end, shift: true)
        try await settle(space)
        XCTAssertEqual(window.frame.width, size.width)
        try mouse(window, .leftMouseUp, screen: end)
        try await settle(space)
        XCTAssertEqual(space.pose.front, .right)
        space.rotate(.left)
        space.prepareForTyping()
        XCTAssertEqual(window.frame, wide)
    }

    func testWideProjectionMatchesAllSeamsAndHitAreasAfterPoleTurns() throws {
        var pose = CubePose()
        for turn in [Turn.up, .right, .down, .left, .left, .up] {
            pose = pose.turned(turn)
            let box = CubeProjection(bounds: CGRect(x: 0, y: 0, width: 1600, height: 600),
                                     orientation: pose.rotation, labels: pose, extraWidth: 960)
            let front = try XCTUnwrap(box.faces[pose.front])
            let top = try XCTUnwrap(box.faces[pose.up])
            let right = try XCTUnwrap(box.faces[pose.right])
            let w = front.size.width / 2, h = box.side / 2
            XCTAssertEqual(front.size.width, box.side + 960)
            XCTAssertEqual(front.xAxis.x, 1, accuracy: 0.0001)
            XCTAssertEqual(front.yAxis.y, 1, accuracy: 0.0001)
            for (a,b) in [(front.point(x: w, y: h), top.point(x: w, y: -h)),
                          (front.point(x: w, y: -h), right.point(x: -h, y: -h)),
                          (top.point(x: w, y: h), right.point(x: h, y: h))] {
                XCTAssertEqual(a.x, b.x, accuracy: 0.001)
                XCTAssertEqual(a.y, b.y, accuracy: 0.001)
            }
            XCTAssertEqual(box.face(at: front.point(x: w - 6, y: 0)), pose.front)
            XCTAssertEqual(box.face(at: top.center), pose.up)
            XCTAssertEqual(box.face(at: right.center), pose.right)
        }
    }
}
