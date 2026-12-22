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

        // Bound both memory and TextKit layout work on a high-volume server.
        // Keep the prompt end and tell the reader when older rows were omitted.
        init(reading handle: FileHandle, limit: Int = 8 * 1024 * 1024) throws {
            var data = Data()
            var trimmed = false
            while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
                try Task.checkCancellation()
                data.append(chunk)
                if data.count > limit + 1024 * 1024 {
                    data = Data(data.suffix(limit))
                    trimmed = true
                }
            }
            // capture-pane terminates its last row with a newline, even at a prompt.
            if data.last == 10 { data.removeLast() }
            truncated = trimmed || data.count > limit
            var tail = data.suffix(limit)
            if truncated, let newline = tail.firstIndex(of: 10) {
                tail = tail.suffix(from: newline + 1)
            }
            text = String(decoding: tail, as: UTF8.self)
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
