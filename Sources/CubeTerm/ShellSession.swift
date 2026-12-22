import AppKit
import Darwin
import SwiftTerm

struct ShellCommand {
    let path: String
    var login = true
    var tmuxPath: () -> String? = TmuxProfile.findExecutable
    var sshPath = "/usr/bin/ssh"

    static var userShell: Self {
        let accountShell = getpwuid(getuid())?.pointee.pw_shell.map { String(cString: $0) }
        let candidates = [ProcessInfo.processInfo.environment["SHELL"], accountShell, "/bin/zsh"]
        let shell = candidates.compactMap { $0 }.first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
        return Self(path: shell ?? "/bin/sh")
    }
}

@MainActor
final class ShellSession: LocalProcessTerminalView {
    static let background = NSColor(srgbRed: 0.010, green: 0.023, blue: 0.022, alpha: 1)
    private var host = SessionHost()
    private var observation: TerminalOscObservation?
    var hostname: String {
        if host.name == SessionHost.local, let destination = activeTmux?.destination,
           let target = destination.split(separator: "@").last {
            return String(target)
        }
        return host.name
    }
    var sessionTitle: String {
        guard let activeTmux else { return hostname }
        return "\(hostname) · tmux \(activeTmux.name)"
    }
    var offersReconnect: Bool {
        status != nil && !process.running && (activeTmux != nil || startupTmux != nil)
    }
    var sendsMouseDrags: Bool { activeTmux?.mouse == true && process.running }
    let face: Face
    var stateChanged: (() -> Void)?
    private(set) var status: String?
    var startupCommand: String?
    var startupTmux: TmuxProfile?
    private(set) var activeTmux: TmuxProfile?
    private(set) var tmuxConnection: TmuxConnection?
    private var launchCommand: ShellCommand?
    private var startedAt: TimeInterval = 0
    private var rapidExits = 0

    init(face: Face, frame: NSRect) {
        self.face = face
        super.init(frame: frame)
        copyOnSelect = .clipboard
        let actions = NSMenu()
        actions.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "").target = self
        actions.addItem(withTitle: "Paste", action: #selector(paste(_:)), keyEquivalent: "").target = self
        menu = actions
        font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        // Keep ANSI backgrounds opaque and let only default cells reveal the face.
        nativeBackgroundColor = Self.background.withAlphaComponent(0)
        nativeForegroundColor = NSColor(srgbRed: 0.90, green: 0.95, blue: 0.93, alpha: 1)
        applySkin(.obsidian)
        setAccessibilityLabel("\(hostname) terminal")
    }

