import AppKit

/// A flat overlay above the projected faces. It never creates a terminal or captures its contents.
@MainActor
final class SessionSwitcher: NSView {
    private weak var workspace: WorkspaceView?
    private(set) var rows: [SessionButton] = []
    private var selected = 0
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(workspace: WorkspaceView) {
        self.workspace = workspace
        let faces = Face.allCases.filter { workspace.panels[$0]?.session != nil }
        let front = workspace.projection.frontFrame
        let width = min(390, front.width - 16)
        let rowHeight = min(50, floor((front.height - 66) / CGFloat(faces.count)))
        let height = 50 + rowHeight * CGFloat(faces.count)
        super.init(frame: NSRect(x: round(front.midX - width / 2), y: round(front.midY - height / 2),
                                 width: width, height: height))
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.backgroundColor = NSColor(srgbRed: 0.065, green: 0.079, blue: 0.089, alpha: 0.98).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 18
        layer?.shadowOpacity = 0.55
        layer?.shadowOffset = CGSize(width: 0, height: -5)

        let heading = NSTextField(labelWithString: "Open sessions")
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.frame = NSRect(x: 16, y: 12, width: width - 66, height: 20)
        addSubview(heading)
        let close = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")!,
                             target: self, action: #selector(dismiss))
        close.frame = NSRect(x: width - 41, y: 7, width: 30, height: 28)
        close.isBordered = false
        close.contentTintColor = .secondaryLabelColor
        close.toolTip = "Close (Esc)"
        addSubview(close)
        for (index, face) in faces.enumerated() {
            let frame = NSRect(x: 8, y: 42 + CGFloat(index) * rowHeight, width: width - 16, height: rowHeight - 2)
            let row = SessionButton(face: face, pose: workspace.pose, skin: workspace.skin, frame: frame)
            row.target = self
            row.action = #selector(choose(_:))
            row.tag = index
            if face == workspace.pose.front { selected = index }
            addSubview(row)
            rows.append(row)
            refresh(face)
        }
        select(selected)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func refresh(_ face: Face) {
        guard let panel = workspace?.panels[face], let row = rows.first(where: { $0.face == face }) else { return }
        row.setHost(panel.displayedTitle)
    }

    @objc private func dismiss() { workspace?.dismissSessionSwitcher() }
    @objc private func choose(_ sender: SessionButton) { workspace?.switchToSession(on: sender.face) }

    fileprivate func select(_ index: Int) {
        selected = (index + rows.count) % rows.count
        for row in rows { row.setSelected(row.tag == selected) }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: dismiss()
        case 126: select(selected - 1)
        case 125: select(selected + 1)
        case 36, 76: choose(rows[selected])
        default: break
        }
    }
}

@MainActor
final class SessionButton: NSButton {
    let face: Face
    private let host = NSTextField(labelWithString: "")
    private let direction: String
    override var isFlipped: Bool { true }

    init(face: Face, pose: CubePose, skin: CubeSkin, frame: NSRect) {
        self.face = face
        let current = face == pose.front
        let turn = pose.direction(to: face)
        direction = current ? "Current session" : turn.map { "Turn " + $0.rawValue } ?? "Turn 180°"
        super.init(frame: frame)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 9
        let accent = NSColor(srgbRed: 0.41, green: 0.94, blue: 0.71, alpha: 1)
        let mid = floor(bounds.midY)
        let size = min(32, bounds.height - 6)
        if let texture = skin.texture(for: face, pixels: 72) {
            let swatch = NSImageView(frame: NSRect(x: 10, y: mid - size / 2, width: size, height: size))
            swatch.image = NSImage(cgImage: texture, size: swatch.frame.size)
            swatch.wantsLayer = true
            swatch.layer?.cornerRadius = 6
            swatch.layer?.masksToBounds = true
            addSubview(swatch)
        }
        let x = 20 + size
        host.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        host.lineBreakMode = .byTruncatingMiddle
        host.textColor = current ? accent : .white
        host.frame = NSRect(x: x, y: mid - 16, width: bounds.width - x - 52, height: 17)
        addSubview(host)
        let name = NSTextField(labelWithString: face.rawValue + " face" + (current ? "  ·  Current" : ""))
        name.font = .systemFont(ofSize: 11)
        name.textColor = current ? accent : .secondaryLabelColor
        name.frame = NSRect(x: x, y: mid + 1, width: host.frame.width, height: 15)
        addSubview(name)
        let symbol = current ? "checkmark.circle.fill" : turn.map { "arrow." + $0.rawValue } ?? "arrow.uturn.right"
        let arrow = NSImageView(frame: NSRect(x: bounds.width - 36, y: mid - 11, width: 24, height: 22))
        arrow.image = NSImage(systemSymbolName: symbol, accessibilityDescription: direction)
        arrow.contentTintColor = current ? accent : .secondaryLabelColor
        addSubview(arrow)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func setHost(_ value: String) {
        host.stringValue = value
        toolTip = "\(value) · \(face.rawValue) face · \(direction)"
        setAccessibilityLabel(toolTip)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseEntered(with event: NSEvent) { (superview as? SessionSwitcher)?.select(tag) }
    func setSelected(_ flag: Bool) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(flag ? 0.10 : 0).cgColor
    }
}
