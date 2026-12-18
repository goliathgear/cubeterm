import AppKit
import XCTest
@testable import CubeTerm

@MainActor
final class StartupCommandTests: XCTestCase {
    func testPanelSavesByFaceAndAllowsClearing() throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let frame = CGRect(x: 0, y: 0, width: 640, height: 600)
        let space = WorkspaceView(frame: frame, defaults: defaults)
        space.rotate(.right)
        space.prepareForTyping()
        let panel = SettingsPanel()
        defer { panel.close() }
        panel.show(for: space)
        let controls = try XCTUnwrap(panel.contentView).subviews
        let fields = controls.compactMap { $0 as? NSTextField }
        XCTAssertTrue(fields.contains { $0.stringValue == "Viewing Right" })
        let buttons = controls.compactMap { $0 as? NSButton }
        let save = try XCTUnwrap(buttons.first { $0.title == "Save" })
        let cancel = try XCTUnwrap(buttons.first { $0.title == "Cancel" })
        var inputs: [Face: NSTextField] = [:]
        for face in Face.allCases {
            let input = try XCTUnwrap(fields.first { $0.identifier?.rawValue == "startup.\(face.rawValue)" })
            XCTAssertTrue(input.stringValue.isEmpty)
            input.stringValue = "ssh test@\(face.rawValue).invalid"
            inputs[face] = input
        }
        space.rotate(.up)
        space.prepareForTyping()
        XCTAssertTrue(fields.contains { $0.stringValue == "Viewing Top" })
        XCTAssertEqual(inputs[.right]?.stringValue, "ssh test@Right.invalid")
        cancel.performClick(nil)
        panel.show(for: space)
        XCTAssertTrue(inputs.values.allSatisfy { $0.stringValue.isEmpty })
        for (face, input) in inputs { input.stringValue = "ssh test@\(face.rawValue).invalid" }
        save.performClick(nil)
        let restored = WorkspaceView(frame: frame, defaults: defaults)
        for face in Face.allCases {
            XCTAssertEqual(restored.startupCommands[face], "ssh test@\(face.rawValue).invalid")
        }
        XCTAssertEqual(restored.panels.values.compactMap(\.session).count, 1)
        panel.show(for: restored)
        inputs[.front]?.stringValue = "   "
        save.performClick(nil)
        XCTAssertNil(StartupCommands(defaults: defaults)[.front])
        XCTAssertEqual(StartupCommands(defaults: defaults)[.right], "ssh test@Right.invalid")
        XCTAssertNil(StartupCommands([.left: "ssh test\nexit"]))
        XCTAssertNil(StartupCommands([.left: "pwd\u{1b}[A"]))
    }

    func testOncePerShellIncludingLazyFacesAndRestarts() async throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = #"ct_runs="$ct_runs"x; printf 'started-%s=%s\n' "$CUBETERM_FACE" "$ct_runs""#
        let second = #"ct_runs="$ct_runs"y; printf 'opened-%s=%s\n' "$CUBETERM_FACE" "$ct_runs""#
        let commands = try XCTUnwrap(StartupCommands([.front: first, .right: second]))
        commands.save(to: defaults)
        let frame = CGRect(x: 0, y: 0, width: 800, height: 700)
        let window = CubeWindow(cubeSize: frame.size)
        let space = WorkspaceView(frame: frame, command: ShellCommand(path: "/bin/sh", login: false), defaults: defaults)
        window.contentView = space
        window.orderFront(nil)
        space.start()
        defer { space.stop(); window.orderOut(nil) }
        let front = space.current
        try await waitFor("started-Front=x", in: front)
        XCTAssertNil(space.panels[.right]?.session)
        space.rotate(.right)
        space.prepareForTyping()
        let right = space.current
        let pid = right.process.shellPid
        try await waitFor("opened-Right=y", in: right)
        space.rotate(.left)
        space.prepareForTyping()
        space.rotate(.right)
        space.prepareForTyping()
        XCTAssertTrue(space.current === right)
        XCTAssertEqual(right.process.shellPid, pid)

        // A save must never send input into an existing shell or SSH connection.
        space.setStartupCommands(try XCTUnwrap(StartupCommands([.right: first])))
        right.send(txt: "printf 'count-%s-%s-end\\n' \"$CUBETERM_FACE\" \"$ct_runs\"\r")
        try await waitFor("count-Right-y-end", in: right)
        XCTAssertFalse(buffer(right).contains("started-Right="))
        right.send(txt: "exit\r")
        try await waitFor("started-Right=x", in: right)
        XCTAssertNotEqual(right.process.shellPid, pid)
        XCTAssertEqual(buffer(right).components(separatedBy: "started-Right=").count, 2)
        XCTAssertEqual(buffer(front).components(separatedBy: "started-Front=").count, 2)
        XCTAssertNil(space.panels[.back]?.session)
    }

    private func buffer(_ session: ShellSession) -> String {
        String(decoding: session.getBufferAsData(), as: UTF8.self)
    }

    private func waitFor(_ text: String, in session: ShellSession, file: StaticString = #filePath,
                         line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(4)
        while !buffer(session).contains(text), Date() < deadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertTrue(buffer(session).contains(text), "Missing shell output \(text)", file: file, line: line)
    }
}
