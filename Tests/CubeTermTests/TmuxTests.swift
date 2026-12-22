import AppKit
import XCTest
@testable import CubeTerm
@testable import SwiftTerm

@MainActor
final class TmuxTests: XCTestCase {
    private let size = CGSize(width: 780, height: 620)

    func testArgumentsAndValidation() throws {
        let local = try XCTUnwrap(TmuxProfile(face: .right, name: "", destination: "", mouse: false))
        XCTAssertEqual(local.arguments, ["new-session", "-A", "-s", "cube-right"])
        let remote = try XCTUnwrap(TmuxProfile(face: .front, name: "logs-2", destination: "ops@lab", mouse: true))
        XCTAssertEqual(remote.arguments, ["-t", "--", "ops@lab",
            "'tmux' 'new-session' '-A' '-s' 'logs-2' ';' 'set-option' '-t' 'logs-2' 'mouse' 'on'"])
        XCTAssertEqual(TmuxProfile.suggestedDestination(for: "ssh -p 123 host"), "")
        XCTAssertEqual(TmuxProfile.suggestedDestination(for: "ssh host command"), "")
        for name in ["-", "-D", "a:b", "a.b", "a b", "one\n", "a';echo bad", "$(id)", String(repeating: "a", count: 65)] {
            XCTAssertNil(TmuxProfile(face: .front, name: name, destination: "", mouse: false), name)
        }
        for target in ["-V", "-oProxyCommand=foo", "ssh foo", "foo\n", "a@-b", "a@@b", "@bad", "user:p@host", "a;ls"] {
            XCTAssertFalse(TmuxProfile.validDestination(target), target)
        }
        XCTAssertTrue(TmuxProfile.validDestination("me@2001:db8::1"))
    }

