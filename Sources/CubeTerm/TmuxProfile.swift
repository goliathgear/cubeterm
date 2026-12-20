import Foundation

/// A face owns the client. The session and its panes belong to the tmux server.
struct TmuxProfile: Equatable {
    let name: String
    let destination: String
    let mouse: Bool

    static func defaultName(_ face: Face) -> String { "cube-" + face.rawValue.lowercased() }

    static func validName(_ value: String) -> Bool {
        value.range(of: #"\A[A-Za-z0-9_][A-Za-z0-9_-]{0,63}\z"#, options: .regularExpression) != nil
    }

    static func validDestination(_ value: String) -> Bool {
        // One OpenSSH destination, never an option, URL, password or command.
        if value.isEmpty { return true }
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count <= 2, let host = parts.last, value.utf8.count <= 320 else { return false }
        if parts.count == 2, parts[0].range(of: #"\A[A-Za-z0-9_][A-Za-z0-9_.+-]*\z"#, options: .regularExpression) == nil {
            return false
        }
        if host.contains(":") {
            var address = in6_addr()
            return !host.utf8.contains(0) && inet_pton(AF_INET6, String(host), &address) == 1
        }
        return host.range(of: #"\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#, options: .regularExpression) != nil
    }

    static func suggestedDestination(for command: String) -> String {
        let parts = command.split(whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0] == "ssh" || parts[0] == "/usr/bin/ssh",
              validDestination(String(parts[1])) else { return "" }
        return String(parts[1])
    }

    init?(face: Face, name: String, destination: String, mouse: Bool) {
        let name = name.isEmpty ? Self.defaultName(face) : name
        guard Self.validName(name), Self.validDestination(destination) else { return nil }
        self.name = name
        self.destination = destination
        self.mouse = mouse
    }

    static func findExecutable() -> String? {
        // Finder launches have a minimal PATH, usually without Homebrew.
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let directories = path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        return (directories + ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"])
            .map { $0 + "/tmux" }.first(where: FileManager.default.isExecutableFile)
    }

    var arguments: [String] {
        var args = ["new-session", "-A", "-s", name]
        if mouse {
            // Scope the option to this session, including when reattaching.
            args += [";", "set-option", "-t", name, "mouse", "on"]
        }
        guard !destination.isEmpty else { return args }
        // OpenSSH passes the remote command through a shell. No free-form
        // command text enters this string, and the separator belongs to tmux.
        let command = (["tmux"] + args).map { "'\($0)'" }.joined(separator: " ")
        return ["-t", "--", destination, command]
    }
}
