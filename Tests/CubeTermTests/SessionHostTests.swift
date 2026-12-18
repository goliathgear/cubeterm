import AppKit
import XCTest
@testable import CubeTerm

final class SessionHostTests: XCTestCase {
    func testSSHArgumentsAndReports() {
        XCTAssertEqual(SessionHost.destination(in: ["ssh", "-vti", "/key", "-Jjump", "-p", "2222", "user@db.example", "uptime"]), "db.example")
        XCTAssertEqual(SessionHost.destination(in: ["ssh", "ssh://user@[2001:db8::2]:2200"]), "2001:db8::2")
        XCTAssertEqual(SessionHost.destination(in: ["ssh", "-oHostName=db.internal", "alias"]), "db.internal")
        XCTAssertNil(SessionHost.destination(in: ["ssh", "-G", "alias"]))
        XCTAssertNil(SessionHost.reportedHost(code: 2, payload: Array("editing draft@example.md".utf8)))
        XCTAssertEqual(SessionHost.reportedHost(code: 0, payload: Array("me@node-17:~/work".utf8)), "node-17")
        XCTAssertNil(SessionHost.reportedHost(code: 7, payload: Array("file:///tmp".utf8)))
        XCTAssertNil(SessionHost.reportedHost(code: 1337, payload: Array("RemoteHost=u@bad\nname".utf8)))
        XCTAssertEqual(SessionHost.reportedHost(code: 1337, payload: Array("RemoteHost=me@build-2".utf8)), "build-2")
    }

    @MainActor
    func testSSHDestinationReportedHostAndReturnToLocal() async throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 700, height: 600)
        let window = CubeWindow(cubeSize: frame.size)
        let space = WorkspaceView(frame: frame, command: ShellCommand(path: "/bin/sh", login: false))
        window.contentView = space
        space.start()
        defer { space.stop() }
        let session = space.current
        let panel = try XCTUnwrap(space.panels[.front])
        let otherPanel = try XCTUnwrap(space.panels[.right])
        XCTAssertEqual(panel.displayedTitle, SessionHost.local)
        // Exercise the installed SSH binary and real foreground job control without an external server.
        session.send(txt: "/usr/bin/ssh -F /dev/null -o 'ProxyCommand=/bin/sleep 15' test@cube-test.invalid\r")
        try await waitFor { panel.displayedTitle == "cube-test.invalid" }
        session.feed(text: "\u{1b}]2;test@node17:~/project\u{7}")
        try await waitFor { panel.displayedTitle == "node17" }
        session.feed(text: "\u{1b}]7;file://node17.lab/tmp\u{7}")
        try await waitFor { panel.displayedTitle == "node17.lab" && window.title == "CubeTerm — node17.lab" }
        XCTAssertNil(otherPanel.session)
        XCTAssertTrue(otherPanel.displayedTitle.isEmpty)
        space.rotate(.right)
        space.prepareForTyping()
        XCTAssertEqual(otherPanel.displayedTitle, SessionHost.local)
        XCTAssertEqual(window.title, "CubeTerm — \(SessionHost.local)")
        session.feed(text: "\u{1b}]1337;RemoteHost=user@inner-node\u{7}")
        try await waitFor { panel.displayedTitle == "inner-node" }
        session.send(txt: "\u{3}")
        try await waitFor { panel.displayedTitle == SessionHost.local }
        XCTAssertEqual(window.title, "CubeTerm — \(SessionHost.local)")
    }

    @MainActor private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(4)
        while !condition() && Date() < deadline { try await Task.sleep(nanoseconds: 30_000_000) }
        XCTAssertTrue(condition(), "Expected session title did not arrive", file: file, line: line)
    }
}
