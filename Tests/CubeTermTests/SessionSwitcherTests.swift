import AppKit
import XCTest
@testable import CubeTerm

@MainActor
final class SessionSwitcherTests: XCTestCase {
    private func withWindow(_ test: (CubeWindow, WorkspaceView) throws -> Void) throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let frame = CGRect(x: 0, y: 0, width: 720, height: 680)
        let window = CubeWindow(cubeSize: frame.size)
        let space = WorkspaceView(frame: frame, command: ShellCommand(path: "/bin/sh", login: false), defaults: defaults)
        window.contentView = space
        window.makeKeyAndOrderFront(nil)
        space.start()
        defer { space.stop(); window.orderOut(nil) }
        try test(window, space)
    }

    private func key(_ window: CubeWindow, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [],
                     text: String? = nil) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: text == nil ? .flagsChanged : .keyDown,
            location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: text ?? "",
            charactersIgnoringModifiers: text ?? "", isARepeat: false, keyCode: code))
        window.sendEvent(event)
    }

    private func click(_ window: CubeWindow, at point: NSPoint, onButton: Bool) throws {
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        // A native button tracks through mouse-up inside its mouseDown call.
        if onButton { NSApp.postEvent(try mouse(.leftMouseUp), atStart: true) }
        window.sendEvent(try mouse(.leftMouseDown))
        if !onButton { window.sendEvent(try mouse(.leftMouseUp)) }
    }

    func testEitherOptionKeyTogglesOnlyWhenUsedAlone() throws {
        try withWindow { window, space in
            try key(window, 58, .option)
            XCTAssertNil(space.sessionSwitcher)
            try key(window, 58)
            let list = try XCTUnwrap(space.sessionSwitcher)
            XCTAssertEqual(list.rows.map(\.face), [.front])
            XCTAssertTrue(list.rows[0].toolTip?.contains(space.current.hostname) == true)
            XCTAssertTrue(list.rows[0].toolTip?.contains("Current session") == true)
            try key(window, 61, .option)
            try key(window, 61)
            XCTAssertNil(space.sessionSwitcher)
            XCTAssertTrue(window.firstResponder === space.current)

            try key(window, 58, .option)
            try key(window, 55, [.command, .option])
            try key(window, 55, .option)
            try key(window, 58)
            XCTAssertNil(space.sessionSwitcher)
            try key(window, 61, .option)
            try key(window, 3, .option, text: "f")
            try key(window, 61)
            XCTAssertNil(space.sessionSwitcher)
            let front = try XCTUnwrap(space.projection.faces[.front])
            XCTAssertTrue(space.beginDrag(at: front.center))
            try key(window, 58, .option)
            try key(window, 58)
            XCTAssertNil(space.sessionSwitcher)
            space.endDrag(cancel: true)
            XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
        }
    }

    func testClickOppositeSessionPreservesProcessesAndSkipsDormantFaces() throws {
        try withWindow { window, space in
            let front = space.current
            front.feed(text: "session-marker\r\n")
            for _ in 0..<2 {
                space.rotate(.up)
                space.prepareForTyping()
            }
            XCTAssertEqual(space.pose.front, .back)
            let pids = space.panels.compactMapValues { $0.session?.process.shellPid }
            XCTAssertEqual(Set(pids.keys), [.front, .top, .back])
            let previous = space.pose
            try key(window, 61, .option)
            try key(window, 61)
            let list = try XCTUnwrap(space.sessionSwitcher)
            XCTAssertEqual(list.rows.map(\.face), [.front, .back, .top])
            let row = list.rows[0]
            let point = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            XCTAssertTrue(space.hitTest(point) === row)
            try click(window, at: point, onButton: true)
            XCTAssertNil(space.sessionSwitcher)
            XCTAssertFalse(space.isDragging)
            space.prepareForTyping()
            XCTAssertEqual(space.pose, previous.turned(.right).turned(.right))
            XCTAssertTrue(window.firstResponder === front)
            XCTAssertTrue(space.current === front)
            XCTAssertTrue(String(decoding: front.getBufferAsData(), as: UTF8.self).contains("session-marker"))
            XCTAssertEqual(space.panels.compactMapValues { $0.session?.process.shellPid }, pids)
        }
    }

    func testOutsideClickDismissesWithoutTurningOrStartingShells() throws {
        try withWindow { window, space in
            let original = space.current
            space.switchToSession(on: .back)
            XCTAssertFalse(space.isSettling)
            window.switchSession(nil)
            let point = try XCTUnwrap(space.projection.faces[.right]).center
            try click(window, at: point, onButton: false)
            XCTAssertNil(space.sessionSwitcher)
            XCTAssertFalse(space.isSettling)
            XCTAssertTrue(window.firstResponder === original)
            XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
        }
    }

    func testKeyboardChoiceCancellationAndSmallWindow() throws {
        try withWindow { window, space in
            for turn in [Turn.right, .right, .right, .right, .up, .down, .down] {
                space.rotate(turn)
                space.prepareForTyping()
            }
            window.setContentSize(NSSize(width: 382, height: 360))
            space.layoutSubtreeIfNeeded()
            window.switchSession(nil)
            let list = try XCTUnwrap(space.sessionSwitcher)
            XCTAssertEqual(list.rows.map(\.face), Face.allCases)
            XCTAssertTrue(space.projection.frontFrame.contains(list.frame))
            XCTAssertTrue(list.rows.allSatisfy { list.bounds.contains($0.frame) })
            try key(window, 125, text: String(Turn.down.arrow))
            try key(window, 36, text: "\r")
            space.prepareForTyping()
            XCTAssertNil(space.sessionSwitcher)
            XCTAssertEqual(space.pose.front, .front)
            window.switchSession(nil)
            try key(window, 126, text: String(Turn.up.arrow))
            try key(window, 53, text: "\u{1b}")
            XCTAssertNil(space.sessionSwitcher)
            XCTAssertTrue(window.firstResponder === space.current)
            XCTAssertEqual(space.pose.front, .front)
            window.switchSession(nil)
            window.resignKey()
            XCTAssertNil(space.sessionSwitcher)
        }
    }
}
