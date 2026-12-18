import AppKit

enum Face: String, CaseIterable {
    case front = "Front", right = "Right", back = "Back", left = "Left", top = "Top", bottom = "Bottom"

    var opposite: Face {
        switch self {
        case .front: return .back
        case .back: return .front
        case .left: return .right
        case .right: return .left
        case .top: return .bottom
        case .bottom: return .top
        }
    }
}

enum Turn: String, CaseIterable {
    case left, right, up, down

    var horizontal: Bool { self == .left || self == .right }
    var screenSign: CGFloat { self == .right || self == .up ? 1 : -1 }

    var arrow: UnicodeScalar {
        switch self {
        case .left: return UnicodeScalar(NSLeftArrowFunctionKey)!
        case .right: return UnicodeScalar(NSRightArrowFunctionKey)!
        case .up: return UnicodeScalar(NSUpArrowFunctionKey)!
        case .down: return UnicodeScalar(NSDownArrowFunctionKey)!
        }
    }
}

// Three face normals in screen coordinates preserve the cube's orientation, including at its poles.
struct CubePose: Hashable {
    var front: Face = .front
    var right: Face = .right
    var up: Face = .top

    func direction(to face: Face) -> Turn? {
        Turn.allCases.first { turned($0).front == face }
    }

    func facing(_ face: Face) -> Self {
        if face == front { return self }
        if let turn = direction(to: face) { return turned(turn) }
        // A single half-turn keeps the same top edge and skips the intervening session.
        return turned(.right).turned(.right)
    }

    func turned(_ direction: Turn) -> Self {
        switch direction {
        case .left: return Self(front: right.opposite, right: front, up: up)
        case .right: return Self(front: right, right: front.opposite, up: up)
        case .up: return Self(front: up, right: right, up: front.opposite)
        case .down: return Self(front: up.opposite, right: right, up: front)
        }
    }
}
