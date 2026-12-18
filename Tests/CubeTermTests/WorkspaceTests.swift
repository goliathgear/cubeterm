import AppKit
import XCTest
@testable import CubeTerm

@MainActor
final class WorkspaceTests: XCTestCase {
    func testUnvisitedFacesStayDormantUntilTheTurnCommits() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 760, height: 680)
        let window = CubeWindow(cubeSize: frame.size)
        let space = WorkspaceView(frame: frame, command: ShellCommand(path: "/bin/sh", login: false))
        window.contentView = space
        window.makeKeyAndOrderFront(nil)
        space.start()
        defer { space.stop(); window.orderOut(nil) }

        func pids() -> [Face: pid_t] {
            space.panels.compactMapValues { $0.session?.process.shellPid }
        }
        let initial = pids()
        XCTAssertEqual(Set(initial.keys), [.front])
        XCTAssertGreaterThan(try XCTUnwrap(initial[.front]), 0)
        space.start()
        window.setContentSize(NSSize(width: 810, height: 720))
        space.layoutSubtreeIfNeeded()
        for (face, panel) in space.panels where face != .front {
            panel.refreshContent()
            XCTAssertNil(panel.session)
            XCTAssertTrue(panel.displayedTitle.isEmpty)
            XCTAssertNil(panel.preview.layer?.contents)
        }

        // Sweep past another face, then cancel before committing the turn.
        let start = try XCTUnwrap(space.projection.faces[.front]).center
        XCTAssertTrue(space.beginDrag(at: start))
        space.drag(to: CGPoint(x: start.x - space.projection.side * 0.48, y: start.y))
        XCTAssertEqual(pids(), initial)
        space.endDrag(cancel: true)
        space.prepareForTyping()
        XCTAssertEqual(pids(), initial)

        // A click brings the side all the way forward. The new shell inherits the resized grid.
        let side = try XCTUnwrap(space.projection.faces[.right]).center
        XCTAssertTrue(space.beginDrag(at: side))
        space.endDrag()
        if space.isSettling { XCTAssertEqual(pids(), initial) }
        space.prepareForTyping()
        XCTAssertEqual(space.pose.front, .right)
        let afterClick = pids()
        XCTAssertEqual(Set(afterClick.keys), [.front, .right])
        XCTAssertEqual(afterClick[.front], initial[.front])
        XCTAssertGreaterThan(try XCTUnwrap(afterClick[.right]), 0)
        XCTAssertEqual(space.current.getWindowSize().ws_col, space.panels[.front]?.session?.getWindowSize().ws_col)
        XCTAssertTrue(window.firstResponder === space.current)

        // Return to both faces and check the exact processes, not just the count.
        for turn in [Turn.left, .right] {
            space.rotate(turn)
            space.prepareForTyping()
            XCTAssertEqual(pids(), afterClick)
        }
        space.rotate(.up)
        let skipped = space.isSettling
        space.rotate(.down)
        space.prepareForTyping()
        if skipped { XCTAssertEqual(pids(), afterClick) }
    }

    func testWindowDragAndBackgroundPTYs() async throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 720, height: 470)
        let window = CubeWindow(cubeSize: frame.size)
        window.isReleasedWhenClosed = false
        let workspace = WorkspaceView(frame: frame, command: ShellCommand(path: "/bin/sh", login: false))
        window.contentView = workspace
        window.makeKeyAndOrderFront(nil)
        workspace.start()
        defer { workspace.stop(); window.orderOut(nil) }

        let front = workspace.current
        let originalPID = front.process.shellPid
        let size = front.getWindowSize()
        XCTAssertGreaterThan(size.ws_row, 0)
        XCTAssertGreaterThan(size.ws_col, 0)
        XCTAssertEqual(workspace.panels.values.compactMap(\.session).count, 1)
        XCTAssertTrue(front.process.running && originalPID > 0)

        func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y),
                modifierFlags: .shift, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
        // The output includes the face through shell expansion, so local echo cannot satisfy the assertion.
        front.send(txt: "sleep 0.6 && printf 'origin=%s\\n' \"$CUBETERM_FACE\"\r")
        try mouse(.leftMouseDown, x: 480, y: 240)
        try mouse(.leftMouseDragged, x: 320, y: 240)
        XCTAssertTrue(workspace.moved)
        XCTAssertNil(workspace.panels[.right]?.session)
        XCTAssertEqual(front.getWindowSize().ws_col, size.ws_col)
        XCTAssertEqual(front.getWindowSize().ws_row, size.ws_row)
        try mouse(.leftMouseUp, x: 320, y: 240)
        try await waitFor { workspace.pose.front == .right }
        let right = workspace.current
        XCTAssertEqual(workspace.panels.values.compactMap(\.session).count, 2)
        XCTAssertNil(workspace.panels[.top]?.session)
        XCTAssertTrue(window.firstResponder === right)
        right.send(txt: "printf 'here=%s\\n' \"$CUBETERM_FACE\"\r")
        try await waitFor {
            String(decoding: front.getBufferAsData(), as: UTF8.self).contains("origin=Front") &&
            String(decoding: right.getBufferAsData(), as: UTF8.self).contains("here=Right")
        }
        XCTAssertFalse(String(decoding: right.getBufferAsData(), as: UTF8.self).contains("origin=Front"))

        // A short vertical drag cancels; a full keyboard-style turn reaches the top.
        try mouse(.leftMouseDown, x: 250, y: 250)
        try mouse(.leftMouseDragged, x: 250, y: 265)
        try mouse(.leftMouseUp, x: 250, y: 265)
        try await waitFor { !workspace.isSettling }
        XCTAssertEqual(workspace.pose.front, .right)
        XCTAssertNil(workspace.panels[.top]?.session)
        workspace.rotate(.up)
        workspace.prepareForTyping()
        XCTAssertEqual(workspace.pose.front, .top)
        XCTAssertTrue(workspace.current.process.running)
        XCTAssertEqual(workspace.panels.values.compactMap(\.session).count, 3)
        workspace.rotate(.down)
        workspace.rotate(.left)
        try await waitFor { workspace.pose.front == .front }
        XCTAssertTrue(workspace.current === front)
        XCTAssertTrue(window.firstResponder === front)
        XCTAssertEqual(front.process.shellPid, originalPID)
        // A background shell changes its ANSI colors twice without coming to the front.
        let sidePanel = try XCTUnwrap(workspace.panels[.right])
        func hasColor(red: Bool) -> Bool {
            guard let raw = sidePanel.preview.layer?.contents,
                  CFGetTypeID(raw as CFTypeRef) == CGImage.typeID else { return false }
            let pixels = NSBitmapImageRep(cgImage: raw as! CGImage)
            for y in stride(from: 0, to: pixels.pixelsHigh, by: 4) {
                guard let color = pixels.colorAt(x: 25, y: y)?.usingColorSpace(.sRGB) else { continue }
                let marker = red ? color.redComponent : color.blueComponent
                let other = red ? color.blueComponent : color.redComponent
                if color.alphaComponent > 0.9 && marker > 0.8 && other < 0.25 { return true }
            }
            return false
        }
        for (isRed, rgb) in [(true, "250;30;30"), (false, "30;30;250")] {
            right.send(txt: "printf '\\033[2J\\033[H\\033[48;2;\(rgb)m%40s\\033[0m\\n' ' ' \r")
            try await waitFor { hasColor(red: isRed) }
        }

        window.setContentSize(NSSize(width: 850, height: 510))
        workspace.layoutSubtreeIfNeeded()
        try await waitFor { front.getWindowSize().ws_col > size.ws_col }
        XCTAssertEqual(right.getWindowSize().ws_col, front.getWindowSize().ws_col)

        let priorPID = right.process.shellPid
        right.send(txt: "exit 7\r")
        try await waitFor { right.process.running && right.process.shellPid != priorPID }
        XCTAssertNil(right.status)
        XCTAssertTrue(window.firstResponder === front)
        XCTAssertEqual(front.process.shellPid, originalPID)
        right.send(txt: "printf 'restarted=%s\\n' \"$CUBETERM_FACE\"\r")
        try await waitFor {
            String(decoding: right.getBufferAsData(), as: UTF8.self).contains("restarted=Right")
        }
    }

    func testRepeatedExitRestartsOnlyTheFrontShellAndStopDisarmsRestart() async throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let frame = CGRect(x: 0, y: 0, width: 700, height: 600)
        let window = CubeWindow(cubeSize: frame.size)
        let workspace = WorkspaceView(frame: frame, command: ShellCommand(path: "/bin/sh", login: false),
                                      defaults: defaults)
        window.contentView = workspace
        window.makeKeyAndOrderFront(nil)
        workspace.start()
        defer { workspace.stop(); window.orderOut(nil) }
        // Visit every face before checking that repeated exits preserve the other five PTYs.
        for turn in [Turn.right, .right, .right, .right, .up, .down, .down, .up] {
            workspace.rotate(turn)
            workspace.prepareForTyping()
        }
        XCTAssertEqual(workspace.pose.front, .front)
        let sessions = workspace.panels.compactMapValues(\.session)
        XCTAssertEqual(Set(sessions.values.map { $0.process.shellPid }).count, 6)
        XCTAssertTrue(sessions.values.allSatisfy { $0.process.running && $0.process.shellPid > 0 })
        let otherPIDs = sessions.filter { $0.key != .front }.mapValues { $0.process.shellPid }
        let session = workspace.current
        let original = session.process.shellPid
        workspace.setScrollbackLines(31)
        XCTAssertEqual(session.process.shellPid, original)
        for _ in 0..<4 {
            let pid = session.process.shellPid
            session.feed(text: "OLD_SESSION_MARKER")
            session.send(txt: "exit")
            let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            window.sendEvent(enter)
            try await waitFor { session.process.running && session.process.shellPid > 0 && session.process.shellPid != pid }
            XCTAssertNil(session.status)
            XCTAssertFalse(String(decoding: session.getBufferAsData(), as: UTF8.self).contains("OLD_SESSION_MARKER"))
            XCTAssertTrue(window.firstResponder === session)
        }
        for (face, pid) in otherPIDs { XCTAssertEqual(workspace.panels[face]?.session?.process.shellPid, pid) }
        session.send(txt: "printf 'ready=%s\\n' \"$CUBETERM_FACE\"\r")
        try await waitFor { String(decoding: session.getBufferAsData(), as: UTF8.self).contains("ready=Front") }
        XCTAssertEqual(session.backgroundOpacity, 0)
        session.feed(text: String(repeating: "line\r\n", count: 120))
        let lines = try XCTUnwrap(session.terminalContentSnapshot(region: .all))
        XCTAssertEqual(lines.rows.count - lines.dimensions.rows, 31)
        workspace.stop()
        try await waitFor { sessions.values.allSatisfy { $0.status != nil && !$0.process.running } }
    }

    func testRepeatedStartupFailureStopsRestarting() async throws {
        _ = NSApplication.shared
        let session = ShellSession(face: .front, frame: CGRect(x: 0, y: 0, width: 480, height: 320))
        defer { session.stopShell() }
        session.launch(ShellCommand(path: "/usr/bin/false", login: false))
        try await waitFor { session.status?.contains("keeps exiting") == true }
        XCTAssertFalse(session.process.running)
        session.launch(ShellCommand(path: "/bin/sh", login: false))
        try await waitFor { session.process.running && session.status == nil }
    }

    private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(6)
        while !condition() && Date() < deadline { try await Task.sleep(nanoseconds: 15_000_000) }
        _ = try XCTUnwrap(condition() ? true : nil, "Timed out waiting for the window or shell", file: file, line: line)
    }
}
