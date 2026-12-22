import AppKit
import os

/// The mount keeps AppKit's view hierarchy intact while Core Animation projects the card and all its subviews.
@MainActor
final class FacePanel: NSView {
    let card = NSView()
    private(set) var session: ShellSession?
    var displayedTitle: String { title.stringValue }
    private let title = NSTextField(labelWithString: "")
    private let reconnect = NSButton(title: "Reconnect", target: nil, action: nil)
    private let localShell = NSButton(title: "Shell", target: nil, action: nil)
    private let history = NSButton(title: "History", target: nil, action: #selector(CubeWindow.showTmuxHistory(_:)))
    var resume: ((Bool) -> Void)?
    private let hint = NSTextField(labelWithString: "Double-click to toggle width · Drag to copy · ⇧ drag to turn")
    private let material: FaceMaterial
    var skin: CubeSkin { material.skin }
    var texture: CGImage? { material.texture }
    func setPhoto(_ image: CGImage?) { material.setPhoto(image) }
    private let indicator = NSView()
    let preview = NSView()
    private let dirty = OSAllocatedUnfairLock(initialState: true)
    private var showsPreview = false
    private var lastScrollPosition = 0.0

    init(face: Face, frame: CGRect, skin: CubeSkin) {
        material = FaceMaterial(face: face, skin: skin)
        super.init(frame: frame)
        wantsLayer = true
        card.wantsLayer = true
        card.layer?.backgroundColor = ShellSession.background.cgColor
        card.layer?.masksToBounds = true
        card.layer?.allowsEdgeAntialiasing = true
        addSubview(card)
        card.addSubview(material)
        preview.wantsLayer = true
        preview.layer?.contentsGravity = .resize
        preview.layer?.minificationFilter = .trilinear
        preview.isHidden = true
        indicator.wantsLayer = true
        indicator.layer?.masksToBounds = false
        indicator.layer?.cornerRadius = 3
        indicator.layer?.shadowOffset = .zero
        indicator.layer?.shadowOpacity = 0.85
        indicator.layer?.shadowRadius = 4
        title.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        hint.isHidden = true
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = NSColor(srgbRed: 0.57, green: 0.65, blue: 0.62, alpha: 0.80)
        hint.alignment = .right
        for button in [reconnect, localShell] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.target = self
            button.action = #selector(resumeSession(_:))
            button.isHidden = true
        }
        localShell.toolTip = "Open a local shell once, skipping startup commands"
        history.controlSize = .small
        history.isHidden = true
        history.toolTip = "Browse and copy tmux history (⌘⇧H)"
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        history.target = window
    }

    func applySkin(_ skin: CubeSkin) {
        if skin != material.skin { material.applySkin(skin) }
        guard let session else { return }
        title.textColor = skin == .obsidian ? NSColor(srgbRed: 0.73, green: 0.94, blue: 0.83, alpha: 1) : .white
        session.applySkin(skin)
        updateTitle()
    }

