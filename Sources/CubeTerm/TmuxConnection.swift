import Foundation

/// One tmux client for the lifetime of a face's PTY. A remote client owns a
/// private OpenSSH socket so History works even with passwords and MFA.
final class TmuxConnection: Sendable {
    let profile: TmuxProfile
    let executable: String
    private let directory: String?
    var socket: String? { directory.map { $0 + "/ssh" } }

    init(profile: TmuxProfile, executable: String) {
        self.profile = profile
        self.executable = executable
        if profile.destination.isEmpty {
            directory = nil
        } else {
            // Keep the path short enough for a Unix socket. mkdtemp creates it
            // with mode 0700 and a different name for every new connection.
            var template = Array("/tmp/cubeterm.XXXXXXXXXXXX".utf8CString)
            directory = mkdtemp(&template) == nil ? nil : String(cString: template)
        }
    }

    deinit {
        if let socket, let directory {
            unlink(socket)
            rmdir(directory)
        }
    }

    var arguments: [String] {
        guard let socket else { return profile.arguments }
        return ["-o", "ControlMaster=yes", "-o", "ControlPersist=no", "-S", socket] + profile.arguments
    }

    enum CaptureError: Error { case unavailable }

    struct Snapshot {
        let text: String
        let truncated: Bool
        let alternateScreen: Bool
        let historyRows: Int?
        let historyLimit: Int?
        let utf16AfterPrompt: Int

        // Bound both memory and TextKit layout work on a high-volume server.
        // Keep the prompt end and tell the reader when older rows were omitted.
        init(reading handle: FileHandle, limit: Int = 8 * 1024 * 1024) throws {
            var data = Data()
            var trimmed = false
            // Allow space for the three screen-sized sections after the history.
            let bufferLimit = limit + 4 * 1024 * 1024
            while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
                try Task.checkCancellation()
                data.append(chunk)
                if data.count > bufferLimit + 1024 * 1024 {
                    data = Data(data.suffix(bufferLimit))
                    trimmed = true
                }
            }
            let parts = data.split(separator: TmuxProfile.recordSeparator, omittingEmptySubsequences: false)
            guard parts.count == 4, let headerEnd = parts[1].firstIndex(of: 10),
                  parts[2].first == 10, parts[3].first == 10 else { throw CaptureError.unavailable }
            let fields = String(decoding: parts[1][..<headerEnd], as: UTF8.self)
                .split(separator: ":", omittingEmptySubsequences: false)
            guard fields.count == 3 else { throw CaptureError.unavailable }
            alternateScreen = fields[0] == "1"
            historyRows = Int(fields[1])
            historyLimit = Int(fields[2])
            let live = parts[1][(headerEnd + 1)...]
            // capture-pane adds a newline even when the prompt has none.
            let prompt = parts[2].dropFirst().dropLast()
            guard parts[0].suffix(live.count) == live, live.starts(with: prompt) else {
                throw CaptureError.unavailable
            }

            // During alternate-screen use tmux exposes the old scrollback
            // followed by the live screen. The final page of normal output is
            // held separately. Restore it between the two, exactly once.
            var history = Data(parts[0].dropLast(live.count))
            if alternateScreen {
                var saved = parts[3].dropFirst()
                while saved.last == 10 { saved = saved.dropLast() }
                if !saved.isEmpty {
                    history.append(saved)
                    history.append(10)
                }
            }
            var screen = live
            while screen.count > prompt.count && screen.last == 10 { screen = screen.dropLast() }
            history.append(screen)
            truncated = trimmed || history.count > limit
            var tail = history.suffix(limit)
            if tail.startIndex > history.startIndex, history[tail.startIndex - 1] != 10,
               let newline = tail.firstIndex(of: 10) {
                tail = tail.suffix(from: newline + 1)
            }
            text = String(decoding: tail, as: UTF8.self)
            let below = screen.dropFirst(prompt.count).suffix(tail.count)
            utf16AfterPrompt = String(decoding: below, as: UTF8.self).utf16.count
        }
    }

    private func captureArguments() throws -> [String] {
        guard !profile.destination.isEmpty else { return profile.captureArguments }
        guard let socket else { throw CaptureError.unavailable }
        // Use only this existing connection. If it disappears, OpenSSH would
        // otherwise fall back to making a second connection and logging in.
        return ["-T", "-F", "/dev/null", "-S", socket, "-o", "BatchMode=yes",
                "-o", "ProxyCommand=/usr/bin/false", "--", profile.destination,
                TmuxProfile.remoteCommand(profile.captureArguments)]
    }

    func capture() async throws -> Snapshot {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = try captureArguments()
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "TMUX")
        env.removeValue(forKey: "TMUX_PANE")
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        try Task.checkCancellation()
        try process.run()
        // This is a separate, read-only helper. Never signal the face's PTY.
        let timeout = Task {
            try await Task.sleep(for: .seconds(20))
            if process.isRunning { process.terminate() }
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            defer { if process.isRunning { process.terminate() } }
            let snapshot = try Snapshot(reading: pipe.fileHandleForReading)
            process.waitUntilExit()
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else { throw CaptureError.unavailable }
            return snapshot
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
