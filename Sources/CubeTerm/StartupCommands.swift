import Foundation

/// Face names refer to the initial cube orientation and stay fixed across turns.
struct StartupCommands: Equatable {
    private static let key = "startupCommands"
    private static let tmuxKey = "tmuxProfiles"
    private(set) var tmux: [Face: TmuxProfile] = [:]
    private var entries: [String: String] = [:]

    static func isValid(_ line: String) -> Bool {
        line.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
    }

    init?(_ lines: [Face: String], tmux: [Face: TmuxProfile] = [:]) {
        self.tmux = tmux
        for (face, line) in lines {
            guard Self.isValid(line) else { return nil }
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                entries[face.rawValue] = line
            }
        }
    }

    init(defaults: UserDefaults) {
        let stored = defaults.dictionary(forKey: Self.key) ?? [:]
        let profiles = defaults.dictionary(forKey: Self.tmuxKey) ?? [:]
        for face in Face.allCases {
            if let entry = profiles[face.rawValue] as? [String: Any],
               let name = entry["name"] as? String, let destination = entry["destination"] as? String,
               let mouse = entry["mouse"] as? Bool {
                tmux[face] = TmuxProfile(face: face, name: name, destination: destination, mouse: mouse)
            }
            guard let line = stored[face.rawValue] as? String, Self.isValid(line),
                  !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            entries[face.rawValue] = line
        }
    }

    subscript(face: Face) -> String? { entries[face.rawValue] }

    func save(to defaults: UserDefaults) {
        defaults.set(entries, forKey: Self.key)
        var profiles: [String: [String: Any]] = [:]
        for (face, profile) in tmux {
            profiles[face.rawValue] = ["name": profile.name, "destination": profile.destination, "mouse": profile.mouse]
        }
        defaults.set(profiles, forKey: Self.tmuxKey)
    }
}
