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

    func testNativeTmuxPanesMouseRotationAndReconnect() async throws {
        guard let tmux = TmuxProfile.findExecutable() else { throw XCTSkip("tmux is not installed") }
        // Keep the socket, server, commands and configuration independent of the user's tmux.
        let root = URL(fileURLWithPath: "/tmp/ct-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let socket = root.appendingPathComponent("sock").path
        let config = root.appendingPathComponent("config")
        try "set -g default-shell /bin/sh\nset -g default-command 'exec /bin/sh'\n".write(to: config, atomically: true, encoding: .utf8)
        let client = root.appendingPathComponent("tmux")
        let executable = tmux.replacingOccurrences(of: "'", with: "'\\''")
        try "#!/bin/sh\nexec '\(executable)' -S \(socket) -f \(config.path) \"$@\"\n"
            .write(to: client, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: client.path)
        defer {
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
        [ "$1" = -t ] && [ "$2" = -- ] && [ "$3" = ops@lab.invalid ] || exit 1
        PATH=\(root.path):$PATH exec /bin/sh -c "$4"
        """.write(to: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ssh.path)
        let right = try XCTUnwrap(TmuxProfile(face: .right, name: "other", destination: "ops@lab.invalid", mouse: false))
        let commands = try XCTUnwrap(StartupCommands([.front: "echo UNWANTED"], tmux: [.front: front, .right: right]))
        let command = ShellCommand(path: "/bin/sh", login: false, tmuxPath: { client.path }, sshPath: ssh.path)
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
