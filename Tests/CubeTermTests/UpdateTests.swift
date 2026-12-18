import AppKit
import XCTest
@testable import CubeTerm

@MainActor
final class UpdateTests: XCTestCase {
    func testFeedValidation() {
        XCTAssertEqual(UpdateManager.validatedURL("  https://releases.example.org:8443/cube/feed.xml\n")?.absoluteString,
                       "https://releases.example.org:8443/cube/feed.xml")
        for input in ["", " ", "appcast.xml", "file:///tmp/feed.xml", "http://updates.example.org",
                      "https://", "https:///feed", "https://user:secret@host/path", "https://host/#fragment",
                      "https://host:66666", "https://bad host", "https://host\nheader"] {
            XCTAssertNil(UpdateManager.validatedURL(input), input)
        }
    }

    func testPublicFeedDefaultWithPersistentOverrideAndOptOut() throws {
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = UpdateManager(defaults: defaults)
        XCTAssertEqual(manager.feed?.absoluteString, "https://goliathgear.github.io/cubeterm/appcast.xml")
        XCTAssertTrue(manager.checksAutomatically)
        XCTAssertFalse(manager.installsAutomatically)
        XCTAssertTrue(manager.responds(to: NSSelectorFromString("feedURLStringForUpdater:")))
        let url = try XCTUnwrap(UpdateManager.validatedURL("https://updates.invalid/feed.xml"))
        manager.configure(url: url, check: false, install: false)
        XCTAssertEqual(UpdateManager(defaults: defaults).feed, url)
        manager.configure(url: nil, check: true, install: true)
        XCTAssertNil(UpdateManager(defaults: defaults).feed)
    }

    func testSettingsGateAndSaveFeed() throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = WorkspaceView(frame: CGRect(x: 0, y: 0, width: 640, height: 600), defaults: defaults)
        let manager = UpdateManager(defaults: defaults)
        let panel = SettingsPanel(updates: manager)
        defer { panel.close() }
        panel.show(for: workspace)
        let views = try XCTUnwrap(panel.contentView).subviews
        let url = try XCTUnwrap(views.first { $0.identifier?.rawValue == "updateFeedURL" } as? NSTextField)
        let buttons = views.compactMap { $0 as? NSButton }
        let save = try XCTUnwrap(buttons.first { $0.title == "Save" })
        let daily = try XCTUnwrap(buttons.first { $0.title == "Check daily" })
        let install = try XCTUnwrap(buttons.first { $0.title.hasPrefix("Install automatically") })
        func edit(_ value: String) {
            url.stringValue = value
            panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: url))
        }
        XCTAssertEqual(url.stringValue, UpdateManager.publicFeed)
        XCTAssertTrue(daily.isEnabled)
        edit("")
        XCTAssertFalse(daily.isEnabled)
        XCTAssertFalse(install.isEnabled)
        edit("http://example.invalid")
        XCTAssertFalse(save.isEnabled)
        edit("https://example.invalid/appcast.xml")
        XCTAssertTrue(save.isEnabled)
        XCTAssertTrue(daily.isEnabled)
        XCTAssertTrue(install.isEnabled)
        daily.performClick(nil)
        XCTAssertFalse(install.isEnabled)
        save.performClick(nil)
        XCTAssertEqual(manager.feed?.absoluteString, url.stringValue)
        panel.show(for: workspace)
        edit(" ")
        save.performClick(nil)
        XCTAssertNil(manager.feed)
    }
}
