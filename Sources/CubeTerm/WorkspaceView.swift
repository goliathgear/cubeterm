import AppKit
import QuartzCore
import simd

@MainActor
final class WorkspaceView: NSView {
    private let command: ShellCommand
    private let defaults: UserDefaults
    private let photoStore: PhotoStore
    private lazy var savedPhotos = photoStore.load()
    private var photoDraft: [Face: CubePhoto]?
    var photos: [Face: CubePhoto] { photoDraft ?? savedPhotos }
    private(set) var skin: CubeSkin
    private(set) var scrollbackLines: Int
    private(set) var startupCommands: StartupCommands
    var frontFaceChanged: ((Face) -> Void)?
    private var headerTracking: NSTrackingArea?
    private var hoveringHeader = false
    private let halo = CubeHalo(frame: .zero)
    private let surfaces = NSView()
    private let silhouette = CAShapeLayer()
    private(set) var panels: [Face: FacePanel] = [:]
    private(set) var sessionSwitcher: SessionSwitcher?
    private(set) var pose = CubePose()
    private(set) var projection: CubeProjection
    private var orientation = CubePose().rotation
    private var lastPoint: CGPoint?
    private var pressPoint: CGPoint?
    private(set) var moved = false
    private var target: CubePose?
    private var timer: Timer?
    let wideMode: WideMode
    private var dragRotation = CubePose().rotation
    private var previewTimer: Timer?
    private var nextHostCheck: TimeInterval = 0
    var isDragging: Bool { pressPoint != nil }
    var isSettling: Bool { target != nil || timer != nil }
    // A settled front always has a terminal, even before start() launches its PTY.
    var current: ShellSession { panels[pose.front]!.session! }
    private var lastSize: CGSize = .zero

    init(frame: NSRect, command: ShellCommand = .userShell, defaults: UserDefaults = .standard,
         photoStore: PhotoStore = PhotoStore()) {
        self.defaults = defaults
        wideMode = WideMode(defaults: defaults)
        self.photoStore = photoStore
        skin = CubeSkin.load(from: defaults)
        scrollbackLines = Scrollback.load(from: defaults)
        startupCommands = StartupCommands(defaults: defaults)
        self.command = command
        projection = CubeProjection(bounds: CGRect(origin: .zero, size: frame.size), orientation: orientation, labels: pose)
        super.init(frame: frame)
        wantsLayer = true
        addSubview(halo)
        halo.applySkin(skin)
        surfaces.wantsLayer = true
        surfaces.layer?.mask = silhouette
        addSubview(surfaces)
        for face in Face.allCases {
            let panel = FacePanel(face: face, frame: bounds, skin: skin)
            if skin == .photo { panel.setPhoto(photos[face]?.cropped) }
            panels[face] = panel
            surfaces.addSubview(panel)
        }
        render()
        prepareFrontSession()
    }