    func testSettingsPreserveCommandsAndValidateBeforeSaving() throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let startup = try XCTUnwrap(StartupCommands([.right: "ssh ops@lab"]))
        startup.save(to: defaults)
        let space = WorkspaceView(frame: CGRect(origin: .zero, size: size), defaults: defaults)
        let panel = SettingsPanel(updates: UpdateManager(defaults: defaults))
        defer { panel.close() }
        panel.show(for: space)
        let views = try XCTUnwrap(panel.contentView).subviews
        func control<T: NSControl>(_ identifier: String) throws -> T {
            try XCTUnwrap(views.first { $0.identifier?.rawValue == identifier } as? T)
        }
        let enable: NSButton = try control("tmux.Right")
        let mouse: NSButton = try control("mouse.Right")
        let name: NSTextField = try control("session.Right")
        let target: NSTextField = try control("target.Right")
        let command: NSTextField = try control("startup.Right")
        let save = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.title == "Save" })
        XCTAssertEqual(enable.state, .off)
        XCTAssertTrue(target.isHidden)
        enable.performClick(nil)
        XCTAssertTrue(command.isHidden)
        XCTAssertEqual(target.stringValue, "ops@lab")
        mouse.performClick(nil)
        name.stringValue = "bad name"
        panel.controlTextDidChange(Notification(name: NSText.didChangeNotification, object: name))
        XCTAssertFalse(save.isEnabled)
        name.stringValue = "builds"
        target.stringValue = "-v"
        panel.controlTextDidChange(Notification(name: NSText.didChangeNotification, object: target))
        XCTAssertFalse(save.isEnabled)
        target.stringValue = "ci"
        panel.controlTextDidChange(Notification(name: NSText.didChangeNotification, object: target))
        save.performClick(nil)
        let restored = StartupCommands(defaults: defaults)
        XCTAssertEqual(restored.tmux[.right], TmuxProfile(face: .right, name: "builds", destination: "ci", mouse: true))
        XCTAssertEqual(restored[.right], "ssh ops@lab")
        XCTAssertNil(space.panels[.right]?.session)
        panel.show(for: space)
        enable.performClick(nil)
        XCTAssertEqual(command.stringValue, "ssh ops@lab")
        panel.close()
        XCTAssertEqual(StartupCommands(defaults: defaults), restored)
        panel.show(for: space)
        enable.performClick(nil)
        save.performClick(nil)
        XCTAssertEqual(StartupCommands(defaults: defaults), startup)
    }

    private func waitFor(_ label: String, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(4)
        while !condition(), Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        _ = try XCTUnwrap(condition() ? true : nil, "Timed out waiting for \(label)")
    }

    private func text(_ session: ShellSession) -> String {
        session.visibleRowsText(0..<Int(session.getWindowSize().ws_row)).joined(separator: "\n")
    }

    private func start(_ commands: StartupCommands, _ command: ShellCommand) throws -> (CubeWindow, WorkspaceView) {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        commands.save(to: defaults)
        let window = CubeWindow(cubeSize: size)
        let space = WorkspaceView(frame: CGRect(origin: .zero, size: size), command: command, defaults: defaults)
        window.contentView = space
        window.makeKeyAndOrderFront(nil)
        space.start()
        return (window, space)
    }

    func testMissingLocalTmuxOffersOneTimeShellWithoutRunningSavedCommand() async throws {
        let profile = try XCTUnwrap(TmuxProfile(face: .front, name: "", destination: "", mouse: false))
        let commands = try XCTUnwrap(StartupCommands([.front: "echo UNWANTED"], tmux: [.front: profile]))
        let (window, space) = try start(commands, ShellCommand(path: "/bin/sh", login: false, tmuxPath: { nil }))
        defer { space.stop(); window.orderOut(nil) }
        let shell = space.current
        XCTAssertTrue(shell.offersReconnect)
        XCTAssertTrue(text(shell).contains("couldn't find tmux"))
        let panel = try XCTUnwrap(space.panels[.front])
        let local = try XCTUnwrap(panel.card.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Shell" })
        local.performClick(nil)
        shell.send(txt: "echo LOCAL-$((1+1))\r")
        try await waitFor("local shell after missing tmux") { self.text(shell).contains("LOCAL-2") }
        XCTAssertFalse(text(shell).contains("UNWANTED"))
        XCTAssertNil(shell.activeTmux)
        XCTAssertFalse(shell.offersReconnect)
    }

    func testSSHFailureStopsAndRecoveryUsesLatestSettings() async throws {
        let remote = try XCTUnwrap(TmuxProfile(face: .front, name: "ops", destination: "test@lab.invalid", mouse: false))
        let commands = try XCTUnwrap(StartupCommands([:], tmux: [.front: remote]))
        let (window, space) = try start(commands, ShellCommand(path: "/bin/sh", login: false, sshPath: "/usr/bin/false"))
        defer { space.stop(); window.orderOut(nil) }
        let shell = space.current
        try await waitFor("client stopped") { shell.offersReconnect }
        XCTAssertEqual(shell.status, "Disconnected")
        XCTAssertEqual(shell.sessionTitle, "lab.invalid · tmux ops")
        let panel = try XCTUnwrap(space.panels[.front])
        let button = try XCTUnwrap(panel.card.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Reconnect" })
        XCTAssertFalse(button.isHidden)
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        XCTAssertTrue(space.hitTest(point) === button)
        let normal = try XCTUnwrap(StartupCommands([.front: "echo NORMAL-$((4+1))"]))
        space.setStartupCommands(normal)
        XCTAssertTrue(shell.offersReconnect)
        XCTAssertEqual(button.title, "Start Shell")
        button.performClick(nil)
        try await waitFor("normal startup restored") { self.text(shell).contains("NORMAL-5") }
        XCTAssertTrue(button.isHidden)
        XCTAssertEqual(shell.sessionTitle, SessionHost.local)
    }

    private func isolatedTmux() throws -> (StartupCommands, ShellCommand) {
        guard let tmux = TmuxProfile.findExecutable() else { throw XCTSkip("tmux is not installed") }
        // Keep the socket, server, commands and configuration independent of the user's tmux.
        let root = URL(fileURLWithPath: "/tmp/ct-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let socket = root.appendingPathComponent("sock").path
        let config = root.appendingPathComponent("config")
        try "set -g default-shell /bin/sh\nset -g default-command 'exec /bin/sh'\n".write(to: config, atomically: true, encoding: .utf8)
        let client = root.appendingPathComponent("tmux")
        let executable = tmux.replacingOccurrences(of: "'", with: "'\\''")
        try "#!/bin/sh\nexec '\(executable)' -S \(socket) -f \(config.path) \"$@\"\n"
            .write(to: client, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: client.path)
        addTeardownBlock {
            let cleanup = Process()
            cleanup.executableURL = client
            cleanup.arguments = ["kill-server"]
            try? cleanup.run()
            if cleanup.isRunning { cleanup.waitUntilExit() }
        }
        let front = try XCTUnwrap(TmuxProfile(face: .front, name: "work", destination: "", mouse: true))
        // Simulate OpenSSH passing the single remote command to a shell without
        // making a network connection. Use the same isolated server for both faces.
        let ssh = root.appendingPathComponent("ssh")
        try """
        #!/bin/sh
        case "$1" in
            -o)
                [ "$2" = ControlMaster=yes ] && [ "$4" = ControlPersist=no ] && [ "$5" = -S ] || exit 1
                printf %s "$6" > '\(root.path)/socket'
                shift 6 ;;
            -T)
                [ "$3" = /dev/null ] && [ "$4" = -S ] && [ "$5" = "$(cat '\(root.path)/socket')" ] || exit 1
                [ "$7" = BatchMode=yes ] && [ "$9" = ProxyCommand=/usr/bin/false ] || exit 1
                shift 9
                set -- -t "$@" ;;
            *) exit 1 ;;
        esac
        [ "$1" = -t ] && [ "$2" = -- ] && [ "$3" = ops@lab.invalid ] || exit 1
        # tmux 3.4 escapes control characters in display-message. Require a
        # printable wire format even when running the tests on a newer Mac.
        case "$4" in *[[:cntrl:]]*) exit 1 ;; esac
        PATH=\(root.path):$PATH exec /bin/sh -c "$4"
        """.write(to: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ssh.path)
        let right = try XCTUnwrap(TmuxProfile(face: .right, name: "other", destination: "ops@lab.invalid", mouse: false))
        let commands = try XCTUnwrap(StartupCommands([.front: "echo UNWANTED"], tmux: [.front: front, .right: right]))
        let command = ShellCommand(path: "/bin/sh", login: false, tmuxPath: { client.path }, sshPath: ssh.path)
        return (commands, command)
    }

    func testHistoryThroughPromptOverSSHAndRefresh() async throws {
        let (commands, command) = try isolatedTmux()
        let (window, space) = try start(commands, command)
        defer { window.historyPanel?.close(); space.stop(); window.orderOut(nil) }
        try await waitFor("local tmux") { self.text(space.current).contains("[work]") }
        space.rotate(.right)
        space.prepareForTyping()
        let shell = space.current
        try await waitFor("remote tmux") { self.text(shell).contains("[other]") }
        let pid = shell.process.shellPid
        shell.send(txt: "echo FRESH-$((6*7))\r")
        try await waitFor("first screen") { self.text(shell).contains("FRESH-42") }
        let fresh = try await XCTUnwrap(shell.tmuxConnection).capture()
        XCTAssertFalse(fresh.isPlain)
        XCTAssertEqual(fresh.historyRows, 0)
        XCTAssertTrue(fresh.text.contains("FRESH-42"))
        shell.send(txt: "PS1='READY> '; seq 1 240; printf '%0200d\\n' 123\r")
        try await waitFor("output past a screen") { self.text(shell).contains("00000123") }
        XCTAssertFalse(text(shell).contains("\n42\n"))
        let face = try XCTUnwrap(space.panels[.right])
        XCTAssertFalse(face.card.subviews.contains { ($0 as? NSButton)?.title == "History" })
        let menu = NSMenu()
        window.installHistoryShortcut(in: menu)
        XCTAssertTrue(menu.items.allSatisfy(\.isHidden))
        let shortcut = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "H", charactersIgnoringModifiers: "H", isARepeat: false, keyCode: 4
        ))
        XCTAssertTrue(menu.performKeyEquivalent(with: shortcut))
        let panel = try XCTUnwrap(window.historyPanel)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        panel.text.pasteboard = board
        try await waitFor("history") { panel.text.string.contains("\n42\n") }
        let snapshot = panel.text.string as NSString
        let start = snapshot.range(of: "\n42\n").location + 1
        let expected = (42...240).map(String.init).joined(separator: "\n") +
            "\n" + String(repeating: "0", count: 197) + "123\nREADY> "
        XCTAssertEqual(snapshot.substring(from: start), expected)
        panel.text.setSelectedRange(NSRange(location: start, length: 0))
        panel.copyToPrompt()
        XCTAssertEqual(board.string(forType: .string), expected)
        shell.send(txt: "echo NEXT-$((6*7))\r")
        try await waitFor("live pane output") { self.text(shell).contains("NEXT-42") }
        XCTAssertEqual(panel.text.string, snapshot as String)
        panel.reload()
        try await waitFor("refresh") { panel.text.string.contains("NEXT-42") }
        XCTAssertEqual(shell.process.shellPid, pid)
        XCTAssertEqual(board.string(forType: .string), expected)
        panel.close()
        XCTAssertTrue(panel.text.string.isEmpty)
    }

    func testHistoryReassemblesSavedPageAndShowsContentBelowCursor() async throws {
        let (commands, command) = try isolatedTmux()
        let (window, space) = try start(commands, command)
        defer { window.historyPanel?.close(); space.stop(); window.orderOut(nil) }
        try await waitFor("tmux ready") { self.text(space.current).contains("[work]") }
        let shell = space.current
        // A full-screen UI saves the last page of scrollback, draws a footer
        // and moves the input cursor back up to the prompt.
        shell.send(txt: "seq 1 240; printf 'LAUNCH\\033[?1049h\\033[2J\\033[Hconversation\\nask> \\nremaining output\\033[2;6H'; read answer; printf '\\033[?1049l'\r")
        try await waitFor("alternate screen") { shell.visibleRowsText(2..<3).first == "remaining output" }
        window.showTmuxHistory(nil)
        let panel = try XCTUnwrap(window.historyPanel)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        panel.text.pasteboard = board
        try await waitFor("screen and scrollback") { panel.text.string.contains("remaining output") }
        let rows = (1...240).map(String.init).joined(separator: "\n")
        let throughPrompt = rows + "\nLAUNCH\nconversation\nask> "
        XCTAssertTrue(panel.text.string.hasSuffix(throughPrompt + "\nremaining output"))
        XCTAssertTrue(panel.subtitle.contains("Fullscreen"))
        let start = (panel.text.string as NSString).range(of: "\n1\n")
        XCTAssertNotEqual(start.location, NSNotFound)
        guard start.location != NSNotFound else { return }
        panel.text.setSelectedRange(NSRange(location: start.location + 1, length: 0))
        panel.copyToPrompt()
        XCTAssertEqual(board.string(forType: .string), throughPrompt)
        shell.send(txt: "\r")
        try await waitFor("normal screen") { self.text(shell).contains("LAUNCH") }
        panel.reload()
        try await waitFor("restored history") { !panel.subtitle.contains("Fullscreen") }
        XCTAssertTrue(panel.text.string.contains(rows + "\nLAUNCH"))
        XCTAssertFalse(panel.text.string.contains("\nremaining output"))
    }

    func testLargeHistoryKeepsCompleteRecentRowsThroughPrompt() throws {
        let output = "long earlier line\nlast row\nready> \nCubeTerm-test0:2:2000\nready> \nCubeTerm-test\nready> \nCubeTerm-test\n\n"
        let snapshot = try snapshot(output, limit: 21)
        XCTAssertTrue(snapshot.truncated)
        XCTAssertEqual(snapshot.text, "last row\nready> ")
        XCTAssertEqual(snapshot.historyRows, 2)
        XCTAssertEqual(snapshot.historyLimit, 2000)
    }

    private func snapshot(_ output: String, limit: Int = 1024) throws -> TmuxConnection.Snapshot {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(output.utf8))
        try pipe.fileHandleForWriting.close()
        return try TmuxConnection.Snapshot(reading: pipe.fileHandleForReading, separator: "CubeTerm-test", limit: limit)
    }

    func testHistoryPreservesRowsBelowCursorWithoutDuplicatingTheFirstScreen() throws {
        let live = "reply\nask> \n\n🍏 status\n\n"
        let result = try snapshot("\(live)CubeTerm-test1:0:2000\n\(live)CubeTerm-test\nreply\nask> \nCubeTerm-test\nshell\n\n\n")
        XCTAssertEqual(result.text, "shell\nreply\nask> \n\n🍏 status")
        XCTAssertEqual(result.utf16AfterPrompt, "\n\n🍏 status".utf16.count)
        XCTAssertTrue(result.alternateScreen)
        XCTAssertFalse(result.truncated)
        XCTAssertThrowsError(try snapshot("partial captureCubeTerm-test1:0:2000\n"))
        XCTAssertThrowsError(try snapshot("one pane\nCubeTerm-test0:0:2000\nother pane\nCubeTerm-test\nother pane\nCubeTerm-test\n\n"))
    }

    func testIncompatibleHistoryRetriesOnlyPlainCaptureOnTheSameSSHFace() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let ssh = root.appendingPathComponent("ssh")
        let profile = try XCTUnwrap(TmuxProfile(face: .right, name: "other", destination: "ops@lab.invalid", mouse: false))
        let connection = TmuxConnection(profile: profile, executable: ssh.path)
        let socket = try XCTUnwrap(connection.socket)
        try """
        #!/bin/sh
        [ "$4" = -S ] && [ "$5" = "\(socket)" ] && [ "$9" = ProxyCommand=/usr/bin/false ] || exit 255
        shift 9
        [ "$1" = -- ] && [ "$2" = ops@lab.invalid ] || exit 255
        case "$3" in
          *display-message*) printf '%s\\n' 'partial' '\\0360:0:100000' 'partial' ;;
          "'tmux' 'capture-pane' '-p' '-J' '-t' '=other:' '-S' '-' '-E' '-'") printf 'earlier\\nready> \\n\\n\\n' ;;
          *) exit 1 ;;
        esac
        """.write(to: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ssh.path)
        let result = try await connection.capture()
        XCTAssertTrue(result.isPlain)
        XCTAssertNil(result.historyRows)
        XCTAssertEqual(result.text, "earlier\nready> ")
        let panel = TmuxHistoryPanel()
        let board = NSPasteboard.withUniqueName()
        defer { panel.close(); board.releaseGlobally() }
        panel.text.pasteboard = board
        panel.show(connection, title: "Test")
        try await waitFor("basic preview") { panel.text.string == result.text }
        XCTAssertTrue(panel.subtitle.contains("Basic capture"))
        panel.text.setSelectedRange(NSRange(location: 2, length: 0))
        panel.copyToPrompt()
        XCTAssertEqual(board.string(forType: .string), "rlier\nready> ")
    }

    func testHistoryUsesPrivateSocketPerConnection() throws {
        let profile = try XCTUnwrap(TmuxProfile(face: .front, name: "work", destination: "test.invalid", mouse: true))
        var first: TmuxConnection? = TmuxConnection(profile: profile, executable: "/usr/bin/ssh")
        let second = TmuxConnection(profile: profile, executable: "/usr/bin/ssh")
        let socket = try XCTUnwrap(first?.socket)
        XCTAssertNotEqual(socket, second.socket)
        let directory = (socket as NSString).deletingLastPathComponent
        let attributes = try FileManager.default.attributesOfItem(atPath: directory)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
        first = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory))
    }

    func testHistorySelectionAndMissingSession() async throws {
        let (commands, command) = try isolatedTmux()
        let (window, space) = try start(commands, command)
        defer { window.historyPanel?.close(); space.stop(); window.orderOut(nil) }
        try await waitFor("local tmux") { self.text(space.current).contains("[work]") }
        let profile = try XCTUnwrap(TmuxProfile(face: .front, name: "wor", destination: "", mouse: false))
        let missing = TmuxConnection(profile: profile, executable: try XCTUnwrap(command.tmuxPath()))
        do {
            _ = try await missing.capture()
            XCTFail("A session prefix must not match another session")
        } catch TmuxConnection.CaptureError.unavailable {}
        window.showTmuxHistory(nil)
        let panel = try XCTUnwrap(window.historyPanel)
        let text = panel.text
        try await waitFor("local history") { !text.string.isEmpty }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        text.pasteboard = board
        text.string = "🍏 café\nhello world\n\nlast > "
        let line = (text.string as NSString).range(of: "hello")
        func mouse(_ type: NSEvent.EventType, at index: Int) throws -> NSEvent {
            let rect = text.firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
            let point = panel.convertPoint(fromScreen: CGPoint(x: rect.minX + 1, y: rect.midY))
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        NSApp.postEvent(try mouse(.leftMouseUp, at: NSMaxRange(line)), atStart: true)
        NSApp.postEvent(try mouse(.leftMouseDragged, at: NSMaxRange(line)), atStart: true)
        text.mouseDown(with: try mouse(.leftMouseDown, at: line.location))
        XCTAssertEqual(board.string(forType: .string), "hello")
        NSApp.postEvent(try mouse(.leftMouseUp, at: line.location + 1), atStart: true)
        text.mouseDown(with: try mouse(.leftMouseDown, at: line.location + 1))
        XCTAssertEqual(board.string(forType: .string), "hello")
        panel.copyToPrompt()
        XCTAssertEqual(board.string(forType: .string), "ello world\n\nlast > ")
    }

    func testNativeTmuxPanesMouseRotationAndReconnect() async throws {
        let (commands, command) = try isolatedTmux()
        let (window, space) = try start(commands, command)
        defer { space.stop(); window.orderOut(nil) }
        let shell = space.current
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        shell.selectionPasteboard = board
        try await waitFor("tmux ready") { self.text(shell).contains("[work]") }
        XCTAssertTrue(window.title.hasSuffix(" · tmux work"))
        XCTAssertTrue(shell.sendsMouseDrags)
        XCTAssertNil(space.panels[.right]?.session)
        shell.send(txt: "echo KEEP-$((40+2))\r")
        try await waitFor("first pane output") { self.text(shell).contains("KEEP-42") }
        shell.send(txt: "\u{2}%")
        func divider() -> Int? {
            let first = shell.visibleRowsText(0..<1).first ?? ""
            return first.firstIndex(of: "│").map { first.distance(from: first.startIndex, to: $0) }
        }
        try await waitFor("split panes") { divider() != nil }
        let activePane = try await XCTUnwrap(shell.tmuxConnection).capture()
        XCTAssertFalse(activePane.text.contains("KEEP-42"), "History must exclude the neighboring pane")
        let initialColumn = try XCTUnwrap(divider())
        let cell = try XCTUnwrap(shell.cellDimension)
        func event(_ type: NSEvent.EventType, _ col: Int, _ row: Int = 3, flags: NSEvent.ModifierFlags = []) throws {
            let point = CGPoint(x: (CGFloat(col) + 0.5) * cell.width, y: shell.bounds.height - (CGFloat(row) + 0.5) * cell.height)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: shell.convert(point, to: nil),
                modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
        try event(.leftMouseDown, initialColumn)
        for col in (initialColumn + 1)...(initialColumn + 4) {
            try event(.leftMouseDragged, col)
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        try event(.leftMouseUp, initialColumn + 4)
        try await waitFor("divider moved") { (divider() ?? 0) > initialColumn }
        let row = try XCTUnwrap(shell.visibleRowsText(0..<Int(shell.getWindowSize().ws_row))
            .firstIndex(where: { $0.contains("KEEP-42") }))
        try event(.leftMouseDown, 0, row, flags: .option)
        try event(.leftMouseDragged, 7, row, flags: .option)
        try event(.leftMouseUp, 7, row, flags: .option)
        XCTAssertTrue(board.string(forType: .string)?.contains("KEEP-42") == true)
        space.rotate(.right)
        space.prepareForTyping()
        try await waitFor("independent session") { self.text(space.current).contains("[other]") }
        XCTAssertEqual(space.current.sessionTitle, "lab.invalid · tmux other")
        XCTAssertFalse(space.current.sendsMouseDrags)
        space.rotate(.left)
        space.prepareForTyping()
        XCTAssertTrue(space.current === shell)
        shell.send(txt: "\u{2}d")
        try await waitFor("detach") { shell.offersReconnect }
        let panel = try XCTUnwrap(space.panels[.front])
        let button = try XCTUnwrap(panel.card.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Reconnect" })
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        func click(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
        }
        NSApp.postEvent(try click(.leftMouseUp), atStart: true)
        window.sendEvent(try click(.leftMouseDown))
        if let up = window.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .eventTracking, dequeue: true) {
            window.sendEvent(up)
        }
        try await waitFor("reattach with panes and output") { divider() != nil && self.text(shell).contains("KEEP-42") }
        XCTAssertFalse(shell.offersReconnect)
        XCTAssertFalse(text(shell).contains("UNWANTED"))
        space.stop()
        try await waitFor("clients exited") { !shell.process.running && shell.status != nil }
        let (newWindow, restored) = try start(commands, command)
        defer { restored.stop(); newWindow.orderOut(nil) }
        try await waitFor("persistent panes on relaunch") { self.text(restored.current).contains("KEEP-42") }
        XCTAssertTrue(self.text(restored.current).contains("│"))
        XCTAssertNil(restored.panels[.right]?.session)
    }
}
