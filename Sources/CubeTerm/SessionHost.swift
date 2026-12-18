import Darwin
import Foundation

/// Host metadata is scoped to the foreground SSH job on this terminal's PTY.
struct SessionHost {
    static let local = ProcessInfo.processInfo.hostName
    private(set) var name = local
    private var client: pid_t?
    private var destination: String?
    private var reported: String?
    private var titleHost: String?

    mutating func update(group: pid_t, shell: pid_t, report: String? = nil, fromTitle: Bool = false) {
        let pid = Self.sshClient(in: group, shell: shell)
        if client != pid {
            client = pid
            destination = nil
            reported = nil
            titleHost = nil
        }
        if let pid {
            if destination == nil { destination = Self.destination(in: Self.arguments(of: pid)) }
            if let report {
                if fromTitle { titleHost = report } else { reported = report }
            }
        }
        name = reported ?? titleHost ?? destination ?? Self.local
    }

    static func reportedHost(code: Int, payload: [UInt8]) -> String? {
        guard payload.count <= 8192, let value = String(bytes: payload, encoding: .utf8) else { return nil }
        if code == 0 || code == 2 {
            // A common shell title is user@host:directory. Editors also set titles,
            // so accept only the structured shell form while an SSH job is in front.
            guard let at = value.firstIndex(of: "@"), at != value.startIndex,
                  value[..<at].allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) })
            else { return nil }
            let tail = value[value.index(after: at)...]
            if tail.hasPrefix("["), let end = tail.firstIndex(of: "]") {
                let rest = tail[tail.index(after: end)...]
                guard rest.isEmpty || rest.hasPrefix(":") else { return nil }
                return clean(String(tail[...end]))
            }
            return clean(String(tail.prefix { $0 != ":" }))
        }
        if code == 7, let url = URLComponents(string: value), url.scheme?.lowercased() == "file",
           let host = url.host { return clean(host) }
        if code == 1337, value.hasPrefix("RemoteHost=") {
            return hostPart(String(value.dropFirst("RemoteHost=".count)))
        }
        return nil
    }

    private static func clean(_ raw: String) -> String? {
        var host = raw
        if host.first == "[", host.last == "]" { host = String(host.dropFirst().dropLast()) }
        guard !host.isEmpty, host.utf8.count <= 253,
              host.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || ".-_:%".unicodeScalars.contains($0) })
        else { return nil }
        return host
    }

    private static func hostPart(_ target: String) -> String? {
        if target.hasPrefix("ssh://") {
            return URLComponents(string: target)?.host.flatMap(clean)
        }
        return clean(String(target.suffix(from: target.lastIndex(of: "@").map { target.index(after: $0) } ?? target.startIndex)))
    }

    /// Parse only the destination portion of OpenSSH's argv. Flags can be grouped and their operands attached.
    static func destination(in argv: [String]) -> String? {
        var index = 1
        var endOptions = false
        var explicitHost: String?
        while index < argv.count {
            let arg = argv[index]
            index += 1
            if !endOptions && arg == "--" { endOptions = true; continue }
            guard !endOptions, arg.hasPrefix("-"), arg.count > 1 else { return explicitHost ?? hostPart(arg) }
            var flags = arg.dropFirst()
            while let flag = flags.first {
                flags = flags.dropFirst()
                if "GQVO".contains(flag) { return nil }
                guard "BbcDEeFIiJLlmopPRSWw".contains(flag) else { continue }
                let operand: String
                if flags.isEmpty {
                    guard index < argv.count else { return nil }
                    operand = argv[index]
                    index += 1
                } else { operand = String(flags) }
                if flag == "o" {
                    let parts = operand.split(maxSplits: 1, whereSeparator: { $0 == "=" || $0.isWhitespace })
                    if parts.count == 2 && parts[0].lowercased() == "hostname" {
                        explicitHost = clean(String(parts[1]).trimmingCharacters(in: .whitespaces))
                    }
                }
                break
            }
        }
        return nil
    }

    private static func isSSH(_ pid: pid_t) -> Bool {
        var bytes = [CChar](repeating: 0, count: 64)
        let count = proc_name(pid, &bytes, UInt32(bytes.count))
        return count == 3 && String(cString: bytes) == "ssh"
    }

    private static func sshClient(in group: pid_t, shell: pid_t) -> pid_t? {
        guard group > 0 else { return nil }
        if isSSH(group) { return group }
        // The shell owns the idle terminal. Other groups can include a pipeline or a wrapper.
        guard group != shell else { return nil }
        let size = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), nil, 0)
        guard size > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 1)
        let count = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), $0.baseAddress, Int32($0.count))
        }
        return pids.prefix(max(0, Int(count)) / MemoryLayout<pid_t>.stride).first(where: isSSH)
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4, size <= 4 * 1024 * 1024 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard bytes.withUnsafeMutableBytes({ sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) }) == 0, size > 4 else { return [] }
        let argc = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard argc > 0, argc <= size else { return [] }
        // KERN_PROCARGS2 begins with argc, executable path and NUL padding, then exactly argc arguments.
        let data = bytes.prefix(size)
        guard var offset = data[4...].firstIndex(of: 0) else { return [] }
        while offset < size && data[offset] == 0 { offset += 1 }
        var result = [String]()
        for _ in 0..<argc {
            guard offset < size, let end = data[offset...].firstIndex(of: 0) else { return [] }
            result.append(String(decoding: data[offset..<end], as: UTF8.self))
            offset = end + 1
        }
        return result
    }
}