    // Rendering and hit testing can see several faces. Only committing to a front
    // creates a terminal. An existing session may be busy, stopped or restarting.
    private func prepareFrontSession() {
        let face = pose.front
        guard let panel = panels[face], panel.session == nil else { return }
        let size = CGSize(width: projection.side + preferredExtra, height: projection.side)
        let session = ShellSession(face: face, frame: FacePanel.terminalFrame(in: size))
        session.startupCommand = startupCommands[face]
        session.startupTmux = startupCommands.tmux[face]
        session.stateChanged = { [weak self, weak panel] in
            panel?.updateTitle()
            self?.sessionSwitcher?.refresh(face)
            if self?.pose.front == face { self?.updateWindowTitle() }
        }
        panel.attach(session, scrollback: scrollbackLines)
        panel.resume = { [weak self] plainShell in
            guard let self, self.pose.front == face, !self.isSettling, !self.isDragging,
                  self.sessionSwitcher == nil, self.current.offersReconnect else { return }
            self.current.launch(self.command, plainShell: plainShell)
            self.focus()
        }
        if previewTimer != nil { session.launch(command) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override var isOpaque: Bool { false }

    override func layout() {
        super.layout()
        if bounds.size != lastSize {
            dismissSessionSwitcher()
            render()
        }
    }

    func setSkin(_ value: CubeSkin, persist: Bool = true) {
        if persist { defaults.set(value.rawValue, forKey: CubeSkin.key) }
        guard value != skin else { return }
        dismissSessionSwitcher()
        skin = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.applySkin(value)
        for (face, panel) in panels {
            panel.applySkin(value)
            if value == .photo { panel.setPhoto(photos[face]?.cropped) }
        }
        render()
        CATransaction.commit()
    }

    func restoreSavedSkin() {
        if photoDraft != nil { previewPhotos(savedPhotos) }
        setSkin(CubeSkin.load(from: defaults), persist: false)
    }

    func previewPhotos(_ value: [Face: CubePhoto]) {
        let previous = photos
        photoDraft = value == savedPhotos ? nil : value
        guard skin == .photo, value != previous else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (face, panel) in panels where value[face] != previous[face] {
            panel.setPhoto(value[face]?.cropped)
        }
        render()
        CATransaction.commit()
    }

    func savePhotoPreview() throws {
        guard let photoDraft else { return }
        try photoStore.save(photoDraft)
        savedPhotos = photoDraft
        self.photoDraft = nil
    }

    func setStartupCommands(_ commands: StartupCommands) {
        guard commands != startupCommands else { return }
        startupCommands = commands
        commands.save(to: defaults)
        // Only update the next launch. An open terminal might be at a remote prompt.
        for (face, panel) in panels {
            panel.session?.startupCommand = commands[face]
            panel.session?.startupTmux = commands.tmux[face]
            panel.updateTitle()
        }
    }

    func setScrollbackLines(_ lines: Int) {
        guard Scrollback.limits.contains(lines), lines != scrollbackLines else { return }
        scrollbackLines = lines
        defaults.set(lines, forKey: Scrollback.key)
        for panel in panels.values { panel.applyScrollback(lines) }
    }

    // The settled front is at native scale. Track only its header, leaving terminal input alone.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let headerTracking { removeTrackingArea(headerTracking) }
        let area = NSTrackingArea(rect: projection.header, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        headerTracking = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard sessionSwitcher == nil else { return }
        for (_, rect) in projection.widthHandles { addCursorRect(rect, cursor: .resizeLeftRight) }
    }

    override func mouseEntered(with event: NSEvent) {
        guard event.trackingArea === headerTracking else { super.mouseEntered(with: event); return }
        hoveringHeader = true
        if !moved && !isSettling { panels[pose.front]?.showHint(true) }
    }

    override func mouseExited(with event: NSEvent) {
        guard event.trackingArea === headerTracking else { super.mouseExited(with: event); return }
        hoveringHeader = false
        panels[pose.front]?.showHint(false)
    }

    private func renderTurn(to rotation: simd_quatd) {
        let angle = 2 * acos(min(1, abs(simd_dot(orientation.vector, rotation.vector))))
        orientation = rotation
        render(turnAngle: angle)
    }

    private func render(turnAngle: Double = 0) {
        projection = CubeProjection(bounds: bounds, orientation: orientation, labels: pose, extraWidth: wideMode.extra)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.frame = bounds
        halo.update(projection, turnAngle: turnAngle)
        surfaces.frame = bounds
        silhouette.frame = surfaces.bounds
        silhouette.contentsScale = window?.backingScaleFactor ?? 2
        silhouette.path = projection.outline
        for (face, panel) in panels {
            let plane = projection.faces[face]!
            if bounds.size != lastSize || panel.card.frame.size != plane.size {
                let frame = CGRect(origin: projection.frontFrame.origin, size: plane.size)
                panel.resize(panel: frame, canvas: bounds)
            }
            if !moved && !isSettling {
                if face == pose.front {
                    panel.fitTerminal(in: plane.size)
                } else if lastSize.height != bounds.height, panel.session != nil {
                    let extra = wideMode.preferredExtra(for: face, side: projection.side, window: window)
                    panel.fitTerminal(in: CGSize(width: projection.side + extra, height: projection.side))
                }
            }
            panel.present(plane, active: face == pose.front)
            panel.showHint(face == pose.front && hoveringHeader && !moved && !isSettling)
        }
        if lastSize != bounds.size { window?.invalidateCursorRects(for: self) }
        lastSize = bounds.size
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if let sessionSwitcher { return sessionSwitcher.hitTest(local) ?? self }
        guard let face = projection.face(at: local) else { return nil }
        guard face == pose.front, !moved, !isSettling else { return self }
        if let button = panels[face]?.recoveryButton(at: local, in: self) { return button }
        let terminal = current
        return terminal.hitTest(terminal.superview!.convert(local, from: self)) ?? self
    }

    func start() {
        guard previewTimer == nil else { return }
        layoutSubtreeIfNeeded()
        restoreWidth(animated: false)
        current.launch(command)
        let updates = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                for panel in self.panels.values { panel.refreshContent() }
                let now = CACurrentMediaTime()
                if now >= self.nextHostCheck {
                    self.nextHostCheck = now + 0.5
                    for panel in self.panels.values { panel.session?.refreshHost() }
                }
            }
        }
        RunLoop.main.add(updates, forMode: .common)
        previewTimer = updates
        focus()
    }

