import Foundation

/// Face names refer to the initial cube orientation and stay fixed across turns.
struct StartupCommands: Equatable {
    private static let key = "startupCommands"
    private var entries: [String: String] = [:]

    static func isValid(_ line: String) -> Bool {
        line.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
    }

    init?(_ lines: [Face: String]) {
        for (face, line) in lines {
            guard Self.isValid(line) else { return nil }
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                entries[face.rawValue] = line
            }
        }
    }

    init(defaults: UserDefaults) {
        let stored = defaults.dictionary(forKey: Self.key) ?? [:]
        for face in Face.allCases {
            guard let line = stored[face.rawValue] as? String, Self.isValid(line),
                  !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            entries[face.rawValue] = line
        }
    }

    subscript(face: Face) -> String? { entries[face.rawValue] }

    func save(to defaults: UserDefaults) {
        defaults.set(entries, forKey: Self.key)
    }
}
