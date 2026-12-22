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

    enum CaptureError: Error { case unavailable, incompatibleReply }

    struct Snapshot {
        let text: String
        let truncated: Bool
        let alternateScreen: Bool
        let historyRows: Int?
        let historyLimit: Int?
        let utf16AfterPrompt: Int
        let isPlain: Bool

        // Bound both memory and TextKit layout work on a high-volume server.
        // Keep the prompt end and tell the reader when older rows were omitted.
        init(reading handle: FileHandle, separator: String?, limit: Int = 8 * 1024 * 1024) throws {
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
            var history: Data
            let below: Data
            isPlain = separator == nil
            if let separator {
                let sections = try Self.sections(data, separator: separator)
                alternateScreen = sections.alternate
                historyRows = sections.rows
                historyLimit = sections.limit
                history = sections.history
                below = sections.below
            } else {
                // A single capture has no cursor metadata. Keep every nonempty
                // row and make the end of the text the explicit copy endpoint.
                alternateScreen = false
                historyRows = nil
                historyLimit = nil
                history = data
                while history.last == 10 { history.removeLast() }
                below = Data()
            }
            truncated = trimmed || history.count > limit
            var tail = history.suffix(limit)
            if tail.startIndex > history.startIndex, history[tail.startIndex - 1] != 10,
               let newline = tail.firstIndex(of: 10) {
                tail = tail.suffix(from: newline + 1)
            }
            text = String(decoding: tail, as: UTF8.self)
            utf16AfterPrompt = String(decoding: below.suffix(tail.count), as: UTF8.self).utf16.count
        }

        private static func sections(_ data: Data, separator: String) throws
            -> (history: Data, below: Data, alternate: Bool, rows: Int?, limit: Int?) {
            let marker = Data(separator.utf8)
            var remaining = data
            func next() throws -> Data {
                guard let range = remaining.range(of: marker) else { throw CaptureError.incompatibleReply }
                let part = remaining[..<range.lowerBound]
                remaining = remaining[range.upperBound...]
                return part
            }
            let full = try next()
            let page = try next()
            let cursor = try next()
            guard let headerEnd = page.firstIndex(of: 10), cursor.first == 10, cursor.last == 10,
                  remaining.first == 10 else { throw CaptureError.incompatibleReply }
            let fields = String(decoding: page[..<headerEnd], as: UTF8.self)
                .split(separator: ":", omittingEmptySubsequences: false)
            guard fields.count == 3 else { throw CaptureError.incompatibleReply }
            let alternate = fields[0] == "1"
            let live = page[(headerEnd + 1)...]
            // capture-pane adds a newline even when the prompt has none.
            let prompt = cursor.dropFirst().dropLast()
            guard full.suffix(live.count) == live, live.starts(with: prompt) else {
                throw CaptureError.incompatibleReply
            }

            // During alternate-screen use tmux exposes the old scrollback
            // followed by the live screen. The final page of normal output is
            // held separately. Restore it between the two, exactly once.
            var history = Data(full.dropLast(live.count))
            if alternate {
                var saved = remaining.dropFirst()
                while saved.last == 10 { saved = saved.dropLast() }
                if !saved.isEmpty {
                    history.append(saved)
                    history.append(10)
                }
            }
            var screen = live
            while screen.count > prompt.count && screen.last == 10 { screen = screen.dropLast() }
            history.append(screen)
            return (history, screen.dropFirst(prompt.count), alternate, Int(fields[1]), Int(fields[2]))
        }
    }

    private func captureArguments(separator: String?) throws -> [String] {
        let arguments = profile.captureArguments(separator: separator)
        guard !profile.destination.isEmpty else { return arguments }
        guard let socket else { throw CaptureError.unavailable }
        // Use only this existing connection. If it disappears, OpenSSH would
        // otherwise fall back to making a second connection and logging in.
        return ["-T", "-F", "/dev/null", "-S", socket, "-o", "BatchMode=yes",
                "-o", "ProxyCommand=/usr/bin/false", "--", profile.destination,
                TmuxProfile.remoteCommand(arguments)]
    }

    func capture() async throws -> Snapshot {
        do {
            return try await capture(separator: "CubeTerm-" + UUID().uuidString)
        } catch CaptureError.incompatibleReply {
            // Never present a partial multi-command response as terminal text.
            // Retry once with just capture-pane on the same session and socket.
            return try await capture(separator: nil)
        }
    }

    private func capture(separator: String?) async throws -> Snapshot {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = try captureArguments(separator: separator)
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
            let snapshot: Snapshot?
            do {
                snapshot = try Snapshot(reading: pipe.fileHandleForReading, separator: separator)
            } catch CaptureError.incompatibleReply {
                snapshot = nil
            }
            process.waitUntilExit()
            try Task.checkCancellation()
            guard process.terminationReason == .exit, process.terminationStatus != 255 else {
                throw CaptureError.unavailable
            }
            guard process.terminationStatus == 0, let snapshot else {
                throw separator == nil ? CaptureError.unavailable : CaptureError.incompatibleReply
            }
            return snapshot
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
