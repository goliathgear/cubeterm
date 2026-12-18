import AppKit
import XCTest
@testable import CubeTerm

@MainActor
final class ScrollbackTests: XCTestCase {
    func testLiveLimitAndPersistence() throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let frame = CGRect(x: 0, y: 0, width: 500, height: 420)
        let space = WorkspaceView(frame: frame, defaults: defaults)
        func history(_ session: ShellSession) throws -> Int {
            let snapshot = try XCTUnwrap(session.terminalContentSnapshot(region: .all))
            return snapshot.rows.count - snapshot.dimensions.rows
        }
        XCTAssertEqual(space.scrollbackLines, 2000)
        space.current.feed(text: String(repeating: "line\r\n", count: 2100))
        XCTAssertEqual(try history(space.current), 2000)

        space.setScrollbackLines(9)
        XCTAssertEqual(try history(space.current), 9)
        XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
        space.rotate(.right)
        space.prepareForTyping()
        let later = space.current
        later.feed(text: String(repeating: "line\r\n", count: 90))
        XCTAssertEqual(try history(later), 9)
        space.rotate(.left)
        space.prepareForTyping()
        space.setScrollbackLines(43)
        later.feed(text: String(repeating: "more\r\n", count: 80))
        XCTAssertEqual(try history(later), 43)
        XCTAssertEqual(try history(space.current), 9)
        space.current.feed(text: String(repeating: "more\r\n", count: 80))
        XCTAssertEqual(try history(space.current), 43)
        let restored = WorkspaceView(frame: frame, defaults: defaults)
        XCTAssertEqual(restored.scrollbackLines, 43)
        restored.current.feed(text: String(repeating: "line\r\n", count: 90))
        XCTAssertEqual(try history(restored.current), 43)

        space.setScrollbackLines(0)
        space.current.feed(text: String(repeating: "line\r\n", count: 90))
        XCTAssertEqual(try history(space.current), 0)
        XCTAssertEqual(Scrollback.load(from: defaults), 0)
        space.setScrollbackLines(-1)
        XCTAssertEqual(space.scrollbackLines, 0)
    }

    func testSettingsCanCancelValidateAndSave() throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let space = WorkspaceView(frame: CGRect(x: 0, y: 0, width: 600, height: 520), defaults: defaults)
        let panel = SettingsPanel()
        defer { panel.close() }
        panel.show(for: space)
        let controls = try XCTUnwrap(panel.contentView).subviews
        let field = try XCTUnwrap(controls.compactMap { $0 as? NSTextField }.first { $0.isEditable })
        let buttons = controls.compactMap { $0 as? NSButton }
        let save = try XCTUnwrap(buttons.first { $0.title == "Save" })
        let cancel = try XCTUnwrap(buttons.first { $0.title == "Cancel" })
        func type(_ text: String) {
            field.stringValue = text
            panel.controlTextDidChange(Notification(name: NSText.didChangeNotification, object: field))
        }
        XCTAssertEqual(field.stringValue, "2000")
        for badInput in ["", "1.5", "-1", "1000001", "2000x"] {
            type(badInput)
            XCTAssertFalse(save.isEnabled)
        }
        type("7500")
        XCTAssertTrue(save.isEnabled)
        cancel.performClick(nil)
        XCTAssertEqual(space.scrollbackLines, 2000)
        panel.show(for: space)
        XCTAssertEqual(field.stringValue, "2000")
        type("4096")
        save.performClick(nil)
        XCTAssertEqual(space.scrollbackLines, 4096)
        XCTAssertEqual(Scrollback.load(from: defaults), 4096)
    }
}