    // Until the first visit, only the surface is mounted on this face.
    func attach(_ session: ShellSession, scrollback: Int) {
        precondition(self.session == nil)
        self.session = session
        session.setProcessOutputHandler { [dirty] in dirty.withLock { $0 = true } }
        applyScrollback(scrollback)
        for view in [session, preview, indicator, title, hint, reconnect, localShell, history] { card.addSubview(view) }
        applySkin(skin)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    static func terminalFrame(in size: CGSize) -> CGRect {
        CGRect(x: 14, y: 12, width: max(1, size.width - 28), height: max(1, size.height - 52))
    }

    func resize(panel: CGRect, canvas: CGRect) {
        frame = canvas
        card.frame = panel
        let width = panel.width, height = panel.height
        material.fit(card.bounds)
        preview.frame = Self.terminalFrame(in: panel.size)
        indicator.frame = CGRect(x: 16, y: height - 23, width: 6, height: 6)
        reconnect.frame = CGRect(x: width - 104, y: height - 33, width: 94, height: 26)
        localShell.frame = CGRect(x: width - 161, y: height - 33, width: 56, height: 26)
        history.frame = CGRect(x: width - 82, y: height - 33, width: 72, height: 26)
        title.frame = CGRect(x: 29, y: height - 30, width: max(1, width - 45), height: 18)
        layoutHint()
    }

    // During a turn the card contracts, but the PTY retains its grid. Resizing
    // background sessions would rewrap scrollback and signal remote programs.
    func fitTerminal(in size: CGSize) {
        let frame = Self.terminalFrame(in: size)
        guard let session, session.frame != frame else { return }
        session.frame = frame
        dirty.withLock { $0 = true }
    }

    func applyScrollback(_ lines: Int) {
        guard let session else { return }
        session.changeScrollback(lines == 0 ? nil : lines)
        dirty.withLock { $0 = true }
    }

    @objc private func resumeSession(_ button: NSButton) {
        resume?(button === localShell)
    }

    func headerButton(at point: CGPoint, in view: NSView) -> NSButton? {
        let location = card.convert(point, from: view)
        return [reconnect, localShell, history].first { !$0.isHidden && $0.frame.contains(location) }
    }

    private func layoutHint() {
        let width = ceil(hint.fittingSize.width)
        let right = history.isHidden ? card.bounds.width - 14 : history.frame.minX - 6
        hint.frame = CGRect(x: right - width, y: card.bounds.height - 30, width: width, height: 18)
    }

    func showHint(_ visible: Bool) {
        hint.isHidden = !visible || hint.frame.minX < 175 || !reconnect.isHidden
        let right = !localShell.isHidden ? localShell.frame.minX - 6 :
            !reconnect.isHidden ? reconnect.frame.minX - 6 :
            !hint.isHidden ? hint.frame.minX - 8 :
            !history.isHidden ? history.frame.minX - 6 : card.bounds.width - 14
        title.frame.size.width = max(1, right - title.frame.minX)
    }

    func updateTitle() {
        guard let session else { return }
        dirty.withLock { $0 = true }
        let light = session.status == nil ? session.caretColor : NSColor.systemOrange
        indicator.layer?.backgroundColor = light.cgColor
        indicator.layer?.shadowColor = light.cgColor
        title.stringValue = [session.sessionTitle, session.status].compactMap { $0 }.joined(separator: " · ")
        title.toolTip = title.stringValue
        reconnect.isHidden = !session.offersReconnect
        history.isHidden = session.tmuxConnection == nil
        localShell.isHidden = reconnect.isHidden || session.startupTmux == nil
        reconnect.title = session.startupTmux == nil ? "Start Shell" : "Reconnect"
        reconnect.toolTip = session.startupTmux.map { "Connect to \($0.name) on \($0.destination.isEmpty ? "this Mac" : $0.destination)" }
        hint.stringValue = session.sendsMouseDrags
            ? "Drag panes · ⌥ drag to copy · ⇧ drag to turn"
            : "Double-click to toggle width · Drag to copy · ⇧ drag to turn"
        layoutHint()
        showHint(!hint.isHidden)
    }

    func present(_ plane: ProjectedFace, active: Bool) {
        let wasHidden = isHidden
        isHidden = !plane.visible
        guard plane.visible, let layer else { return }
        let pivot = CGPoint(x: bounds.minX + bounds.width * layer.anchorPoint.x,
                            y: bounds.minY + bounds.height * layer.anchorPoint.y)
        layer.sublayerTransform = plane.transform(modelCenter: CGPoint(x: card.frame.midX, y: card.frame.midY),
                                                   anchor: pivot)
        material.illuminate(plane, hasSession: active || session != nil)
        guard let session else { return }
        let emphasis = 0.52 + 0.48 * pow(max(0, plane.normal.z), 4)
        preview.alphaValue = emphasis
        title.alphaValue = emphasis
        indicator.alphaValue = emphasis
        let needsPreview = !active
        let enteringPreview = wasHidden || showsPreview != needsPreview
        if enteringPreview { dirty.withLock { $0 = true } }
        showsPreview = needsPreview
        preview.isHidden = active
        session.isHidden = !active
        if enteringPreview { refreshContent() }
    }

    func refreshContent() {
        guard let session, !isHidden, window != nil else { return }
        let offset = showsPreview ? lastScrollPosition : session.scrollPosition
        let changed = dirty.withLock { value in
            defer { value = false }
            return value
        }
        guard changed || lastScrollPosition != offset else { return }
        lastScrollPosition = offset
        material.shadeText(downTo: session.frame.maxY - session.textCoverage * session.frame.height)

        // Only angled faces need a bitmap. The front receives native input and drawing.
        guard showsPreview else { return }
        let suspension = session.suspendsRenderingWhenNotVisible
        session.suspendsRenderingWhenNotVisible = false
        session.isHidden = false
        defer {
            session.isHidden = true
            session.suspendsRenderingWhenNotVisible = suspension
        }
        session.layoutSubtreeIfNeeded()
        guard let bitmap = session.bitmapImageRepForCachingDisplay(in: session.bounds) else { return }
        session.cacheDisplay(in: session.bounds, to: bitmap)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.layer?.contents = bitmap.cgImage
        CATransaction.commit()
    }
}