    func stop() {
        dismissSessionSwitcher()
        halo.lightning.stop()
        previewTimer?.invalidate()
        previewTimer = nil
        stopAnimation()
        target = nil
        for panel in panels.values { panel.session?.stopShell() }
    }

    func restartExitedShell() {
        guard current.status != nil else { return }
        current.launch(command)
        panels[pose.front]?.updateTitle()
        focus()
    }

    private func updateWindowTitle() {
        window?.title = "CubeTerm — \(current.sessionTitle)"
    }

    private func focus() {
        updateWindowTitle()
        window?.makeFirstResponder(current)
    }

    func prepareForTyping() {
        if let target {
            halo.lightning.stop()
            finish(target)
        } else if timer != nil && !isDragging {
            restoreWidth(animated: false)
        }
    }

    private var preferredExtra: CGFloat {
        wideMode.preferredExtra(for: pose.front, side: projection.side, window: window)
    }

    func toggleWideMode() {
        guard !isDragging, sessionSwitcher == nil, window != nil else { return }
        prepareForTyping()
        wideMode.toggle(pose.front, side: projection.side)
        restoreWidth(animated: true)
        focus()
    }

    private func stopAnimation() {
        timer?.invalidate()
        timer = nil
    }

    // Contraction, rotation and expansion are sequential. A keyboard interruption
    // can commit the destination immediately, without a stale callback firing.
    private func animate(duration: TimeInterval, step: @escaping (WorkspaceView, Double) -> Void) {
        stopAnimation()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            step(self, 1)
            return
        }
        let began = CACurrentMediaTime()
        let animation = Timer(timeInterval: 1.0 / 90.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let t = min(1, (CACurrentMediaTime() - began) / duration)
                if t >= 1 { self.stopAnimation() }
                step(self, t * t * (3 - 2 * t))
            }
        }
        timer = animation
        RunLoop.main.add(animation, forMode: .common)
    }

    func restoreWidth(animated: Bool) {
        changeWidth(to: preferredExtra, animated: animated)
    }

    private func changeWidth(to extra: CGFloat, animated: Bool,
                             completion: ((WorkspaceView) -> Void)? = nil) {
        stopAnimation()
        let start = wideMode.extra
        guard let window, extra != start, animated else {
            if extra != start, let window { wideMode.setExtra(extra, in: window) }
            render()
            completion?(self)
            return
        }
        animate(duration: 0.18) { [weak window] space, t in
            guard let window else { return }
            space.wideMode.setExtra(start + (extra - start) * t, in: window)
            space.render()
            if t >= 1 { completion?(space) }
        }
        render()
    }

    func toggleSessionSwitcher() {
        guard !isDragging else { return }
        if sessionSwitcher != nil { dismissSessionSwitcher(); return }
        prepareForTyping()
        let switcher = SessionSwitcher(workspace: self)
        sessionSwitcher = switcher
        addSubview(switcher)
        window?.invalidateCursorRects(for: self)
        window?.makeFirstResponder(switcher)
    }

    func dismissSessionSwitcher() {
        guard let sessionSwitcher else { return }
        self.sessionSwitcher = nil
        sessionSwitcher.removeFromSuperview()
        window?.invalidateCursorRects(for: self)
        focus()
    }

    func switchToSession(on face: Face) {
        guard !isDragging, panels[face]?.session != nil else { return }
        dismissSessionSwitcher()
        settle(on: pose.facing(face))
    }

    func rotate(_ turn: Turn) {
        guard !isDragging else { return }
        dismissSessionSwitcher()
        // Consecutive shortcuts can skip an intermediate face before it settles.
        settle(on: (target ?? pose).turned(turn))
    }

    private func finish(_ destination: CubePose, animated: Bool = false) {
        stopAnimation()
        target = nil
        let previous = pose.front
        pose = destination
        orientation = destination.rotation
        prepareFrontSession()
        restoreWidth(animated: animated)
        focus()
        if previous != pose.front { frontFaceChanged?(pose.front) }
    }

    private func settle(on destination: CubePose) {
        stopAnimation()
        target = destination
        if wideMode.extra > 0 {
            if destination == pose { finish(destination, animated: true); return }
            changeWidth(to: 0, animated: true) { $0.animateTurn(to: destination) }
        } else {
            animateTurn(to: destination)
        }
    }

    private func animateTurn(to destination: CubePose) {
        let start = orientation, end = destination.rotation
        let arc = 2 * acos(min(1, abs(simd_dot(start.vector, end.vector))))
        let duration = min(0.30, 0.10 + arc * 0.10)
        if arc < 0.001 {
            finish(destination, animated: true)
            return
        }
        animate(duration: duration) { space, t in
            if t >= 1 { space.finish(destination, animated: true) }
            else { space.renderTurn(to: simd_slerp(start, end, t)) }
        }
    }

    func beginDrag(at point: CGPoint) -> Bool {
        guard sessionSwitcher == nil, projection.face(at: point) != nil else { return false }
        prepareForTyping()
        pressPoint = screenPoint(point)
        lastPoint = pressPoint
        dragRotation = orientation
        moved = false
        return true
    }

    static func isDrag(from origin: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - origin.x, point.y - origin.y) >= 4
    }

    // The window origin can move underneath the pointer as a wide face contracts.
    private func screenPoint(_ point: CGPoint) -> CGPoint {
        window?.convertPoint(toScreen: convert(point, to: nil)) ?? point
    }

    func drag(to localPoint: CGPoint) {
        let point = screenPoint(localPoint)
        guard let start = pressPoint, let last = lastPoint else { return }
        if !moved && !Self.isDrag(from: start, to: point) { return }
        let dx = point.x - last.x, dy = point.y - last.y
        let distance = hypot(dx, dy)
        guard distance > 0 else { return }
        lastPoint = point
        let angle = distance * .pi / (projection.side * 0.95)
        let delta = simd_quatd(angle: angle, axis: Axis(-dy / distance, dx / distance, 0))
        dragRotation = simd_normalize(delta * dragRotation)
        let contract = !moved && wideMode.extra > 0
        moved = true
        if contract {
            changeWidth(to: 0, animated: true) { space in
                // Ease into the movement accumulated while the box was closing.
                let start = space.orientation
                space.animate(duration: 0.09) { view, t in
                    view.renderTurn(to: simd_slerp(start, view.dragRotation, t))
                }
            }
        } else if timer == nil {
            renderTurn(to: dragRotation)
        }
    }

    func endDrag(cancel: Bool = false) {
        guard let pressPoint else { return }
        let point = window.map { convert($0.convertPoint(fromScreen: pressPoint), from: nil) } ?? pressPoint
        let wasMoved = moved
        self.pressPoint = nil
        lastPoint = nil
        moved = false
        if cancel { settle(on: pose); return }
        if wasMoved { settle(on: .nearest(to: dragRotation)); return }
        if let face = projection.face(at: point), let turn = pose.direction(to: face) {
            rotate(turn)
        } else {
            focus()
        }
    }
}