    func applySkin(_ skin: CubeSkin) {
        switch skin {
        case .obsidian:
            caretColor = NSColor(srgbRed: 0.35, green: 1, blue: 0.68, alpha: 1)
            selectedTextBackgroundColor = NSColor(srgbRed: 0.08, green: 0.36, blue: 0.31, alpha: 1)
        case .puzzle:
            caretColor = NSColor(srgbRed: 0.42, green: 0.87, blue: 1, alpha: 1)
            selectedTextBackgroundColor = NSColor(srgbRed: 0.08, green: 0.28, blue: 0.55, alpha: 1)
        case .dice:
            caretColor = .white
            selectedTextBackgroundColor = NSColor(srgbRed: 0.25, green: 0.32, blue: 0.42, alpha: 1)
        case .photo:
            caretColor = NSColor(srgbRed: 1, green: 0.55, blue: 0.86, alpha: 1)
            selectedTextBackgroundColor = NSColor(srgbRed: 0.47, green: 0.12, blue: 0.38, alpha: 1)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func paste(_ sender: Any) {
        if let cube = window as? CubeWindow { cube.paste(sender) }
        else { pasteFromClipboard(sender) }
    }

    func pasteFromClipboard(_ sender: Any) {
        guard process.running else { return }
        noteUserInput()
        selectNone()
        // Keep SwiftTerm's clipboard handling, including bracketed paste for shells and editors.
        super.paste(sender)
    }

    /// Fraction of the visible screen through the last row containing text.
    var textCoverage: CGFloat {
        let rows = Int(getWindowSize().ws_row)
        guard rows > 0, let last = visibleRowsText(0..<rows).lastIndex(where: { !$0.isEmpty }) else { return 0 }
        return CGFloat(last + 1) / CGFloat(rows)
    }

    func launch(_ command: ShellCommand, plainShell: Bool = false) {
        guard !process.running else { return }
        rapidExits = 0
        startShell(command, plainShell: plainShell)
        stateChanged?()
    }

    // A shell that received a keystroke is not stuck in an unattended startup loop.
    func noteUserInput() { rapidExits = 0 }

    func stopShell() {
        // Interactive shells can ignore SIGTERM. Hang up only our own PTY's shell,
        // and disarm automatic restarts before the exit callback arrives.
        guard launchCommand != nil else { return }
        launchCommand = nil
        tmuxConnection = nil
        let pid = process.shellPid
        if pid > 0 { Darwin.kill(pid, SIGHUP) }
        if process.running { terminate() }
    }

    private func startShell(_ command: ShellCommand, plainShell: Bool = false) {
        launchCommand = command
        startedAt = ProcessInfo.processInfo.systemUptime
        if status != nil {
            selectNone()
            resetToInitialState()
            // SwiftTerm preserves a hidden cursor across a full reset.
            feed(text: "\u{1b}[?25h")
        }
        host = SessionHost()
        activeTmux = plainShell ? nil : startupTmux
        setAccessibilityLabel("\(sessionTitle) terminal")
        let acceptReport: @MainActor @Sendable (String, Bool) -> Void = { [weak self] name, fromTitle in
            self?.refreshHost(report: name, fromTitle: fromTitle)
        }
        observation = observeOscEvents(codes: [0, 2, 7, 1337]) { event in
            guard let name = SessionHost.reportedHost(code: event.code, payload: event.payload) else { return }
            let fromTitle = event.code == 0 || event.code == 2
            DispatchQueue.main.async { acceptReport(name, fromTitle) }
        }
        var env = ProcessInfo.processInfo.environment
        env["SHELL"] = command.path
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "CubeTerm"
        env["CUBETERM_FACE"] = face.rawValue
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        status = nil
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if let profile = activeTmux {
            // Run the client as the PTY owner. Its exit is authoritative even
            // if the SSH handshake fails before the first foreground poll.
            guard let executable = profile.destination.isEmpty ? command.tmuxPath() : command.sshPath else {
                status = "tmux unavailable"
                feed(text: "CubeTerm couldn't find tmux on this Mac.\r\nInstall tmux, or choose Shell for a local prompt.\r\n")
                return
            }
            env.removeValue(forKey: "TMUX")
            env.removeValue(forKey: "TMUX_PANE")
            let connection = TmuxConnection(profile: profile, executable: executable)
            tmuxConnection = connection
            startProcess(executable: executable, args: connection.arguments,
                         environment: env.map { "\($0.key)=\($0.value)" }, currentDirectory: home)
            return
        }
        let name = URL(fileURLWithPath: command.path).lastPathComponent
        startProcess(executable: command.path, environment: env.map { "\($0.key)=\($0.value)" },
                     execName: command.login ? "-\(name)" : name,
                     currentDirectory: home)
        // Queue one input line on the newly opened PTY before accepting user input.
        // The interactive shell handles quoting, aliases, SSH prompts and job control.
        if !plainShell, process.running, let startupCommand {
            send(txt: startupCommand + "\r")
        }
    }

    func refreshHost(report: String? = nil, fromTitle: Bool = false) {
        guard process.running, let fd = try? process.duplicatePrimaryDescriptor().get() else { return }
        let group = tcgetpgrp(fd)
        close(fd)
        let previous = hostname
        host.update(group: group, shell: process.shellPid, report: report, fromTitle: fromTitle)
        if hostname != previous {
            setAccessibilityLabel("\(sessionTitle) terminal")
            stateChanged?()
        }
    }

    override func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        super.processTerminated(source, exitCode: exitCode)
        observation = nil
        tmuxConnection = nil
        if activeTmux != nil {
            // Detach, network failure and a closed last pane all leave the
            // client stopped. Never retry credentials or restart a server in a loop.
            status = exitCode == 0 ? "Detached" : "Disconnected"
            stateChanged?()
            return
        }
        host = SessionHost()
        setAccessibilityLabel("\(hostname) terminal")
        status = exitCode.map { "Exited (\($0))" } ?? "Terminated"
        // SwiftTerm has finished draining the old PTY by this callback. Reuse the
        // view to preserve its face, keyboard focus and scrollback configuration.
        if let command = launchCommand {
            rapidExits = ProcessInfo.processInfo.systemUptime - startedAt < 2 ? rapidExits + 1 : 0
            if rapidExits < 3 {
                startShell(command)
            } else {
                status = "Shell keeps exiting · Press ⌘R to retry"
            }
        }
        stateChanged?()
    }

    override func processFailedToStart(_ source: LocalProcess, error: LocalProcessError) {
        super.processFailedToStart(source, error: error)
        tmuxConnection = nil
        status = "Launch failed"
        stateChanged?()
    }
}
