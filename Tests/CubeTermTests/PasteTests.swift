import AppKit
import XCTest
@testable import CubeTerm
@testable import SwiftTerm

@MainActor
final class PasteTests: XCTestCase {
    func testPasteAtPromptAndWhileSwitchingFaces() async throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let size = CGSize(width: 720, height: 680)
        let window = CubeWindow(cubeSize: size)
        let space = WorkspaceView(frame: CGRect(origin: .zero, size: size),
                                  command: ShellCommand(path: "/bin/sh", login: false), defaults: defaults)
        window.contentView = space
        window.makeKeyAndOrderFront(nil)
        space.start()
        defer { space.stop(); window.orderOut(nil) }
        let front = space.current
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        front.selectionPasteboard = board
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        func buffer(_ terminal: ShellSession) -> String {
            String(decoding: terminal.getBufferAsData(), as: UTF8.self)
        }
        func waitFor(_ text: String, in terminal: ShellSession) async throws {
            let deadline = Date().addingTimeInterval(4)
            while !buffer(terminal).contains(text), Date() < deadline {
                try await Task.sleep(nanoseconds: 15_000_000)
            }
            XCTAssertTrue(buffer(terminal).contains(text), "Missing shell output \(text)")
        }
        front.send(txt: "echo 'prompt-'ready\r")
        try await waitFor("prompt-ready", in: front)
        front.selectAll(nil)
        let command = "printf 'pasted-%s\\n' café"
        board.clearContents()
        board.setString(command, forType: .string)
        window.sendEvent(key)
        try await waitFor(command, in: front)
        XCTAssertFalse(buffer(front).contains("pasted-café"))
        XCTAssertEqual(buffer(front).components(separatedBy: command).count, 2)
        XCTAssertEqual(board.string(forType: .string), command)
        front.send(txt: "\r")
        try await waitFor("pasted-café", in: front)

        space.rotate(.right)
        space.prepareForTyping()
        let right = space.current
        right.selectionPasteboard = board
        board.clearContents()
        board.setString("echo 'only-'front", forType: .string)
        space.rotate(.left)
        XCTAssertTrue(window.performKeyEquivalent(with: key))
        XCTAssertTrue(window.firstResponder === front)
        try await waitFor("echo 'only-'front", in: front)
        front.send(txt: "\r")
        try await waitFor("only-front", in: front)
        XCTAssertFalse(buffer(right).contains("only-"))

        let pasteItem = try XCTUnwrap(front.menu?.item(withTitle: "Paste"))
        XCTAssertEqual(pasteItem.action, #selector(NSText.paste(_:)))
        board.clearContents()
        board.setString("echo 'menu-'paste", forType: .string)
        space.toggleSessionSwitcher()
        front.paste(pasteItem)
        XCTAssertNotNil(space.sessionSwitcher)
        space.dismissSessionSwitcher()
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(pasteItem.action), to: pasteItem.target, from: pasteItem))
        try await waitFor("echo 'menu-'paste", in: front)
        front.send(txt: "\r")
        try await waitFor("menu-paste", in: front)
        XCTAssertEqual(buffer(front).components(separatedBy: "echo 'menu-'paste").count, 2)

        // Inspect what a program in raw mode receives, including bracketed paste
        // delimiters and an embedded newline. Never put test data on the system board.
        front.send(txt: "stty raw -echo; echo 'raw-'ready; dd bs=1 count=15 2>/dev/null | od -An -tx1 | tr -d ' '; stty sane\r")
        try await waitFor("raw-ready", in: front)
        front.feed(text: "\u{1b}[?2004h")
        board.clearContents()
        board.setString("a\nb", forType: .string)
        window.sendEvent(key)
        try await waitFor("1b5b3230307e610a621b5b3230317e", in: front)
    }
}
